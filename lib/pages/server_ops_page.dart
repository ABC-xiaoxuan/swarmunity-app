import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/v170_models.dart';
import '../widgets/top_toast.dart';

/// 原生「电脑端服务维护」页：
/// 1. 服务端版本检查与一键更新（`/api/update/*`）
/// 2. 界面安全热重载（3721 `/api/ui/reload`）与预约排空重启（3722 `/api/daemon/drain/*`）
/// 3. 膨胀会话扫描与一键批量瘦身（`/api/sessions/bloated` + `/api/sessions/compact-batch`）
class ServerOpsPage extends StatefulWidget {
  const ServerOpsPage({
    super.key,
    required this.api,
    this.initialDrain,
    this.onDrainChanged,
    this.onOpenSession,
  });

  final SwarmApiClient api;
  final DaemonDrainState? initialDrain;
  final ValueChanged<DaemonDrainState>? onDrainChanged;
  final void Function(String workId)? onOpenSession;

  @override
  State<ServerOpsPage> createState() => _ServerOpsPageState();
}

class _ServerOpsPageState extends State<ServerOpsPage> {
  ServerUpdateStatus? _updateStatus;
  DaemonDrainState? _drain;
  BloatedScanReport? _bloatedReport;
  BatchCompactJobState? _compactJob;
  BatchCompactJobState? _handoffBatchJob;

  bool _loading = true;
  bool _checkingUpdate = false;
  bool _applyingUpdate = false;
  bool _reloadingUi = false;
  bool _drainBusy = false;
  bool _scanningBloated = false;
  bool _includeHibernated = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _drain = widget.initialDrain;
    _loadInitial();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait<dynamic>([
        widget.api
            .fetchServerUpdateStatus()
            .then<ServerUpdateStatus?>((v) => v)
            .catchError((_) => null),
        widget.api
            .fetchDaemonDrain()
            .then<DaemonDrainState?>((v) => v)
            .catchError((_) => _drain),
      ]);
      if (!mounted) return;
      final upd = results[0] as ServerUpdateStatus?;
      final dr = results[1] as DaemonDrainState?;
      setState(() {
        _updateStatus = upd;
        _drain = dr;
        _loading = false;
      });
      if (dr != null) widget.onDrainChanged?.call(dr);
      _ensurePolling();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _ensurePolling() {
    final needPoll = (_drain?.isActive ?? false) ||
        (_compactJob?.isRunning ?? false) ||
        (_handoffBatchJob?.isRunning ?? false) ||
        (_updateStatus?.updating ?? false);
    if (!needPoll) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    _pollTimer ??= Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_pollActiveStates());
    });
  }

  Future<void> _pollActiveStates() async {
    if (!mounted) return;
    if (_drain?.isActive ?? false) {
      try {
        final next = await widget.api.fetchDaemonDrain();
        if (!mounted) return;
        setState(() => _drain = next);
        widget.onDrainChanged?.call(next);
      } catch (_) {}
    }
    final batchId = _compactJob?.batchId ?? '';
    if ((_compactJob?.isRunning ?? false) && batchId.isNotEmpty) {
      try {
        final next = await widget.api.fetchCompactBatchJob(batchId);
        if (!mounted) return;
        setState(() => _compactJob = next);
        if (!next.isRunning) {
          TopToast.show(
            context,
            '批量压缩结束：成功 ${next.succeeded}/${next.total} 个',
            isError: next.failed > 0 && next.succeeded == 0,
          );
          unawaited(_scanBloated());
        }
      } catch (_) {}
    }
    final handoffBatchId = _handoffBatchJob?.batchId ?? '';
    if ((_handoffBatchJob?.isRunning ?? false) && handoffBatchId.isNotEmpty) {
      try {
        final next = await widget.api.fetchHandoffBatchJob(handoffBatchId);
        if (!mounted) return;
        setState(() => _handoffBatchJob = next);
        if (!next.isRunning) {
          TopToast.show(
            context,
            '批量接力结束：成功 ${next.succeeded}/${next.total} 个',
            isError: next.failed > 0 && next.succeeded == 0,
          );
          unawaited(_scanBloated());
        }
      } catch (_) {}
    }
    if (_updateStatus?.updating ?? false) {
      try {
        final next = await widget.api.fetchServerUpdateStatus();
        if (mounted) setState(() => _updateStatus = next);
      } catch (_) {}
    }
    _ensurePolling();
  }

  Future<void> _checkServerUpdate() async {
    if (_checkingUpdate) return;
    HapticFeedback.selectionClick();
    setState(() => _checkingUpdate = true);
    try {
      final st = await widget.api.checkServerUpdate();
      if (!mounted) return;
      setState(() {
        _updateStatus = st;
        _checkingUpdate = false;
      });
      if (st.lastError.isNotEmpty) {
        TopToast.show(context, '检查失败：${st.lastError}', isError: true);
      } else if (st.updateAvailable) {
        TopToast.show(context, '发现电脑端新版本 ${st.remoteVersion}');
      } else {
        TopToast.show(context, '电脑端已是最新版本');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingUpdate = false);
      TopToast.show(context, '检查更新失败：$e', isError: true);
    }
  }

  Future<void> _applyServerUpdate() async {
    final ver = _updateStatus?.remoteVersion ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('更新电脑端 Swarmunity？'),
        content: Text(
          '将拉取最新服务端代码${ver.isNotEmpty ? '（$ver）' : ''}并热更新 3721 界面服务；正在运行的 3722 会话不会中断，更新期间连接可能短暂波动几秒。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('立即更新'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _applyingUpdate = true);
    try {
      await widget.api.applyServerUpdate();
      if (!mounted) return;
      TopToast.show(context, '已触发电脑端更新，请稍候自动恢复连接');
      await Future<void>.delayed(const Duration(seconds: 2));
      await _loadInitial();
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '触发更新失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _applyingUpdate = false);
    }
  }

  Future<void> _reloadUi() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('热重载 3721 界面服务？'),
        content: const Text(
          '会安全重载网页与插件前端，不影响 3722 后台运行中的 AI 会话。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认重载'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _reloadingUi = true);
    try {
      await widget.api.reloadServerUi();
      if (!mounted) return;
      TopToast.show(context, '已触发 3721 界面安全热重载');
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '重载失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _reloadingUi = false);
    }
  }

  Future<void> _toggleDrain() async {
    if (_drainBusy) return;
    final armed = _drain?.armed == true;
    if (!armed) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: MobileTheme.bgCard,
          title: const Text('预约跑完重启 3722？'),
          content: const Text(
            '服务端会等待当前所有运行中和排队任务全部结束、并静默 12 秒后再自动重启 3722 后台服务，不会强杀进行中的工作。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: MobileTheme.amber),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确认预约'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }

    setState(() => _drainBusy = true);
    try {
      final next = armed
          ? await widget.api.cancelDaemonDrain()
          : await widget.api.armDaemonDrain();
      if (!mounted) return;
      setState(() {
        _drain = next;
        _drainBusy = false;
      });
      widget.onDrainChanged?.call(next);
      _ensurePolling();
      TopToast.show(context, armed ? '已取消预约重启' : '已预约：全员空闲后自动重启 3722');
    } catch (e) {
      if (!mounted) return;
      setState(() => _drainBusy = false);
      TopToast.show(context, '操作失败：$e', isError: true);
    }
  }

  Future<void> _scanBloated() async {
    if (_scanningBloated) return;
    setState(() => _scanningBloated = true);
    try {
      final report = await widget.api.scanBloatedSessions(
        includeHibernated: _includeHibernated,
      );
      if (!mounted) return;
      setState(() {
        _bloatedReport = report;
        _scanningBloated = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _scanningBloated = false);
      TopToast.show(context, '扫描失败：$e', isError: true);
    }
  }

  Future<void> _startBatchCompact(List<BloatedSessionItem> items) async {
    if (items.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: Text('批量压缩 ${items.length} 个高上下文会话？'),
        content: const Text(
          '服务端会逐个对这些会话执行上下文压缩，降低每轮上传流量，不会删除对话记录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('开始压缩'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final job = await widget.api.startBatchCompact(
        workIds: items.map((e) => e.workId).toList(growable: false),
      );
      if (!mounted) return;
      setState(() => _compactJob = job);
      _ensurePolling();
      TopToast.show(context, '已启动批量压缩（共 ${job.total} 个会话）');
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '启动压缩失败：$e', isError: true);
    }
  }

  Future<void> _startBatchHandoff(List<BloatedSessionItem> items) async {
    if (items.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: Text('一键批量接力 ${items.length} 个超长会话？'),
        content: const Text(
          '服务端会按顺序为这些会话总结上下文、开启全新轻量会话并自动休眠旧会话，保留关键进度。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('开始批量接力'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final job = await widget.api.startBatchHandoff(
        workIds: items.map((e) => e.workId).toList(growable: false),
      );
      if (!mounted) return;
      setState(() => _handoffBatchJob = job);
      _ensurePolling();
      TopToast.show(context, '已启动批量接力（共 ${job.total} 个会话）');
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '启动批量接力失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          '电脑端服务维护',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        actions: [
          IconButton(
            onPressed: _loadInitial,
            icon: Icon(Icons.refresh_rounded, color: MobileTheme.accent),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 36),
              children: [
                _buildUpdateSection(),
                const SizedBox(height: 18),
                _buildDrainAndReloadSection(),
                const SizedBox(height: 18),
                _buildBloatedSection(),
              ],
            ),
    );
  }

  Widget _buildUpdateSection() {
    final st = _updateStatus;
    final curVer = (st?.currentVersion.isNotEmpty == true)
        ? st!.currentVersion
        : (st?.currentCommit.isNotEmpty == true
            ? st!.currentCommit.substring(
                0,
                st.currentCommit.length > 7 ? 7 : st.currentCommit.length,
              )
            : '未知版本');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('服务端版本与在线更新'),
        const SizedBox(height: 8),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFF5856D6).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.dns_rounded,
                      size: 19,
                      color: Color(0xFF5856D6),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '当前版本：$curVer',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          st == null
                              ? '未检测到在线更新接口'
                              : st.updateAvailable
                                  ? '有新版可用：${st.remoteVersion}'
                                  : (st.configured
                                      ? '在线更新源已配置'
                                      : '办公机未配置中继发包源'),
                          style: TextStyle(
                            fontSize: 12,
                            color: st?.updateAvailable == true
                                ? MobileTheme.amber
                                : MobileTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (st?.daemonRestartRequired == true) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: MobileTheme.amberBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: MobileTheme.amberBorder),
                  ),
                  child: Text(
                    '提示：办公机 3722 后台代码已更新，建议在下方点「预约跑完重启」让新版生效。',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.amber,
                    ),
                  ),
                ),
              ],
              if (st?.remoteNotes.isNotEmpty == true) ...[
                const SizedBox(height: 8),
                Text(
                  st!.remoteNotes,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: MobileTheme.textSoft,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed:
                          _checkingUpdate || st == null ? null : _checkServerUpdate,
                      icon: _checkingUpdate
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: MobileTheme.accent,
                              ),
                            )
                          : const Icon(Icons.search_rounded, size: 16),
                      label: Text(_checkingUpdate ? '检查中…' : '检查更新'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: (_applyingUpdate ||
                              st == null ||
                              !st.updateAvailable)
                          ? null
                          : _applyServerUpdate,
                      icon: const Icon(Icons.system_update_alt_rounded, size: 16),
                      label: Text(_applyingUpdate ? '更新中…' : '一键更新'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDrainAndReloadSection() {
    final dr = _drain;
    final armed = dr?.armed == true;
    final restarting = dr?.isRestarting == true;

    String drainSummary;
    if (restarting) {
      drainSummary = '正在重启 3722 后台服务，请稍候自动恢复…';
    } else if (dr?.isCountdown == true) {
      drainSummary = '全员已空闲，将在 ${dr!.remainingCountdownSec} 秒后自动重启 3722';
    } else if (armed) {
      final q = dr!.queuedCount > 0 ? ' + ${dr.queuedCount} 条排队' : '';
      drainSummary = '已预约 · 正在等 ${dr.busyCount} 个运行中任务$q 结束';
    } else {
      drainSummary = '等全部任务跑完并静默 12 秒后无感重启，绝不打断进行中的工作';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('服务热重载与预约重启'),
        const SizedBox(height: 8),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: (armed || restarting
                              ? MobileTheme.amber
                              : MobileTheme.jade)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      restarting
                          ? Icons.autorenew_rounded
                          : Icons.schedule_rounded,
                      size: 19,
                      color:
                          armed || restarting ? MobileTheme.amber : MobileTheme.jade,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          restarting
                              ? '3722 正在重启中…'
                              : armed
                                  ? '已预约排空重启（3722）'
                                  : '预约排空重启（3722）',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          drainSummary,
                          style: TextStyle(
                            fontSize: 12,
                            color: armed || restarting
                                ? MobileTheme.amber
                                : MobileTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (armed && (dr?.busyTitles.isNotEmpty ?? false)) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: dr!.busyTitles
                      .take(4)
                      .map(
                        (t) => Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: MobileTheme.bgSubtle,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '等待：$t',
                            style: TextStyle(
                              fontSize: 11,
                              color: MobileTheme.textSoft,
                            ),
                          ),
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _reloadingUi ? null : _reloadUi,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: Text(_reloadingUi ? '重载中…' : '热重载界面 3721'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            armed ? MobileTheme.coral : MobileTheme.amber,
                      ),
                      onPressed: _drainBusy || restarting ? null : _toggleDrain,
                      icon: Icon(
                        armed ? Icons.cancel_outlined : Icons.schedule_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _drainBusy
                            ? '处理中…'
                            : (armed ? '取消预约重启' : '预约跑完重启'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBloatedSection() {
    final report = _bloatedReport;
    final job = _compactJob;
    final handoffJob = _handoffBatchJob;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('膨胀会话扫描与瘦身'),
        const SizedBox(height: 8),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      report == null
                          ? '扫描大体积或高上下文会话，减少每轮上传流量'
                          : '已扫 ${report.scanned} 个会话：建议接力 ${report.handoffCandidates.length} 个 · 可批量压缩 ${report.compactCandidates.length} 个',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: MobileTheme.textSoft,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  FilterChip(
                    label: const Text('含已休眠会话', style: TextStyle(fontSize: 12)),
                    selected: _includeHibernated,
                    onSelected: (v) => setState(() => _includeHibernated = v),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _scanningBloated ? null : _scanBloated,
                    icon: _scanningBloated
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.cleaning_services_rounded, size: 16),
                    label: Text(_scanningBloated ? '扫描中…' : '立即扫描'),
                  ),
                ],
              ),
              if (job != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: MobileTheme.accentBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        job.isRunning
                            ? '正在批量压缩（${job.completed}/${job.total}）${job.currentTitle.isNotEmpty ? ' · ${job.currentTitle}' : ''}'
                            : '批量压缩完成：成功 ${job.succeeded}/${job.total}${job.failed > 0 ? '，失败 ${job.failed}' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: MobileTheme.accent,
                        ),
                      ),
                      if (job.total > 0) ...[
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: (job.completed / job.total).clamp(0.0, 1.0),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (handoffJob != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: MobileTheme.amberBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: MobileTheme.amberBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        handoffJob.isRunning
                            ? '正在批量接力（${handoffJob.completed}/${handoffJob.total}）${handoffJob.currentTitle.isNotEmpty ? ' · ${handoffJob.currentTitle}' : ''}'
                            : '批量接力完成：成功 ${handoffJob.succeeded}/${handoffJob.total}${handoffJob.failed > 0 ? '，失败 ${handoffJob.failed}' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: MobileTheme.amber,
                        ),
                      ),
                      if (handoffJob.total > 0) ...[
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: (handoffJob.completed / handoffJob.total)
                              .clamp(0.0, 1.0),
                          color: MobileTheme.amber,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (report != null && report.totalCandidates == 0) ...[
                const SizedBox(height: 10),
                Text(
                  '当前所有活跃会话都很轻盈，无需瘦身。',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.jade,
                  ),
                ),
              ],
              if (report != null && report.compactCandidates.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      '可批量压缩（${report.compactCandidates.length}）',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: (job?.isRunning ?? false)
                          ? null
                          : () => _startBatchCompact(report.compactCandidates),
                      child: const Text('一键全部压缩'),
                    ),
                  ],
                ),
                for (final item in report.compactCandidates)
                  _buildBloatedRow(item),
              ],
              if (report != null && report.handoffCandidates.isNotEmpty) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '建议换新会话接力（${report.handoffCandidates.length}）',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.amber,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: (handoffJob?.isRunning ?? false)
                          ? null
                          : () => _startBatchHandoff(report.handoffCandidates),
                      child: const Text('一键批量接力'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                for (final item in report.handoffCandidates)
                  _buildBloatedRow(item, allowOpen: true),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBloatedRow(
    BloatedSessionItem item, {
    bool allowOpen = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: MobileTheme.bgSubtle,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.reason.isNotEmpty
                        ? item.reason
                        : '${item.messageCount} 条消息 · ${item.sessionSizeMb.toStringAsFixed(1)} MB',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (allowOpen && widget.onOpenSession != null)
              TextButton(
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onOpenSession!(item.workId);
                },
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('去接力'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: MobileTheme.textSoft,
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: MobileTheme.border.withValues(alpha: 0.72),
          width: 0.8,
        ),
      ),
      child: child,
    );
  }
}
