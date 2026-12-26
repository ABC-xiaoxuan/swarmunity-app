import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/download_service.dart';
import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../models/token_receipt_models.dart';
import '../widgets/top_toast.dart';

/// 打开「详细额度监控 & Token 小票」Apple 风格原生双页签面板。
/// [initialTab]: `0` = 额度监控，`1` = Token 小票。
Future<void> showUsageReceiptSheet(
  BuildContext context, {
  required SwarmApiClient api,
  required NodeStorage storage,
  required DashboardSnapshot? snapshot,
  int initialTab = 0,
  VoidCallback? onQuotaRefreshed,
  ValueChanged<String>? onOpenWorkId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _UsageReceiptSheetBody(
      api: api,
      storage: storage,
      snapshot: snapshot,
      initialTab: initialTab,
      onQuotaRefreshed: onQuotaRefreshed,
      onOpenWorkId: onOpenWorkId,
    ),
  );
}

class _UsageReceiptSheetBody extends StatefulWidget {
  const _UsageReceiptSheetBody({
    required this.api,
    required this.storage,
    required this.snapshot,
    required this.initialTab,
    this.onQuotaRefreshed,
    this.onOpenWorkId,
  });

  final SwarmApiClient api;
  final NodeStorage storage;
  final DashboardSnapshot? snapshot;
  final int initialTab;
  final VoidCallback? onQuotaRefreshed;
  final ValueChanged<String>? onOpenWorkId;

  @override
  State<_UsageReceiptSheetBody> createState() => _UsageReceiptSheetBodyState();
}

class _UsageReceiptSheetBodyState extends State<_UsageReceiptSheetBody> {
  late int _tabIndex; // 0 = 额度监控, 1 = Token 小票

  // 额度状态
  DetailedQuotaOverview? _quota;
  bool _loadingQuota = false;
  String? _quotaError;

  // 小票状态
  String _range = 'today';
  String _engine = 'all';
  bool _receiptDark = false;
  bool _showAllModels = false;
  bool _loadingReceipt = false;
  bool _exportingPng = false;
  String? _receiptError;
  TokenReceiptData? _receipt;
  final Map<String, TokenReceiptData> _receiptCache =
      <String, TokenReceiptData>{};
  final GlobalKey _receiptRepaintKey = GlobalKey();
  int _receiptReqSeq = 0;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab == 1 ? 1 : 0;
    _init();
  }

  Future<void> _init() async {
    final savedDark = await widget.storage.getReceiptDarkMode();
    if (mounted) {
      setState(() => _receiptDark = savedDark);
    }
    // 按当前页签懒加载：打开「额度监控」时不再白白扫盘生成小票，打开「Token 小票」时顺带静默拉额度摘要
    if (_tabIndex == 0) {
      unawaited(_loadQuota(forceRefresh: false));
    } else {
      unawaited(_loadReceipt(force: false));
      unawaited(_loadQuota(forceRefresh: false));
    }
  }

  Future<void> _loadQuota({
    required bool forceRefresh,
    bool showToast = false,
  }) async {
    if (_loadingQuota && !forceRefresh) return;
    if (mounted) {
      setState(() {
        _loadingQuota = true;
        _quotaError = null;
      });
    }
    try {
      final q = await widget.api.fetchDetailedQuota(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        _quota = q;
        _loadingQuota = false;
      });
      if (forceRefresh) {
        widget.onQuotaRefreshed?.call();
        if (showToast) _toast('已刷新实时多引擎额度');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingQuota = false;
        _quotaError = e.toString();
      });
      if (showToast) _toast('刷新失败：$e', isError: true);
    }
  }

  Future<void> _loadReceipt({
    required bool force,
    bool showToast = false,
  }) async {
    final key = '$_range:$_engine';
    final seq = ++_receiptReqSeq;
    final cached = _receiptCache[key];
    if (!force && cached != null) {
      if (mounted) {
        setState(() {
          _receipt = cached;
          _receiptError = null;
          _loadingReceipt = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _loadingReceipt = true;
        _receiptError = null;
      });
    }
    try {
      final data = await widget.api.fetchTokenReceipt(
        range: _range,
        engine: _engine,
        force: force,
      );
      _receiptCache[key] = data;
      if (!mounted || seq != _receiptReqSeq) return;
      setState(() {
        _receipt = data;
        _loadingReceipt = false;
      });
      if (force && showToast) {
        _toast('已更新 Token 小票');
      }
    } on SwarmApiException catch (e) {
      if (!mounted || seq != _receiptReqSeq) return;
      setState(() {
        _loadingReceipt = false;
        _receiptError = e.statusCode == 404
            ? '当前节点未启用「Token 小票与额度监控」插件，请在插件管理开启后查看。'
            : e.message;
      });
    } catch (e) {
      if (!mounted || seq != _receiptReqSeq) return;
      setState(() {
        _loadingReceipt = false;
        _receiptError = e.toString();
      });
    }
  }

  Future<void> _toggleReceiptDark() async {
    HapticFeedback.selectionClick();
    final next = !_receiptDark;
    setState(() => _receiptDark = next);
    await widget.storage.setReceiptDarkMode(next);
  }

  Future<void> _copyAsciiReceipt() async {
    HapticFeedback.lightImpact();
    final txt = _receipt?.asciiReceipt ?? '';
    if (txt.isEmpty) {
      _toast('暂无可复制的文字小票', isError: true);
      return;
    }
    await Clipboard.setData(ClipboardData(text: txt));
    _toast('已复制文字版 Token 小票');
  }

  Future<void> _exportReceiptPng() async {
    if (_exportingPng || _receipt == null) return;
    HapticFeedback.lightImpact();
    setState(() => _exportingPng = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary = _receiptRepaintKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('小票尚未完成绘制，请稍后重试');
      }
      final image = await boundary.toImage(pixelRatio: 3.0);
      final ui.Image imgRef = image;
      final ByteData? byteData;
      try {
        byteData = await imgRef.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        imgRef.dispose();
      }
      if (byteData == null) {
        throw StateError('生成图片字节失败');
      }
      final bytes = byteData.buffer.asUint8List();
      final r = _receipt!;
      final safeDate = r.dateLabel.replaceAll(RegExp(r'[^0-9-]'), '');
      final fileName =
          'swarmunity_receipt_${safeDate.isEmpty ? 'today' : safeDate}_${r.range}_${r.engine}.png';
      final res = await DownloadService.saveBytes(
        bytes: bytes,
        fileName: fileName,
        mimeType: 'image/png',
      );
      _toast(
        res.success
            ? '已保存高清小票：${res.fileName ?? fileName}'
            : res.message,
        isError: !res.success,
      );
    } catch (e) {
      _toast('保存图片失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _exportingPng = false);
    }
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, msg, isError: isError);
  }

  List<_ActiveCtxRow> _buildActiveContexts() {
    final items = widget.snapshot?.items ?? const <ManagedWorkItem>[];
    final rows = <_ActiveCtxRow>[];
    for (final it in items) {
      final eng = it.sourceType.toLowerCase();
      if (eng != 'agy' &&
          eng != 'codex' &&
          eng != 'opencode' &&
          eng != 'kiro') {
        continue;
      }
      if (it.userStage != 'active') continue;
      final used = it.worker?.usedTokens ?? 0;
      final ctx = it.worker?.contextSize ?? 0;
      if (used <= 0 && ctx <= 0) continue;
      final pct = ctx > 0 ? ((used / ctx) * 100).round().clamp(0, 100) : 0;
      rows.add(
        _ActiveCtxRow(
          workId: it.workId,
          title: it.title,
          engine: eng,
          used: used,
          ctx: ctx,
          pct: pct,
        ),
      );
    }
    rows.sort((a, b) {
      final cmp = b.pct.compareTo(a.pct);
      return cmp != 0 ? cmp : b.used.compareTo(a.used);
    });
    return rows.take(10).toList();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final h = MediaQuery.of(context).size.height;
    return Container(
      height: h * 0.90,
      decoration: BoxDecoration(
        color: MobileTheme.bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          // 顶部拖拽指示条
          Padding(
            padding: const EdgeInsets.only(top: 9, bottom: 4),
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: MobileTheme.textMuted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          // 顶部 Apple 分段控制器 + 刷新/关闭
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgSubtle,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Row(
                      children: [
                        _SegmentButton(
                          label: '额度监控',
                          selected: _tabIndex == 0,
                          onTap: () {
                            if (_tabIndex == 0) return;
                            HapticFeedback.selectionClick();
                            setState(() => _tabIndex = 0);
                            if (_quota == null && !_loadingQuota) {
                              _loadQuota(forceRefresh: false);
                            }
                          },
                        ),
                        _SegmentButton(
                          label: 'Token 小票',
                          selected: _tabIndex == 1,
                          onTap: () {
                            if (_tabIndex == 1) return;
                            HapticFeedback.selectionClick();
                            setState(() => _tabIndex = 1);
                            if (_receipt == null && !_loadingReceipt) {
                              _loadReceipt(force: false);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: '刷新数据',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    if (_tabIndex == 0) {
                      _loadQuota(forceRefresh: true, showToast: true);
                    } else {
                      _loadReceipt(force: true, showToast: true);
                    }
                  },
                  icon: (_tabIndex == 0 ? _loadingQuota : _loadingReceipt)
                      ? SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: MobileTheme.accent,
                          ),
                        )
                      : Icon(
                          Icons.refresh_rounded,
                          size: 20,
                          color: MobileTheme.accent,
                        ),
                ),
                IconButton(
                  tooltip: '关闭',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _tabIndex == 0 ? _buildQuotaTab() : _buildReceiptTab(),
          ),
        ],
      ),
    );
  }

  // ==================== TAB 1: Apple 风格四引擎额度监控 ====================

  Widget _buildQuotaTab() {
    if (_quota == null && _loadingQuota) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: MobileTheme.accent),
            const SizedBox(height: 12),
            Text(
              '正在读取多引擎实时额度…',
              style: TextStyle(fontSize: 13, color: MobileTheme.textMuted),
            ),
          ],
        ),
      );
    }

    final q = _quota;
    final activeContexts = _buildActiveContexts();

    return RefreshIndicator(
      color: MobileTheme.accent,
      onRefresh: () => _loadQuota(forceRefresh: true, showToast: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
        children: [
          if (_quotaError != null) ...[
            _NoticeBanner(
              text: _quotaError!,
              color: MobileTheme.coral,
              bg: MobileTheme.coralBg,
              border: MobileTheme.coralBorder,
            ),
            const SizedBox(height: 12),
          ],
          if (q != null) ...[
            // 0. 首屏核心配额速览看板（1 秒看清各引擎剩余）
            _buildQuotaHeroCard(q),
            const SizedBox(height: 18),

            // 1. agy 账号配额
            const _SectionHeader(
              icon: Icons.bolt_rounded,
              iconBg: Color(0xFF007AFF),
              title: 'agy 账号配额',
              subtitle: '5 小时 + 周窗口',
            ),
            if (q.agy.ok && q.agy.groups.isNotEmpty)
              ...q.agy.groups.map(_buildAgyGroupCard)
            else
              _ErrorBox(
                q.agy.error.isNotEmpty ? q.agy.error : '暂未获取到 agy 配额',
              ),

            const SizedBox(height: 16),

            // 2. Codex 账单余额 / 本地会话统计
            _SectionHeader(
              icon: Icons.terminal_rounded,
              iconBg: const Color(0xFF34C759),
              title: q.codex.isLocalFallback
                  ? 'Codex 本地会话统计'
                  : 'Codex 账单余额',
              subtitle: [
                if (q.codex.provider.isNotEmpty) q.codex.provider,
                if (q.codex.groupName.isNotEmpty) q.codex.groupName,
                if (q.codex.isLocalFallback) '近 ${q.codex.windowDays} 天',
              ].join(' · '),
            ),
            _buildCodexSection(q.codex),

            // 3. Kiro 配额（如果已安装 kiro-cli）
            if (q.kiro.available) ...[
              const SizedBox(height: 16),
              _SectionHeader(
                icon: Icons.auto_awesome_rounded,
                iconBg: const Color(0xFFAF52DE),
                title: 'Kiro 账号配额',
                subtitle: [
                  if (q.kiro.planName.isNotEmpty) q.kiro.planName,
                  if (q.kiro.accountDisplay.isNotEmpty) q.kiro.accountDisplay,
                ].join(' · '),
              ),
              _buildKiroSection(q.kiro),
            ],
          ],

          // 4. 活跃会话上下文水位（可点击直达会话）
          if (activeContexts.isNotEmpty) ...[
            const SizedBox(height: 16),
            _SectionHeader(
              icon: Icons.memory_rounded,
              iconBg: const Color(0xFFFF9500),
              title: '活跃会话上下文水位',
              subtitle:
                  widget.onOpenWorkId != null ? '点击可直达会话' : '来自实时快照',
            ),
            _SurfaceCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < activeContexts.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 0.6,
                        indent: 14,
                        color: MobileTheme.border,
                      ),
                    _buildActiveContextRow(activeContexts[i]),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 首屏 1 秒速览：汇总 Gemini / Claude / Codex / Kiro 关键配额与最近更新时间。
  Widget _buildQuotaHeroCard(DetailedQuotaOverview q) {
    final tiles = <_HeroMetric>[];
    final s = q.summary;

    if (s.gemini5hPct != null || s.geminiWeeklyPct != null) {
      final p5 = s.gemini5hPct ?? 100;
      final pw = s.geminiWeeklyPct;
      tiles.add(
        _HeroMetric(
          label: 'Gemini',
          value: '$p5%',
          sub: pw != null ? '5h · 周 $pw%' : '5 小时窗口',
          pct: p5.toDouble(),
          color: _pctColor(p5.toDouble()),
        ),
      );
    }
    if (s.claude5hPct != null || s.claudeWeeklyPct != null) {
      final p5 = s.claude5hPct ?? 100;
      final pw = s.claudeWeeklyPct;
      tiles.add(
        _HeroMetric(
          label: 'Claude / GPT',
          value: '$p5%',
          sub: pw != null ? '5h · 周 $pw%' : '5 小时窗口',
          pct: p5.toDouble(),
          color: _pctColor(p5.toDouble()),
        ),
      );
    }
    if (q.codex.ok) {
      if (q.codex.isLocalFallback) {
        tiles.add(
          _HeroMetric(
            label: 'Codex 今日',
            value: MobileTheme.formatTokens(q.codex.today.totalTokens),
            sub: '近7天 ${MobileTheme.formatTokens(q.codex.last7d.totalTokens)}',
            pct: null,
            color: MobileTheme.jade,
          ),
        );
      } else {
        final bal = q.codex.balance;
        tiles.add(
          _HeroMetric(
            label: 'Codex 余额',
            value: MobileTheme.formatUsd(bal),
            sub: '今日 ${MobileTheme.formatUsd(q.codex.today.actualCost)}',
            pct: null,
            color: (bal ?? 99) < 5.0 ? MobileTheme.coral : MobileTheme.indigo,
          ),
        );
      }
    }
    if (q.kiro.available && q.kiro.creditsRemaining != null) {
      final pct = q.kiro.creditsRemainingPct ?? 100.0;
      tiles.add(
        _HeroMetric(
          label: 'Kiro 剩余',
          value: MobileTheme.formatCredits(q.kiro.creditsRemaining),
          sub: '${pct.toStringAsFixed(0)}% Credits',
          pct: pct,
          color: _pctColor(pct),
        ),
      );
    }

    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '核心配额总览',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                  color: MobileTheme.text,
                ),
              ),
              const Spacer(),
              Icon(
                Icons.schedule_rounded,
                size: 13,
                color: MobileTheme.textMuted,
              ),
              const SizedBox(width: 4),
              Text(
                q.fetchedLocal.isNotEmpty ? q.fetchedLocal : '刚刚更新',
                style: TextStyle(
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                  color: MobileTheme.textMuted,
                ),
              ),
            ],
          ),
          if (tiles.isNotEmpty) ...[
            const SizedBox(height: 12),
            _FlexibleTwoColGrid(
              children: tiles
                  .map(
                    (t) => Container(
                      padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
                      decoration: BoxDecoration(
                        color: MobileTheme.bgSubtle,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 6.5,
                                height: 6.5,
                                decoration: BoxDecoration(
                                  color: t.color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  t.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            t.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 19,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                              color: MobileTheme.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            t.sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: MobileTheme.textSoft,
                            ),
                          ),
                          if (t.pct != null) ...[
                            const SizedBox(height: 6),
                            _SimpleBar(
                              fraction: (t.pct!.clamp(2.0, 100.0)) / 100.0,
                              color: t.color,
                              height: 4.5,
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 9),
          Text(
            '后台 10 分钟缓存 · 按需查询零 Token 消耗 · 下拉可强制刷新',
            style: TextStyle(fontSize: 11, color: MobileTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Color _pctColor(double pct) {
    if (pct < 20) return MobileTheme.coral;
    if (pct < 45) return MobileTheme.amber;
    return MobileTheme.jade;
  }

  Widget _buildAgyGroupCard(AgyQuotaGroup group) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              group.displayName,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: MobileTheme.text,
              ),
            ),
            if (group.description.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                group.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: MobileTheme.textMuted,
                ),
              ),
            ],
            const SizedBox(height: 11),
            for (var i = 0; i < group.buckets.length; i++) ...[
              if (i > 0) const SizedBox(height: 11),
              _QuotaProgressRow(
                label: group.buckets[i].label,
                pct: group.buckets[i].remainingPct,
                rightPrimary:
                    '${group.buckets[i].remainingPct.toStringAsFixed(0)}%',
                rightSecondary: group.buckets[i].resetIn.isNotEmpty
                    ? '${group.buckets[i].resetIn}重置'
                    : '',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCodexSection(CodexQuotaSection codex) {
    if (!codex.ok) {
      return _ErrorBox(
        codex.error.isNotEmpty ? codex.error : '暂未获取到 Codex 余额',
      );
    }

    if (codex.isLocalFallback) {
      final daily = codex.daily.reversed.take(7).toList();
      final maxTok = daily.fold<int>(
        1,
        (prev, d) => d.totalTokens > prev ? d.totalTokens : prev,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (codex.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _NoticeBanner(
                text:
                    '${codex.note}${codex.pricingNote.isNotEmpty ? '\n${codex.pricingNote}' : ''}',
                color: MobileTheme.accent,
                bg: MobileTheme.accentBg,
                border: MobileTheme.accentBorder,
              ),
            ),
          _KpiGrid(
            items: [
              _KpiItem(
                label: '今日用量',
                value: MobileTheme.formatTokens(codex.today.totalTokens),
                sub:
                    '${codex.today.requests} 轮 · 估 ${MobileTheme.formatUsd(codex.today.estimatedCost)}',
              ),
              _KpiItem(
                label: '近 7 天',
                value: MobileTheme.formatTokens(codex.last7d.totalTokens),
                sub:
                    '${codex.last7d.requests} 轮 · 估 ${MobileTheme.formatUsd(codex.last7d.estimatedCost)}',
              ),
              _KpiItem(
                label: '近 ${codex.windowDays} 天累计',
                value: MobileTheme.formatTokens(codex.total.totalTokens),
                sub:
                    '${codex.sessionsCount} 会话 · 估 ${MobileTheme.formatUsd(codex.total.estimatedCost)}',
              ),
              _KpiItem(
                label: '缓存命中率',
                value: '${codex.total.cacheHitPct.toStringAsFixed(1)}%',
                sub: '近 7 天 ${codex.last7d.cacheHitPct.toStringAsFixed(1)}%',
              ),
            ],
          ),
          if (daily.isNotEmpty) ...[
            const SizedBox(height: 10),
            _SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '每日消耗（本地统计 · 列表价估算）',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.textSoft,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final d in daily)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 44,
                            child: Text(
                              d.date.length >= 10
                                  ? d.date.substring(5)
                                  : d.date,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontFamily: 'monospace',
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ),
                          Expanded(
                            child: _SimpleBar(
                              fraction: d.totalTokens / maxTok,
                              color: MobileTheme.jade,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${MobileTheme.formatTokens(d.totalTokens)} · 估${MobileTheme.formatUsd(d.estimatedCost)}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                              color: MobileTheme.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (codex.models.isNotEmpty) ...[
            const SizedBox(height: 10),
            _SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '按模型统计（列表价估算）',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.textSoft,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final m in codex.models.take(6))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.model,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w600,
                                    color: MobileTheme.text,
                                  ),
                                ),
                                Text(
                                  '${m.requests} 轮 · ${MobileTheme.formatTokens(m.totalTokens)} · 命中 ${m.cacheHitPct.toStringAsFixed(1)}%',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '估 ${MobileTheme.formatUsd(m.estimatedCost)}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: MobileTheme.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      );
    }

    // 网关实付模式
    final daily = codex.daily.reversed.take(7).toList();
    final maxCost = daily.fold<double>(
      0.01,
      (prev, d) => d.actualCost > prev ? d.actualCost : prev,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _KpiGrid(
          items: [
            _KpiItem(
              label: codex.planName.isNotEmpty ? codex.planName : '剩余余额',
              value: MobileTheme.formatUsd(codex.balance),
              sub: codex.unit,
              warn: (codex.balance ?? 999) < 5.0,
            ),
            _KpiItem(
              label: '今日实付',
              value: MobileTheme.formatUsd(codex.today.actualCost),
              sub: '${codex.today.requests} 次请求',
            ),
            _KpiItem(
              label: '累计实付',
              value: MobileTheme.formatUsd(codex.total.actualCost),
              sub: '${MobileTheme.formatTokens(codex.total.totalTokens)} tok',
            ),
            _KpiItem(
              label: '缓存命中率',
              value: '${codex.total.cacheHitPct.toStringAsFixed(1)}%',
              sub: '今日 ${codex.today.cacheHitPct.toStringAsFixed(1)}%',
            ),
          ],
        ),
        if (daily.isNotEmpty) ...[
          const SizedBox(height: 10),
          _SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '每日实际消费',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.textSoft,
                  ),
                ),
                const SizedBox(height: 10),
                for (final d in daily)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          child: Text(
                            d.date.length >= 10 ? d.date.substring(5) : d.date,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                              color: MobileTheme.textMuted,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _SimpleBar(
                            fraction: d.actualCost / maxCost,
                            color: MobileTheme.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${MobileTheme.formatUsd(d.actualCost)} · ${d.requests}次',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                            color: MobileTheme.text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildKiroSection(KiroQuotaSection kiro) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (kiro.quotaOk) ...[
          for (final b in kiro.breakdowns)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          b.displayName,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.text,
                          ),
                        ),
                        const Spacer(),
                        if (kiro.billingCycleReset.isNotEmpty)
                          Text(
                            '${kiro.billingCycleReset} 重置${kiro.resetIn.isNotEmpty ? '（${kiro.resetIn}）' : ''}',
                            style: TextStyle(
                              fontSize: 11,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _QuotaProgressRow(
                      label:
                          '已用 ${MobileTheme.formatCredits(b.used)} / ${MobileTheme.formatCredits(b.limit)}',
                      pct: b.remainingPct,
                      rightPrimary:
                          '剩 ${MobileTheme.formatCredits(b.remaining)}',
                      rightSecondary: '${b.remainingPct.toStringAsFixed(1)}%',
                    ),
                  ],
                ),
              ),
            ),
          for (final bc in kiro.bonusCredits)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _SurfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '🎁 ${bc.name}',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: MobileTheme.text,
                            ),
                          ),
                        ),
                        if (bc.daysUntilExpiry != null)
                          Text(
                            '${bc.daysUntilExpiry} 天后到期',
                            style: TextStyle(
                              fontSize: 11,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _QuotaProgressRow(
                      label:
                          '已用 ${MobileTheme.formatCredits(bc.used)} / ${MobileTheme.formatCredits(bc.total)}',
                      pct: bc.remainingPct,
                      rightPrimary:
                          '剩 ${MobileTheme.formatCredits(bc.remaining)}',
                      rightSecondary: '${bc.remainingPct.toStringAsFixed(0)}%',
                      overrideColor: MobileTheme.openCode,
                    ),
                  ],
                ),
              ),
            ),
        ] else
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _ErrorBox(
              kiro.error.isNotEmpty ? kiro.error : '暂未获取到 Kiro 实时积分',
            ),
          ),
        if (kiro.localAvailable)
          _KpiGrid(
            items: [
              _KpiItem(
                label: '本地会话',
                value: '${kiro.localSessionsCount}',
                sub: '今日 ${kiro.localTodaySessions} 个',
              ),
              _KpiItem(
                label: '本地轮次',
                value: '${kiro.localTotalTurns}',
                sub: '工具 ${kiro.localTotalToolCalls} 次',
              ),
              _KpiItem(
                label: '本地 Credits',
                value: MobileTheme.formatCredits(kiro.localTotalCredits),
                sub: '今日 ${MobileTheme.formatCredits(kiro.localTodayCredits)}',
              ),
              _KpiItem(
                label: '本地 Token',
                value: kiro.localTotalTokens > 0
                    ? MobileTheme.formatTokens(kiro.localTotalTokens)
                    : '—',
                sub: kiro.localTotalTokens > 0 ? '含本地明细' : '按 Credits 计量',
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildActiveContextRow(_ActiveCtxRow c) {
    final barColor = c.pct >= 80
        ? MobileTheme.coral
        : c.pct >= 55
            ? MobileTheme.amber
            : MobileTheme.jade;
    final clickable = widget.onOpenWorkId != null;

    return InkWell(
      onTap: clickable
          ? () {
              HapticFeedback.selectionClick();
              Navigator.of(context).pop();
              widget.onOpenWorkId!(c.workId);
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5.5,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: MobileTheme.engineTagBg(c.engine),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    _engineLabel(c.engine),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.engineTagColor(c.engine),
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    c.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.text,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${c.pct}%',
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    color: barColor,
                  ),
                ),
                if (clickable) ...[
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: MobileTheme.textMuted,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _SimpleBar(
                    fraction: (c.pct > 0 ? c.pct : 6) / 100.0,
                    color: barColor,
                    height: 5,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${MobileTheme.formatTokens(c.used)}${c.ctx > 0 ? ' / ${MobileTheme.formatTokens(c.ctx)}' : ''}',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFamily: 'monospace',
                    color: MobileTheme.textMuted,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 2: 精致热敏 / 暗夜 Token 小票 ====================

  Widget _buildReceiptTab() {
    const ranges = <(String, String)>[
      ('today', '今日'),
      ('7d', '7 天'),
      ('30d', '30 天'),
    ];
    const engines = <(String, String)>[
      ('all', '全部'),
      ('agy', 'agy'),
      ('codex', 'Codex'),
      ('opencode', 'OpenCode'),
      ('kiro', 'Kiro'),
    ];

    return Column(
      children: [
        // 顶部紧凑筛选区（周期分段 + 引擎胶囊）
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: MobileTheme.bgSubtle,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    for (final (key, label) in ranges)
                      _SegmentButton(
                        label: label,
                        selected: _range == key,
                        onTap: () {
                          if (_range == key) return;
                          HapticFeedback.selectionClick();
                          setState(() {
                            _range = key;
                            _showAllModels = false;
                          });
                          _loadReceipt(force: false);
                        },
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 30,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final (key, label) in engines)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Material(
                          color: _engine == key
                              ? MobileTheme.accent
                              : MobileTheme.bgCard,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                            side: _engine == key
                                ? BorderSide.none
                                : BorderSide(
                                    color: MobileTheme.border
                                        .withValues(alpha: 0.8),
                                    width: 0.8,
                                  ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              if (_engine == key) return;
                              HapticFeedback.selectionClick();
                              setState(() {
                                _engine = key;
                                _showAllModels = false;
                              });
                              _loadReceipt(force: false);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 5,
                              ),
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: _engine == key
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _engine == key
                                      ? MobileTheme.onAccent
                                      : MobileTheme.textSoft,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_loadingReceipt && _receipt != null)
          LinearProgressIndicator(
            minHeight: 2,
            color: MobileTheme.accent,
            backgroundColor: Colors.transparent,
          ),

        // 票面主体（支持下拉刷新）
        Expanded(
          child: RefreshIndicator(
            color: MobileTheme.accent,
            onRefresh: () => _loadReceipt(force: true, showToast: true),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              children: [
                if (_receiptError != null)
                  _ErrorBox(_receiptError!)
                else if (_loadingReceipt && _receipt == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 56),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: MobileTheme.accent),
                          const SizedBox(height: 12),
                          Text(
                            '正在统计本地用量小票…',
                            style: TextStyle(
                              fontSize: 13,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (_receipt != null)
                  RepaintBoundary(
                    key: _receiptRepaintKey,
                    child: Container(
                      decoration: BoxDecoration(
                        color: _receiptDark
                            ? const Color(0xFF0A0D14)
                            : const Color(0xFFE7E2D8),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      padding: const EdgeInsets.all(14),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: _receiptDark ? 0.45 : 0.14),
                              blurRadius: 14,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: _buildReceiptTicket(_receipt!),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // 固定吸底操作栏（随时一键切纸色 / 复制文字 / 保存 3× 高清图）
        if (_receipt != null)
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: MobileTheme.bgElev,
              border: Border(
                top: BorderSide(
                  color: MobileTheme.border.withValues(alpha: 0.7),
                  width: 0.7,
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  OutlinedButton(
                    onPressed: _toggleReceiptDark,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: MobileTheme.text,
                      backgroundColor: MobileTheme.bgCard,
                      side: BorderSide(color: MobileTheme.borderStrong),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _receiptDark
                              ? Icons.wb_sunny_outlined
                              : Icons.dark_mode_outlined,
                          size: 16,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _receiptDark ? '暗夜' : '热敏',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _copyAsciiReceipt,
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text(
                        '复制文字',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: MobileTheme.text,
                        backgroundColor: MobileTheme.bgCard,
                        side: BorderSide(color: MobileTheme.borderStrong),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _exportingPng ? null : _exportReceiptPng,
                      icon: _exportingPng
                          ? SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: MobileTheme.onAccent,
                              ),
                            )
                          : const Icon(Icons.download_rounded, size: 16),
                      label: Text(
                        _exportingPng ? '导出中…' : '保存图片',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildReceiptTicket(TokenReceiptData r) {
    final dark = _receiptDark;
    final paperBg = dark ? const Color(0xFF161925) : const Color(0xFFFBF8F1);
    final ink = dark ? const Color(0xFFE4E4E7) : const Color(0xFF18181B);
    final muted = dark ? const Color(0xFF9CA3AF) : const Color(0xFF52525B);
    final dashColor = dark ? const Color(0xFF33394D) : const Color(0xFFD4CFC2);
    final accent = dark ? const Color(0xFF38BDF8) : const Color(0xFF007AFF);
    final saveGreen = dark ? const Color(0xFF34D399) : const Color(0xFF16A34A);

    final visibleModels =
        _showAllModels ? r.models.take(12).toList() : r.models.take(5).toList();
    final hiddenCount = (r.models.length > 12 ? 12 : r.models.length) -
        visibleModels.length;

    final totalDisplay = (r.totalTokens == 0 && r.kiroCredits > 0)
        ? '${MobileTheme.formatCredits(r.kiroCredits)} Cr'
        : MobileTheme.formatTokens(r.totalTokens);

    final summary = _quota?.summary;
    final hasQuotaBlock = summary != null &&
        (summary.gemini5hPct != null ||
            summary.geminiWeeklyPct != null ||
            summary.claude5hPct != null ||
            summary.claudeWeeklyPct != null ||
            (_quota?.kiro.available == true &&
                _quota?.kiro.creditsRemaining != null));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomPaint(
          size: const Size(double.infinity, 10),
          painter: _SerratedEdgePainter(color: paperBg, bottom: false),
        ),
        Container(
          color: paperBg,
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 品牌头
              Text(
                'SWARMUNITY',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 3,
                  color: ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                dark ? '本地 AI 用量暗夜小票' : '本地 AI 用量热敏小票',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  color: muted,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 12),

              // 元信息
              _TicketMetaRow(
                left: '节点：${r.node}',
                right: '${r.dateLabel} · ${r.rangeLabel}',
                color: muted,
              ),
              const SizedBox(height: 3),
              _TicketMetaRow(
                left: '单号：${r.receiptNo}',
                right: r.durationMinutes > 0
                    ? '会话 ${r.sessionsCount} · ${_formatDuration(r.durationMinutes)}'
                    : '会话：${r.sessionsCount} 个',
                color: muted,
              ),
              const SizedBox(height: 10),
              _TicketDashedDivider(color: dashColor),
              const SizedBox(height: 10),

              // 模型明细列头
              Row(
                children: [
                  Text(
                    '引擎 / 模型',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: muted,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '列表估算',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              if (r.models.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    '当前周期暂无本地 Token / Credits 记录',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                )
              else ...[
                for (final m in visibleModels)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                _engineLabel(m.engine),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: accent,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                m.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              MobileTheme.formatUsd(m.estimatedApiValueUsd),
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: ink,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2.5),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _formatModelDetail(m),
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontFamily: 'monospace',
                                  color: muted,
                                ),
                              ),
                            ),
                            if (m.cacheHitRate > 0) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4.5,
                                  vertical: 0.5,
                                ),
                                decoration: BoxDecoration(
                                  color: saveGreen.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '缓${m.cacheHitRate.toStringAsFixed(0)}%',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: saveGreen,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 5),
                            ],
                            Text(
                              '${m.turnsCount} 轮',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontFamily: 'monospace',
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                if (hiddenCount > 0 || (_showAllModels && r.models.length > 5))
                  Align(
                    alignment: Alignment.center,
                    child: TextButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        setState(() => _showAllModels = !_showAllModels);
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: accent,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(
                        _showAllModels
                            ? '收起明细 ▴'
                            : '展开其余 $hiddenCount 项 ▾',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
              ],

              const SizedBox(height: 4),
              _TicketDashedDivider(color: dashColor),
              const SizedBox(height: 10),

              // 汇总核心数字
              Row(
                children: [
                  Text(
                    'TOTAL TOKENS',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    totalDisplay,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: ink,
                    ),
                  ),
                ],
              ),

              // 三色 Token 构成比例条（缓存 / 输入 / 输出）
              if (r.totalTokens > 0) ...[
                const SizedBox(height: 8),
                _TokenCompositionBar(
                  inputTokens: r.inputTokens,
                  cacheReadTokens: r.cacheReadTokens,
                  outputTokens: r.outputTokens,
                  muted: muted,
                ),
              ],

              const SizedBox(height: 8),
              _TicketStatRow(
                label: '等价列表价估算（非实际扣费）',
                value: MobileTheme.formatUsd(r.estimatedApiValueUsd),
                ink: ink,
                muted: muted,
                boldValue: true,
              ),
              _TicketStatRow(
                label: '缓存命中率 / 省下列表价',
                value:
                    '${r.cacheHitRate.toStringAsFixed(1)}% · 省 ${MobileTheme.formatUsd(r.cacheSavedUsd)}',
                ink: saveGreen,
                muted: muted,
                boldValue: r.cacheSavedUsd > 0,
              ),
              if (r.kiroCredits > 0)
                _TicketStatRow(
                  label: 'Kiro Credits 消耗',
                  value: '${MobileTheme.formatCredits(r.kiroCredits)} Cr',
                  ink: ink,
                  muted: muted,
                ),
              _TicketStatRow(
                label: '对话轮次 / 工具调用 / 读文件',
                value:
                    '${r.turnsCount} 轮 · ${r.toolCallsCount} 次 · ${r.filesReadCount} 份',
                ink: ink,
                muted: muted,
              ),
              if (r.peakContextTokens > 0 || r.avgTokensPerTurn > 0)
                _TicketStatRow(
                  label: '单会话峰值 / 场均 Token',
                  value:
                      '${MobileTheme.formatTokens(r.peakContextTokens)} · ${MobileTheme.formatTokens(r.avgTokensPerTurn)}',
                  ink: ink,
                  muted: muted,
                ),

              // 附带实时剩余额度摘要
              if (hasQuotaBlock) ...[
                const SizedBox(height: 8),
                _TicketDashedDivider(color: dashColor),
                const SizedBox(height: 8),
                Text(
                  '当前账号剩余配额',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 4),
                if (summary.gemini5hPct != null ||
                    summary.geminiWeeklyPct != null)
                  _TicketStatRow(
                    label: 'Gemini 剩余',
                    value:
                        '5h ${summary.gemini5hPct ?? '—'}% · 周 ${summary.geminiWeeklyPct ?? '—'}%',
                    ink: ink,
                    muted: muted,
                  ),
                if (summary.claude5hPct != null ||
                    summary.claudeWeeklyPct != null)
                  _TicketStatRow(
                    label: 'Claude / GPT 剩余',
                    value:
                        '5h ${summary.claude5hPct ?? '—'}% · 周 ${summary.claudeWeeklyPct ?? '—'}%',
                    ink: ink,
                    muted: muted,
                  ),
                if (_quota?.kiro.available == true &&
                    _quota?.kiro.creditsRemaining != null)
                  _TicketStatRow(
                    label: 'Kiro Credits 剩余',
                    value:
                        '${MobileTheme.formatCredits(_quota!.kiro.creditsRemaining)} / ${MobileTheme.formatCredits(_quota!.kiro.creditsLimit)}',
                    ink: ink,
                    muted: muted,
                  ),
              ],

              if (r.funComparison.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '☕ ${r.funComparison}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 10),
              Text(
                r.pricingNote,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: muted),
              ),
              const SizedBox(height: 12),

              // 条形码
              SizedBox(
                height: 38,
                child: CustomPaint(
                  painter: _BarcodePainter(
                    code: r.barcodeText,
                    color: ink,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '* ${r.barcodeText} *',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10.5,
                  letterSpacing: 1.0,
                  color: muted,
                ),
              ),
            ],
          ),
        ),
        CustomPaint(
          size: const Size(double.infinity, 10),
          painter: _SerratedEdgePainter(color: paperBg, bottom: true),
        ),
      ],
    );
  }

  String _formatDuration(int minutes) {
    if (minutes < 60) return '$minutes分';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h小时' : '$h时$m分';
  }

  String _formatModelDetail(TokenReceiptModelRow m) {
    if (m.engine == 'kiro' && m.totalTokens == 0 && m.credits > 0) {
      return '消耗 ${MobileTheme.formatCredits(m.credits)} Credits';
    }
    final base =
        '入 ${MobileTheme.formatTokens(m.inputTokens)} · 缓 ${MobileTheme.formatTokens(m.cacheReadTokens)} · 出 ${MobileTheme.formatTokens(m.outputTokens)}';
    return m.credits > 0
        ? '$base · ${MobileTheme.formatCredits(m.credits)} Cr'
        : base;
  }

  String _engineLabel(String eng) {
    return switch (eng.toLowerCase()) {
      'codex' => 'Codex',
      'opencode' => 'OpenCode',
      'kiro' => 'Kiro',
      _ => 'agy',
    };
  }
}

class _HeroMetric {
  const _HeroMetric({
    required this.label,
    required this.value,
    required this.sub,
    required this.pct,
    required this.color,
  });

  final String label;
  final String value;
  final String sub;
  final double? pct;
  final Color color;
}

class _ActiveCtxRow {
  const _ActiveCtxRow({
    required this.workId,
    required this.title,
    required this.engine,
    required this.used,
    required this.ctx,
    required this.pct,
  });

  final String workId;
  final String title;
  final String engine;
  final int used;
  final int ctx;
  final int pct;
}

class _TokenCompositionBar extends StatelessWidget {
  const _TokenCompositionBar({
    required this.inputTokens,
    required this.cacheReadTokens,
    required this.outputTokens,
    required this.muted,
  });

  final int inputTokens;
  final int cacheReadTokens;
  final int outputTokens;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    final sum = inputTokens + cacheReadTokens + outputTokens;
    if (sum <= 0) return const SizedBox.shrink();
    final cacheFlex = ((cacheReadTokens / sum) * 1000).round().clamp(0, 1000);
    final inputFlex = ((inputTokens / sum) * 1000).round().clamp(0, 1000);
    final outFlex = ((outputTokens / sum) * 1000).round().clamp(0, 1000);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: SizedBox(
            height: 6,
            child: Row(
              children: [
                if (cacheFlex > 0)
                  Expanded(
                    flex: cacheFlex < 15 ? 15 : cacheFlex,
                    child: Container(color: const Color(0xFF34C759)),
                  ),
                if (inputFlex > 0)
                  Expanded(
                    flex: inputFlex < 15 ? 15 : inputFlex,
                    child: Container(color: const Color(0xFF007AFF)),
                  ),
                if (outFlex > 0)
                  Expanded(
                    flex: outFlex < 15 ? 15 : outFlex,
                    child: Container(color: const Color(0xFFAF52DE)),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: 10,
          runSpacing: 3,
          children: [
            _LegendDot(
              color: const Color(0xFF34C759),
              label: '缓存 ${MobileTheme.formatTokens(cacheReadTokens)}',
              textColor: muted,
            ),
            _LegendDot(
              color: const Color(0xFF007AFF),
              label: '输入 ${MobileTheme.formatTokens(inputTokens)}',
              textColor: muted,
            ),
            _LegendDot(
              color: const Color(0xFFAF52DE),
              label: '输出 ${MobileTheme.formatTokens(outputTokens)}',
              textColor: muted,
            ),
          ],
        ),
      ],
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({
    required this.color,
    required this.label,
    required this.textColor,
  });

  final Color color;
  final String label;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6.5,
          height: 6.5,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontFamily: 'monospace',
            color: textColor,
          ),
        ),
      ],
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 7.5),
          decoration: BoxDecoration(
            color: selected ? MobileTheme.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(8.5),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: MobileTheme.shadowColor,
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? MobileTheme.text : MobileTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.iconBg,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color iconBg;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(icon, size: 13.5, color: Colors.white),
          ),
          const SizedBox(width: 7),
          Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: MobileTheme.text,
            ),
          ),
          const SizedBox(width: 8),
          if (subtitle.isNotEmpty)
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
              ),
            ),
        ],
      ),
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  const _SurfaceCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(
          color: MobileTheme.isDark
              ? MobileTheme.border
              : MobileTheme.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: padding == EdgeInsets.zero
          ? child
          : Padding(padding: padding, child: child),
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({
    required this.text,
    required this.color,
    required this.bg,
    required this.border,
  });

  final String text;
  final Color color;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: border),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: color, height: 1.4),
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return _NoticeBanner(
      text: message,
      color: MobileTheme.textSoft,
      bg: MobileTheme.bgSubtle,
      border: MobileTheme.borderStrong,
    );
  }
}

class _QuotaProgressRow extends StatelessWidget {
  const _QuotaProgressRow({
    required this.label,
    required this.pct,
    required this.rightPrimary,
    required this.rightSecondary,
    this.overrideColor,
  });

  final String label;
  final double pct;
  final String rightPrimary;
  final String rightSecondary;
  final Color? overrideColor;

  @override
  Widget build(BuildContext context) {
    final fillColor = overrideColor ??
        (pct < 20
            ? MobileTheme.coral
            : pct < 45
                ? MobileTheme.amber
                : MobileTheme.jade);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 12.5, color: MobileTheme.textSoft),
              ),
            ),
            Text(
              rightPrimary,
              style: TextStyle(
                fontSize: 13.5,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w800,
                color: MobileTheme.text,
              ),
            ),
            if (rightSecondary.isNotEmpty) ...[
              const SizedBox(width: 4),
              Text(
                '· $rightSecondary',
                style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
              ),
            ],
          ],
        ),
        const SizedBox(height: 5),
        _SimpleBar(
          fraction: (pct.clamp(2.0, 100.0)) / 100.0,
          color: fillColor,
          height: 7,
        ),
      ],
    );
  }
}

class _SimpleBar extends StatelessWidget {
  const _SimpleBar({
    required this.fraction,
    required this.color,
    this.height = 6,
  });

  final double fraction;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: Container(
        height: height,
        color: MobileTheme.bgSubtle,
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: fraction.clamp(0.03, 1.0),
          child: Container(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ),
      ),
    );
  }
}

/// 自适应双列布局（替代硬编码纵横比的 GridView，杜绝大字体手机竖向溢出）。
class _FlexibleTwoColGrid extends StatelessWidget {
  const _FlexibleTwoColGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 8));
      final left = children[i];
      final right = i + 1 < children.length ? children[i + 1] : null;
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: left),
              const SizedBox(width: 8),
              Expanded(child: right ?? const SizedBox.shrink()),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

class _KpiItem {
  const _KpiItem({
    required this.label,
    required this.value,
    required this.sub,
    this.warn = false,
  });

  final String label;
  final String value;
  final String sub;
  final bool warn;
}

class _KpiGrid extends StatelessWidget {
  const _KpiGrid({required this.items});

  final List<_KpiItem> items;

  @override
  Widget build(BuildContext context) {
    return _FlexibleTwoColGrid(
      children: items
          .map(
            (it) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: it.warn ? MobileTheme.coralBg : MobileTheme.bgCard,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: it.warn
                      ? MobileTheme.coralBorder
                      : (MobileTheme.isDark
                          ? MobileTheme.border
                          : MobileTheme.border.withValues(alpha: 0.65)),
                  width: 0.8,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    it.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    it.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w800,
                      color: it.warn ? MobileTheme.coral : MobileTheme.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    it.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: MobileTheme.textSoft,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }
}

class _TicketMetaRow extends StatelessWidget {
  const _TicketMetaRow({
    required this.left,
    required this.right,
    required this.color,
  });

  final String left;
  final String right;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            left,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 11,
              color: color,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          right,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _TicketStatRow extends StatelessWidget {
  const _TicketStatRow({
    required this.label,
    required this.value,
    required this.ink,
    required this.muted,
    this.boldValue = false,
  });

  final String label;
  final String value;
  final Color ink;
  final Color muted;
  final bool boldValue;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 11.5, color: muted),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: boldValue ? 12.5 : 11.5,
              fontWeight: boldValue ? FontWeight.w800 : FontWeight.w600,
              color: ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _TicketDashedDivider extends StatelessWidget {
  const _TicketDashedDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = (constraints.maxWidth / 8).floor().clamp(8, 80);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List<Widget>.generate(
            count,
            (_) => Container(width: 4, height: 1, color: color),
          ),
        );
      },
    );
  }
}

class _SerratedEdgePainter extends CustomPainter {
  const _SerratedEdgePainter({required this.color, required this.bottom});

  final Color color;
  final bool bottom;

  @override
  void paint(Canvas canvas, Size size) {
    const teeth = 26;
    final step = size.width / teeth;
    final path = Path();
    if (!bottom) {
      path.moveTo(0, size.height);
      for (var i = 0; i < teeth; i++) {
        path.lineTo(i * step, size.height);
        path.lineTo((i + 0.5) * step, 0);
        path.lineTo((i + 1) * step, size.height);
      }
      path.close();
    } else {
      path.moveTo(0, 0);
      for (var i = 0; i < teeth; i++) {
        path.lineTo(i * step, 0);
        path.lineTo((i + 0.5) * step, size.height);
        path.lineTo((i + 1) * step, 0);
      }
      path.close();
    }
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SerratedEdgePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.bottom != bottom;
}

class _BarcodePainter extends CustomPainter {
  const _BarcodePainter({required this.code, required this.color});

  final String code;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final text = code.trim().isEmpty ? 'SWARMUNITY' : code.trim();
    final bars = <(double, double)>[];
    var x = 0.0;
    bars.add((x, 2.0));
    x += 4.0;
    bars.add((x, 1.0));
    x += 3.0;
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      final bits = <double>[
        ((c >> 0) & 1) == 1 ? 2.5 : 1.1,
        ((c >> 1) & 1) == 1 ? 2.0 : 1.0,
        ((c >> 2) & 1) == 1 ? 2.6 : 1.1,
        ((c >> 3) & 1) == 1 ? 1.8 : 1.0,
        ((c >> 4) & 1) == 1 ? 2.2 : 1.1,
        ((c >> 5) & 1) == 1 ? 1.6 : 1.0,
      ];
      for (var j = 0; j < bits.length; j += 2) {
        bars.add((x, bits[j]));
        x += bits[j] + bits[j + 1];
      }
    }
    bars.add((x, 1.0));
    x += 3.0;
    bars.add((x, 2.0));
    x += 2.0;

    final totalW = x < 120 ? 120.0 : x;
    final scale = size.width / totalW;
    final paint = Paint()..color = color;
    for (final (bx, bw) in bars) {
      canvas.drawRect(
        Rect.fromLTWH(bx * scale, 0, (bw * scale).clamp(0.8, 12.0), size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BarcodePainter oldDelegate) =>
      oldDelegate.code != code || oldDelegate.color != color;
}
