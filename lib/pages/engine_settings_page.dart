import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../models/v170_models.dart';
import '../widgets/top_toast.dart';

/// 原生多引擎管理与 OpenCode 自定义接口商设置页（对齐上游 `EngineSettingsPanel.jsx`）。
class EngineSettingsPage extends StatefulWidget {
  const EngineSettingsPage({
    super.key,
    required this.api,
    this.snapshot,
    this.onJumpToAssistant,
    this.onEngineChanged,
  });

  final SwarmApiClient api;
  final DashboardSnapshot? snapshot;
  final VoidCallback? onJumpToAssistant;
  final VoidCallback? onEngineChanged;

  @override
  State<EngineSettingsPage> createState() => _EngineSettingsPageState();
}

class _EngineSettingsPageState extends State<EngineSettingsPage> {
  EngineSettingsOverview? _overview;
  OpenCodeProvidersOverview? _providersOverview;
  bool _loading = true;
  bool _probing = false;
  bool _reloadingProviders = false;
  final Set<String> _togglingEngines = <String>{};
  final Set<String> _busyProviders = <String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadAll(probe: false);
  }

  Future<void> _loadAll({bool probe = false}) async {
    setState(() {
      if (probe) {
        _probing = true;
      } else {
        _loading = true;
      }
      _error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        widget.api.fetchEngineSettings(probe: probe),
        widget.api
            .fetchOpenCodeProviders()
            .catchError((_) => const OpenCodeProvidersOverview()),
      ]);
      if (!mounted) return;
      setState(() {
        _overview = results[0] as EngineSettingsOverview;
        _providersOverview = results[1] as OpenCodeProvidersOverview;
        _loading = false;
        _probing = false;
      });
      if (probe) {
        TopToast.show(context, '已重新探测办公机全部引擎状态');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _probing = false;
        _error = e.toString();
      });
    }
  }

  String _engineName(String id) {
    return widget.snapshot?.engineDisplayName(id) ??
        EngineRegistryEntry.fallbackName(id);
  }

  String _engineDesc(String id) {
    final fromSnap = widget.snapshot?.engines[id]?.descZh ?? '';
    if (fromSnap.isNotEmpty) return fromSnap;
    return switch (id) {
      'agy' => 'Antigravity 常驻引擎，支持多模态与语音',
      'codex' => 'OpenAI Codex 引擎，支持推理强度、目标进度与分叉',
      'claude' => 'Anthropic Claude Code 原生引擎，支持流式工具与续聊',
      'opencode' => 'OpenCode 多厂商模型引擎，可接入自定义接口商',
      'gemini' => 'Google Gemini CLI 引擎',
      'qwen' => 'Qwen Code 引擎',
      'kiro' => 'Kiro CLI 引擎',
      _ => '扩展对话引擎',
    };
  }

  IconData _engineIcon(String id) => switch (id) {
        'agy' => Icons.auto_awesome_rounded,
        'codex' => Icons.bolt_rounded,
        'claude' => Icons.terminal_rounded,
        'opencode' => Icons.hub_rounded,
        'gemini' => Icons.blur_circular_rounded,
        'qwen' => Icons.layers_rounded,
        'kiro' => Icons.smart_toy_rounded,
        _ => Icons.extension_rounded,
      };

  Color _engineColor(String id) => switch (id) {
        'agy' => const Color(0xFF007AFF),
        'codex' => const Color(0xFF34C759),
        'claude' => const Color(0xFFFF9500),
        'opencode' => const Color(0xFF5856D6),
        'gemini' => const Color(0xFF32ADE6),
        'qwen' => const Color(0xFFAF52DE),
        'kiro' => const Color(0xFF30B0C7),
        _ => const Color(0xFF8E8E93),
      };

  Future<void> _toggleEngine(String id, bool nextEnabled) async {
    if (_togglingEngines.contains(id)) return;
    if (!nextEnabled) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: MobileTheme.bgCard,
          title: Text('停用「${_engineName(id)}」？'),
          content: const Text(
            '停用后将释放该引擎后台进程，且新建会话中不再显示；如果该引擎仍有运行中的会话，服务端会自动拦截停用。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: MobileTheme.coral),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确认停用'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    HapticFeedback.selectionClick();
    setState(() => _togglingEngines.add(id));
    try {
      final updated = await widget.api.patchEngineSettings(<String, dynamic>{
        id: <String, dynamic>{'enabled': nextEnabled},
      });
      if (!mounted) return;
      setState(() {
        _overview = updated;
        _togglingEngines.remove(id);
      });
      widget.onEngineChanged?.call();
      TopToast.show(
        context,
        nextEnabled ? '已启用 ${_engineName(id)}' : '已停用 ${_engineName(id)}',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _togglingEngines.remove(id));
      TopToast.show(context, '切换失败：$e', isError: true);
    }
  }

  Future<void> _dispatchInstallAssist(String id) async {
    final name = _engineName(id);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: Text('让助理协助安装 $name'),
        content: Text(
          '将向办公机常驻助理发送官方白名单安装指引，不会在后台静默执行命令，全程在助理对话中可见可控。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('发给助理'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.dispatchEngineInstallAssist(id);
      if (!mounted) return;
      TopToast.show(context, '已发送 $name 安装请求给助理');
      if (widget.onJumpToAssistant != null) {
        Navigator.of(context).pop();
        widget.onJumpToAssistant!();
      }
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '发送安装指引失败：$e', isError: true);
    }
  }

  Future<void> _reloadProviders() async {
    if (_reloadingProviders) return;
    setState(() => _reloadingProviders = true);
    try {
      final res = await widget.api.reloadOpenCodeProviders();
      final msg = (res['message'] as String?)?.trim() ?? '已重载 OpenCode 模型目录';
      if (!mounted) return;
      TopToast.show(context, msg);
      widget.onEngineChanged?.call();
      await _loadAll(probe: false);
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '重载失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _reloadingProviders = false);
    }
  }

  Future<void> _toggleProvider(OpenCodeProviderItem p, bool enabled) async {
    if (_busyProviders.contains(p.id)) return;
    setState(() => _busyProviders.add(p.id));
    try {
      await widget.api.patchOpenCodeProvider(
        p.id,
        <String, dynamic>{'enabled': enabled},
      );
      if (!mounted) return;
      TopToast.show(context, enabled ? '已启用 ${p.name}' : '已停用 ${p.name}');
      widget.onEngineChanged?.call();
      await _loadAll(probe: false);
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '操作失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyProviders.remove(p.id));
    }
  }

  Future<void> _testExistingProvider(OpenCodeProviderItem p) async {
    if (_busyProviders.contains(p.id)) return;
    setState(() => _busyProviders.add(p.id));
    try {
      final res = await widget.api.testOpenCodeProvider(<String, dynamic>{
        'id': p.id,
        'base_url': p.baseUrl,
        'use_stored_key': p.hasKey,
      });
      if (!mounted) return;
      final latency = res.latencyMs > 0 ? '（${res.latencyMs}ms）' : '';
      final extra =
          res.models.isNotEmpty ? '，发现 ${res.models.length} 个模型' : '';
      TopToast.show(
        context,
        res.ok
            ? '${p.name} 连接正常$latency$extra'
            : '${p.name} 测通失败：${res.message}',
        isError: !res.ok,
      );
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '测试失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyProviders.remove(p.id));
    }
  }

  Future<void> _deleteProvider(OpenCodeProviderItem p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: Text('删除「${p.name}」？'),
        content: const Text('将同时清除该接口商保存在办公机的密钥并重载模型列表。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: MobileTheme.coral),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busyProviders.add(p.id));
    try {
      await widget.api.deleteOpenCodeProvider(p.id);
      if (!mounted) return;
      TopToast.show(context, '已删除 ${p.name}');
      widget.onEngineChanged?.call();
      await _loadAll(probe: false);
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '删除失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyProviders.remove(p.id));
    }
  }

  Future<void> _openProviderEditor({OpenCodeProviderItem? editing}) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _OpenCodeProviderEditorSheet(
        api: widget.api,
        presets: _providersOverview?.presets ?? const <OpenCodeProviderPreset>[],
        editing: editing,
      ),
    );
    if (saved == true && mounted) {
      widget.onEngineChanged?.call();
      await _loadAll(probe: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final ids = _overview?.orderedEngineIds ?? const <String>[];
    final providers =
        _providersOverview?.providers ?? const <OpenCodeProviderItem>[];

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          '引擎与模型管理',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '重新探测本机引擎',
            onPressed: _probing ? null : () => _loadAll(probe: true),
            icon: _probing
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileTheme.accent,
                    ),
                  )
                : Icon(Icons.radar_rounded, color: MobileTheme.accent),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : _error != null && _overview == null
              ? _buildErrorView()
              : RefreshIndicator(
                  color: MobileTheme.accent,
                  onRefresh: () => _loadAll(probe: true),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 36),
                    children: [
                      _buildSectionTitle(
                        '已注册对话引擎',
                        trailing: '${ids.length} 个引擎',
                      ),
                      const SizedBox(height: 8),
                      for (final id in ids) ...[
                        _buildEngineCard(id),
                        const SizedBox(height: 10),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _buildSectionTitle(
                              'OpenCode 自定义接口商',
                              trailing: '${providers.length} 个已配',
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _reloadingProviders
                                ? null
                                : _reloadProviders,
                            icon: _reloadingProviders
                                ? SizedBox(
                                    width: 13,
                                    height: 13,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.8,
                                      color: MobileTheme.accent,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('重载模型'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (providers.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: MobileTheme.bgCard,
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(
                              color: MobileTheme.border.withValues(alpha: 0.7),
                            ),
                          ),
                          child: Column(
                            children: [
                              Text(
                                '暂未添加自定义 OpenAI 兼容接口商',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: MobileTheme.textSoft,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '支持 DeepSeek、硅基流动、OpenRouter、本地 Ollama 等接口，密钥隔离保存在办公机。',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: MobileTheme.textMuted,
                                ),
                              ),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                onPressed: () => _openProviderEditor(),
                                icon: const Icon(Icons.add_rounded, size: 17),
                                label: const Text('添加自定义接口商'),
                              ),
                            ],
                          ),
                        )
                      else ...[
                        for (final p in providers) ...[
                          _buildProviderCard(p),
                          const SizedBox(height: 10),
                        ],
                        OutlinedButton.icon(
                          onPressed: () => _openProviderEditor(),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('新增自定义接口商'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded,
                size: 40, color: MobileTheme.textMuted),
            const SizedBox(height: 10),
            Text(
              '当前节点暂不支持多引擎设置接口或连接异常',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: MobileTheme.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _error ?? '',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () => _loadAll(probe: false),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title, {String? trailing}) {
    return Wrap(
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: MobileTheme.textSoft,
          ),
        ),
        if (trailing != null)
          Text(
            trailing,
            style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
          ),
      ],
    );
  }

  Widget _buildEngineCard(String id) {
    final diag = _overview?.diagnostics[id];
    final enabled = _overview?.isEnabled(id) ?? true;
    final toggling = _togglingEngines.contains(id);
    final installed = diag?.installed ?? false;
    final alive = diag?.alive ?? false;
    final color = _engineColor(id);

    final (statusText, statusColor) = !enabled
        ? ('已停用', MobileTheme.textMuted)
        : alive
            ? ('运行中${diag?.pid != null ? ' · PID ${diag!.pid}' : ''}', MobileTheme.jade)
            : installed
                ? ('已安装 · 按需启动', MobileTheme.accent)
                : ('未检测到安装', MobileTheme.amber);

    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(
          color: MobileTheme.border.withValues(alpha: 0.72),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(_engineIcon(id), size: 19, color: color),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _engineName(id),
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: MobileTheme.text,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              statusText,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: statusColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _engineDesc(id),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (toggling)
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileTheme.accent,
                    ),
                  )
                else
                  Switch.adaptive(
                    value: enabled,
                    activeTrackColor: MobileTheme.accent,
                    onChanged: (v) => _toggleEngine(id, v),
                  ),
              ],
            ),
            if (diag != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (diag.modelsCount > 0)
                    _miniTag('${diag.modelsCount} 个模型'),
                  if (diag.totalSessions > 0)
                    _miniTag(
                      '${diag.totalSessions} 会话${diag.runningSessions > 0 ? ' · ${diag.runningSessions} 运行中' : ''}',
                    ),
                  if (diag.version.isNotEmpty) _miniTag(diag.version),
                ],
              ),
              if (diag.error.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '异常：${diag.error}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: MobileTheme.coral),
                ),
              ],
              if (!installed && id != 'agy') ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => _dispatchInstallAssist(id),
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                    label: const Text('让助理协助安装'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildProviderCard(OpenCodeProviderItem p) {
    final busy = _busyProviders.contains(p.id);
    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(
          color: MobileTheme.border.withValues(alpha: 0.72),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            p.name,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: MobileTheme.text,
                            ),
                          ),
                          _miniTag(p.hasKey
                              ? '密钥 ${p.maskedKey}'
                              : (p.requiresApiKey ? '未设密钥' : '免密钥')),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        p.baseUrl,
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
                Switch.adaptive(
                  value: p.enabled,
                  activeTrackColor: MobileTheme.accent,
                  onChanged: busy ? null : (v) => _toggleProvider(p, v),
                ),
              ],
            ),
            if (p.models.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: p.models
                    .take(6)
                    .map((m) => _miniTag(m))
                    .toList(growable: false),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: busy ? null : () => _testExistingProvider(p),
                  icon: const Icon(Icons.network_check_rounded, size: 15),
                  label: const Text('测通'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                TextButton.icon(
                  onPressed: busy ? null : () => _openProviderEditor(editing: p),
                  icon: const Icon(Icons.edit_rounded, size: 15),
                  label: const Text('编辑'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: busy ? null : () => _deleteProvider(p),
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 15, color: MobileTheme.coral),
                  label: Text('删除', style: TextStyle(color: MobileTheme.coral)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniTag(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: MobileTheme.bgSubtle,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: MobileTheme.textSoft,
        ),
      ),
    );
  }
}

class _OpenCodeProviderEditorSheet extends StatefulWidget {
  const _OpenCodeProviderEditorSheet({
    required this.api,
    required this.presets,
    this.editing,
  });

  final SwarmApiClient api;
  final List<OpenCodeProviderPreset> presets;
  final OpenCodeProviderItem? editing;

  @override
  State<_OpenCodeProviderEditorSheet> createState() =>
      _OpenCodeProviderEditorSheetState();
}

class _OpenCodeProviderEditorSheetState
    extends State<_OpenCodeProviderEditorSheet> {
  late final TextEditingController _idCtrl;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _keyCtrl;
  late final TextEditingController _modelsCtrl;
  String _presetId = 'custom';
  bool _testing = false;
  bool _saving = false;
  String? _testFeedback;
  bool _testOk = false;

  bool get _isEditing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _idCtrl = TextEditingController(text: e?.id ?? '');
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _urlCtrl = TextEditingController(text: e?.baseUrl ?? '');
    _keyCtrl = TextEditingController();
    _modelsCtrl = TextEditingController(text: e?.models.join(', ') ?? '');
    _presetId = e?.presetId ?? 'custom';
  }

  @override
  void dispose() {
    _idCtrl.dispose();
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    _modelsCtrl.dispose();
    super.dispose();
  }

  void _applyPreset(OpenCodeProviderPreset p) {
    setState(() {
      _presetId = p.id;
      if (!_isEditing) _idCtrl.text = p.id;
      _nameCtrl.text = p.name;
      if (p.baseUrl.isNotEmpty) _urlCtrl.text = p.baseUrl;
      if (p.defaultModels.isNotEmpty) {
        _modelsCtrl.text = p.defaultModels.join(', ');
      }
    });
  }

  List<String> _parseModels() {
    return _modelsCtrl.text
        .split(RegExp(r'[,，\n]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  Future<void> _testConnection() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) {
      TopToast.show(context, '请先填写接口地址（Base URL）', isError: true);
      return;
    }
    setState(() {
      _testing = true;
      _testFeedback = null;
    });
    try {
      final res = await widget.api.testOpenCodeProvider(<String, dynamic>{
        if (_idCtrl.text.trim().isNotEmpty) 'id': _idCtrl.text.trim(),
        'base_url': url,
        if (_keyCtrl.text.trim().isNotEmpty) 'api_key': _keyCtrl.text.trim(),
        if (_keyCtrl.text.trim().isEmpty && (widget.editing?.hasKey ?? false))
          'use_stored_key': true,
      });
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = res.ok;
        _testFeedback = res.ok
            ? '连接成功（${res.latencyMs}ms）${res.models.isNotEmpty ? '，发现 ${res.models.length} 个模型' : ''}'
            : '测通失败：${res.message}';
        if (res.ok && _modelsCtrl.text.trim().isEmpty && res.models.isNotEmpty) {
          _modelsCtrl.text = res.models.take(5).join(', ');
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testFeedback = '测通异常：$e';
      });
    }
  }

  Future<void> _save() async {
    final id = _idCtrl.text.trim().toLowerCase();
    final url = _urlCtrl.text.trim();
    if (id.isEmpty || url.isEmpty) {
      TopToast.show(context, '请填写标识 ID 与接口地址', isError: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final payload = <String, dynamic>{
        'id': id,
        'preset_id': _presetId,
        'name': _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : id,
        'base_url': url,
        'models': _parseModels(),
        if (_keyCtrl.text.trim().isNotEmpty) 'api_key': _keyCtrl.text.trim(),
      };
      if (_isEditing) {
        await widget.api.patchOpenCodeProvider(widget.editing!.id, payload);
      } else {
        await widget.api.upsertOpenCodeProvider(payload);
      }
      if (!mounted) return;
      TopToast.show(context, '已保存接口商并通知重载模型');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      TopToast.show(context, '保存失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: MobileTheme.textMuted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _isEditing ? '编辑接口商（${widget.editing!.name}）' : '添加 OpenCode 接口商',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: MobileTheme.text,
                ),
              ),
              if (!_isEditing && widget.presets.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: widget.presets.map((p) {
                    final selected = _presetId == p.id;
                    return ChoiceChip(
                      label: Text(p.name, style: const TextStyle(fontSize: 12)),
                      selected: selected,
                      onSelected: (_) => _applyPreset(p),
                    );
                  }).toList(growable: false),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _idCtrl,
                enabled: !_isEditing,
                decoration: const InputDecoration(
                  labelText: '标识 ID（小写英文，如 deepseek）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: '显示名称（如 DeepSeek）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'OpenAI 兼容接口地址（如 https://api.deepseek.com/v1）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _keyCtrl,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: _isEditing && widget.editing!.hasKey
                      ? 'API 密钥（留空保持原有密钥 ${widget.editing!.maskedKey}）'
                      : 'API 密钥（本地免密钥接口可留空）',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _modelsCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '模型列表（逗号分隔，如 deepseek-chat, deepseek-reasoner）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (_testFeedback != null) ...[
                const SizedBox(height: 8),
                Text(
                  _testFeedback!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _testOk ? MobileTheme.jade : MobileTheme.coral,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _testing || _saving ? null : _testConnection,
                      child: Text(_testing ? '测通中…' : '测试连接'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? '保存中…' : '保存并重载'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
