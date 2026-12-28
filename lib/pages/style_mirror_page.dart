import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/style_mirror_models.dart';
import '../models/swarm_models.dart';
import '../widgets/top_toast.dart';

/// 1:1 原生复刻 Swarmunity `StyleMirrorModal.jsx`（🧠 思维镜像 · 长期风格复盘）。
/// 包含 4 大页签：风格档案 / 长期复盘 / 预测反馈 / 长效设置，全量支持 Apple 浅色与深色切换。
class StyleMirrorPage extends StatefulWidget {
  const StyleMirrorPage({
    super.key,
    required this.api,
    this.availableModels = const <CatalogOption>[],
  });

  final SwarmApiClient api;
  final List<CatalogOption> availableModels;

  @override
  State<StyleMirrorPage> createState() => _StyleMirrorPageState();
}

class _StyleMirrorPageState extends State<StyleMirrorPage> {
  static const List<String> _categories = <String>[
    '产品与交互',
    '工程与实验',
    '沟通风格',
    '优先级与止损',
    '个人偏好',
  ];

  int _tabIndex = 0; // 0=档案, 1=复盘, 2=反馈, 3=设置
  StyleMirrorState? _style;
  bool _loading = true;
  String? _error;
  Timer? _pollTimer;

  // 风格档案编辑与筛选状态
  final TextEditingController _summaryCtrl = TextEditingController();
  bool _savingSummary = false;
  String _ruleCatFilter = 'ALL';
  final TextEditingController _ruleSearchCtrl = TextEditingController();
  bool _showArchivedRules = false;
  bool _showExemplars = false;

  // 复盘分页状态
  final List<StyleReviewItem> _reviews = <StyleReviewItem>[];
  int _reviewsTotal = 0;
  bool _loadingReviews = false;
  bool _reviewsLoadedOnce = false;
  bool _showDigests = false;

  // 反馈分页状态
  final List<StyleFeedbackItem> _feedbacks = <StyleFeedbackItem>[];
  int _feedbackTotal = 0;
  bool _loadingFeedback = false;
  bool _feedbackLoadedOnce = false;
  String _fbOutcome = '';
  final TextEditingController _fbSearchCtrl = TextEditingController();

  // 长效设置表单状态
  bool _autoPredict = true;
  bool _autoLearn = true;
  int _intervalHours = 6;
  String _predictModel = '';
  bool _savingConfig = false;

  @override
  void initState() {
    super.initState();
    _loadStyle();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _summaryCtrl.dispose();
    _ruleSearchCtrl.dispose();
    _fbSearchCtrl.dispose();
    super.dispose();
  }

  void _applyStyleState(StyleMirrorState st, {bool syncDrafts = true}) {
    _style = st;
    if (syncDrafts) {
      _summaryCtrl.text = st.profile.identitySummary;
      _autoPredict = st.config.autoPredict;
      _autoLearn = st.config.autoLearn;
      _intervalHours = st.config.learnIntervalHours;
      _predictModel = st.config.predictModel;
    }
    _syncPolling(st.learning);
  }

  void _syncPolling(bool learning) {
    if (learning) {
      _pollTimer ??= Timer.periodic(const Duration(seconds: 3), (_) {
        _loadStyle(silent: true);
      });
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _loadStyle({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final st = await widget.api.fetchStyleMirror();
      if (!mounted) return;
      final prevLearning = _style?.learning == true;
      setState(() {
        _applyStyleState(st, syncDrafts: !silent);
        _loading = false;
      });
      if (prevLearning && !st.learning) {
        _toast('思维镜像更新完成（v${st.profile.version}）');
        if (_tabIndex == 1) _loadReviews(reset: true);
        if (_tabIndex == 2) _loadFeedback(reset: true);
      }
    } catch (e) {
      if (!mounted) return;
      if (!silent) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _loadReviews({required bool reset}) async {
    if (_loadingReviews) return;
    setState(() => _loadingReviews = true);
    try {
      final res = await widget.api.fetchStyleReviews(
        limit: 25,
        offset: reset ? 0 : _reviews.length,
      );
      if (!mounted) return;
      setState(() {
        if (reset) _reviews.clear();
        _reviews.addAll(res.items);
        _reviewsTotal = res.total;
        _reviewsLoadedOnce = true;
        _loadingReviews = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingReviews = false);
      _toast('加载复盘日志失败：$e', isError: true);
    }
  }

  Future<void> _loadFeedback({required bool reset}) async {
    if (_loadingFeedback) return;
    setState(() => _loadingFeedback = true);
    try {
      final res = await widget.api.fetchStyleFeedback(
        outcome: _fbOutcome,
        query: _fbSearchCtrl.text,
        limit: 40,
        offset: reset ? 0 : _feedbacks.length,
      );
      if (!mounted) return;
      setState(() {
        if (reset) _feedbacks.clear();
        _feedbacks.addAll(res.items);
        _feedbackTotal = res.total;
        _feedbackLoadedOnce = true;
        _loadingFeedback = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingFeedback = false);
      _toast('加载预测反馈失败：$e', isError: true);
    }
  }

  Future<void> _triggerLearn({bool forceFull = false}) async {
    try {
      final st = await widget.api.triggerStyleLearn(forceFull: forceFull);
      if (!mounted) return;
      setState(() => _applyStyleState(st, syncDrafts: false));
      _toast(forceFull ? '已开始分批全量重学历史会话…' : '已开始后台增量提炼与复盘…');
    } catch (e) {
      _toast('触发学习失败：$e', isError: true);
    }
  }

  Future<void> _triggerRollup() async {
    try {
      final st = await widget.api.triggerStyleRollup();
      if (!mounted) return;
      setState(() => _applyStyleState(st, syncDrafts: false));
      _toast('已启动深度阶段总复盘…');
    } catch (e) {
      _toast('触发总复盘失败：$e', isError: true);
    }
  }

  Future<void> _saveSummary({bool? toggleLock}) async {
    if (_savingSummary) return;
    setState(() => _savingSummary = true);
    try {
      final st = await widget.api.saveStyleSummary(
        text: toggleLock == null ? _summaryCtrl.text.trim() : null,
        locked: toggleLock,
      );
      if (!mounted) return;
      setState(() {
        _applyStyleState(st, syncDrafts: false);
        _savingSummary = false;
      });
      _toast(
        toggleLock != null
            ? (st.profile.identitySummaryLocked ? '已锁定总体风格' : '已解锁总体风格')
            : '总体风格已保存',
      );
    } catch (e) {
      if (mounted) setState(() => _savingSummary = false);
      _toast('保存失败：$e', isError: true);
    }
  }

  Future<void> _openAddRuleDialog() async {
    final nextState = await showDialog<StyleMirrorState>(
      context: context,
      builder: (_) => _AddStyleRuleDialog(
        categories: _categories,
        onSubmit: ({
          required String category,
          required String trigger,
          required String pattern,
        }) =>
            widget.api.addStyleRule(
          category: category,
          trigger: trigger,
          pattern: pattern,
          locked: true,
        ),
        onError: (err) => _toast('添加失败：$err', isError: true),
      ),
    );
    if (!mounted || nextState == null) return;
    setState(() => _applyStyleState(nextState, syncDrafts: false));
    _toast('已写入决策铁律');
  }

  Future<void> _toggleRuleLock(StyleRule rule) async {
    try {
      final st = await widget.api.updateStyleRule(
        rule.id,
        locked: !rule.locked,
      );
      if (st != null && mounted) {
        setState(() => _applyStyleState(st, syncDrafts: false));
      }
    } catch (e) {
      _toast('更新失败：$e', isError: true);
    }
  }

  Future<void> _restoreRule(StyleRule rule) async {
    try {
      final st = await widget.api.restoreStyleRule(rule.id);
      if (st != null && mounted) {
        setState(() => _applyStyleState(st, syncDrafts: false));
      }
      _toast('已恢复该规则');
    } catch (e) {
      _toast('恢复失败：$e', isError: true);
    }
  }

  Future<void> _deleteRule(StyleRule rule) async {
    try {
      final st = await widget.api.deleteStyleRule(rule.id);
      if (st != null && mounted) {
        setState(() => _applyStyleState(st, syncDrafts: false));
      }
      _toast('已删除该规则');
    } catch (e) {
      _toast('删除失败：$e', isError: true);
    }
  }

  Future<void> _deleteExemplar(StyleExemplar ex) async {
    try {
      final st = await widget.api.deleteStyleExemplar(ex.id);
      if (st != null && mounted) {
        setState(() => _applyStyleState(st, syncDrafts: false));
      }
      _toast('已删除语感范例');
    } catch (e) {
      _toast('删除失败：$e', isError: true);
    }
  }

  Future<void> _saveConfig() async {
    if (_savingConfig) return;
    setState(() => _savingConfig = true);
    try {
      final st = await widget.api.saveStyleConfig(
        autoPredict: _autoPredict,
        autoLearn: _autoLearn,
        learnIntervalHours: _intervalHours,
        predictModel: _predictModel,
      );
      if (!mounted) return;
      setState(() {
        _applyStyleState(st, syncDrafts: true);
        _savingConfig = false;
      });
      _toast('长效风格设置已保存');
    } catch (e) {
      if (mounted) setState(() => _savingConfig = false);
      _toast('保存设置失败：$e', isError: true);
    }
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, msg, isError: isError);
  }

  void _switchTab(int idx) {
    HapticFeedback.selectionClick();
    setState(() => _tabIndex = idx);
    if (idx == 1 && !_reviewsLoadedOnce) {
      _loadReviews(reset: true);
    } else if (idx == 2 && !_feedbackLoadedOnce) {
      _loadFeedback(reset: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final st = _style;
    final prof = st?.profile;
    final metrics = st?.metrics;
    final learning = st?.learning == true;

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        title: Row(
          children: [
            Text(
              '思维镜像',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: MobileTheme.text,
              ),
            ),
            if (prof != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: MobileTheme.accentBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: MobileTheme.accentBorder),
                ),
                child: Text(
                  'v${prof.version}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (st != null) ...[
            TextButton(
              onPressed: learning ? null : _triggerRollup,
              style: TextButton.styleFrom(
                foregroundColor: MobileTheme.indigo,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 32),
              ),
              child: const Text(
                '总复盘',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                onPressed: learning ? null : () => _triggerLearn(forceFull: false),
                style: FilledButton.styleFrom(
                  backgroundColor: MobileTheme.accent,
                  foregroundColor: MobileTheme.onAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(0, 31),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                child: Text(
                  learning ? '提炼中…' : '增量学习',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : _error != null || st == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error ?? '暂无思维镜像数据',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: MobileTheme.coral),
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _loadStyle,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    // 4 格核心指标条
                    _buildMetricsStrip(prof!, metrics!),
                    if (learning || st.learnStatus.isNotEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        color: learning
                            ? MobileTheme.indigoBg
                            : MobileTheme.bgSubtle,
                        child: Row(
                          children: [
                            if (learning) ...[
                              SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: MobileTheme.indigo,
                                ),
                              ),
                              const SizedBox(width: 7),
                            ],
                            Expanded(
                              child: Text(
                                '${st.learnStatus.isNotEmpty ? st.learnStatus : '正在后台提炼风格…'}${prof.lastLearnedLocal.isNotEmpty && !learning ? ' · 上次 ${prof.lastLearnedLocal}' : ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: learning
                                      ? MobileTheme.indigo
                                      : MobileTheme.textSoft,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    // 4 页签栏（全宽 Apple 分段样式）
                    Container(
                      color: MobileTheme.bg,
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: MobileTheme.bgSubtle,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Row(
                          children: [
                            _TabPill(
                              label: '档案(${prof.rules.length})',
                              selected: _tabIndex == 0,
                              onTap: () => _switchTab(0),
                            ),
                            _TabPill(
                              label: '复盘(${metrics.totalReviews})',
                              selected: _tabIndex == 1,
                              onTap: () => _switchTab(1),
                            ),
                            _TabPill(
                              label: '反馈(${metrics.totalFeedback})',
                              selected: _tabIndex == 2,
                              onTap: () => _switchTab(2),
                            ),
                            _TabPill(
                              label: '设置',
                              selected: _tabIndex == 3,
                              onTap: () => _switchTab(3),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Divider(height: 1, color: MobileTheme.border),
                    Expanded(
                      child: switch (_tabIndex) {
                        0 => _buildProfileTab(prof),
                        1 => _buildReviewsTab(st),
                        2 => _buildFeedbackTab(),
                        _ => _buildConfigTab(st),
                      },
                    ),
                  ],
                ),
    );
  }

  Widget _buildMetricsStrip(StyleProfile prof, StyleMetrics m) {
    return Container(
      color: MobileTheme.bgElev,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Row(
        children: [
          _StatTile(
            value: '${prof.rules.length}',
            sub: prof.archivedRules.isNotEmpty
                ? '+${prof.archivedRules.length} 归档'
                : '决策规则',
          ),
          const SizedBox(width: 8),
          _StatTile(
            value: '${m.sessionDigestsCount > 0 ? m.sessionDigestsCount : prof.totalSessionsAnalyzed}',
            sub: '会话卡',
          ),
          const SizedBox(width: 8),
          _StatTile(
            value: '${m.totalReviews}',
            sub: '历史复盘',
          ),
          const SizedBox(width: 8),
          _StatTile(
            value: m.totalFeedback > 0
                ? '${m.adoptionRate.toStringAsFixed(1)}%'
                : '—',
            sub: m.totalFeedback >= 10
                ? '近20次 ${m.recentAdoptionRate.toStringAsFixed(0)}%'
                : '全量命中',
            highlight: true,
          ),
        ],
      ),
    );
  }

  // ==================== TAB 0: 风格档案 ====================

  Widget _buildProfileTab(StyleProfile prof) {
    final q = _ruleSearchCtrl.text.trim().toLowerCase();
    final filteredRules = prof.rules.where((r) {
      if (_ruleCatFilter != 'ALL' && r.category != _ruleCatFilter) return false;
      if (q.isNotEmpty &&
          !'${r.trigger} ${r.pattern} ${r.category}'.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();

    return RefreshIndicator(
      color: MobileTheme.accent,
      onRefresh: () => _loadStyle(silent: false),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
        children: [
          // 总体办事风格卡片
          _CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '总体办事风格',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _savingSummary
                          ? null
                          : () => _saveSummary(
                                toggleLock: !prof.identitySummaryLocked,
                              ),
                      icon: Icon(
                        prof.identitySummaryLocked
                            ? Icons.lock_rounded
                            : Icons.lock_open_rounded,
                        size: 15,
                      ),
                      label: Text(
                        prof.identitySummaryLocked ? '已锁定' : '未锁定',
                        style: const TextStyle(fontSize: 12),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: prof.identitySummaryLocked
                            ? MobileTheme.amber
                            : MobileTheme.textMuted,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    FilledButton(
                      onPressed: _savingSummary ? null : () => _saveSummary(),
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 28),
                      ),
                      child: const Text('保存', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _summaryCtrl,
                  minLines: 3,
                  maxLines: 6,
                  style: TextStyle(
                    fontSize: 13,
                    color: MobileTheme.text,
                    height: 1.5,
                  ),
                  decoration: const InputDecoration(
                    hintText: '总结你的决策节奏、验收标准与沟通习惯…',
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 规则工具栏：搜索 + 新增铁律 + 分类筛选
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ruleSearchCtrl,
                  onChanged: (_) => setState(() {}),
                  style: TextStyle(fontSize: 13, color: MobileTheme.text),
                  decoration: InputDecoration(
                    hintText: '搜索规则关键词…',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: MobileTheme.textMuted,
                    ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _openAddRuleDialog,
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('加铁律'),
                style: FilledButton.styleFrom(
                  backgroundColor: MobileTheme.accent,
                  foregroundColor: MobileTheme.onAccent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final c in <String>['ALL', ..._categories])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(c == 'ALL' ? '全部' : c),
                      selected: _ruleCatFilter == c,
                      onSelected: (_) => setState(() => _ruleCatFilter = c),
                      showCheckmark: false,
                      selectedColor: MobileTheme.accent,
                      backgroundColor: MobileTheme.bgCard,
                      side: BorderSide(
                        color: _ruleCatFilter == c
                            ? MobileTheme.accent
                            : MobileTheme.border,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 11.5,
                        fontWeight: _ruleCatFilter == c
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: _ruleCatFilter == c
                            ? MobileTheme.onAccent
                            : MobileTheme.textSoft,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          if (filteredRules.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  '暂无匹配的决策规则',
                  style: TextStyle(fontSize: 13, color: MobileTheme.textMuted),
                ),
              ),
            )
          else
            for (final r in filteredRules) _buildRuleCard(r),

          // 已归档规则折叠区
          if (prof.archivedRules.isNotEmpty) ...[
            const SizedBox(height: 6),
            _CollapsibleSection(
              title: '📦 已归档 / 归并规则（${prof.archivedRules.length} 条，随时可恢复）',
              expanded: _showArchivedRules,
              onToggle: () =>
                  setState(() => _showArchivedRules = !_showArchivedRules),
              children: prof.archivedRules
                  .map((r) => _buildRuleCard(r, archived: true))
                  .toList(),
            ),
          ],

          // 真实语感范例折叠区
          if (prof.exemplars.isNotEmpty) ...[
            const SizedBox(height: 8),
            _CollapsibleSection(
              title: '💬 真实语感范例（${prof.exemplars.length} 条）',
              expanded: _showExemplars,
              onToggle: () =>
                  setState(() => _showExemplars = !_showExemplars),
              children: prof.exemplars.map((ex) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _CardBox(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                ex.context,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: MobileTheme.textMuted,
                                ),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: MobileTheme.textMuted,
                              ),
                              onPressed: () => _deleteExemplar(ex),
                            ),
                          ],
                        ),
                        Text(
                          '「${ex.userQuote}」',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: MobileTheme.text,
                          ),
                        ),
                        if (ex.takeaway.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            '要点：${ex.takeaway}',
                            style: TextStyle(
                              fontSize: 12,
                              color: MobileTheme.textSoft,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRuleCard(StyleRule r, {bool archived = false}) {
    final confPct = (r.confidence * 100).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: MobileTheme.bgCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: r.locked ? MobileTheme.amberBorder : MobileTheme.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: MobileTheme.indigoBg,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    r.category,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.indigo,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  archived
                      ? (r.archiveReason.isNotEmpty ? r.archiveReason : '已归档')
                      : '置信 $confPct% · ${r.evidenceCount} 次证据',
                  style: TextStyle(fontSize: 11, color: MobileTheme.textMuted),
                ),
                const Spacer(),
                if (archived)
                  TextButton(
                    onPressed: () => _restoreRule(r),
                    style: TextButton.styleFrom(
                      foregroundColor: MobileTheme.accent,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('恢复', style: TextStyle(fontSize: 12)),
                  )
                else
                  IconButton(
                    tooltip: r.locked ? '解锁' : '锁定为铁律',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      r.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                      size: 16,
                      color: r.locked
                          ? MobileTheme.amber
                          : MobileTheme.textMuted,
                    ),
                    onPressed: () => _toggleRuleLock(r),
                  ),
                IconButton(
                  tooltip: '删除规则',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 16,
                    color: MobileTheme.coral,
                  ),
                  onPressed: () => _deleteRule(r),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '当：${r.trigger}',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: MobileTheme.textSoft,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '→ ${r.pattern}',
              style: TextStyle(
                fontSize: 13,
                color: MobileTheme.text,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== TAB 1: 长期复盘 ====================

  Widget _buildReviewsTab(StyleMirrorState st) {
    final prof = st.profile;
    return RefreshIndicator(
      color: MobileTheme.accent,
      onRefresh: () async {
        await _loadStyle(silent: false);
        await _loadReviews(reset: true);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
      children: [
        if (prof.longTermChronicle.isNotEmpty) ...[
          _CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '🏛 长期演进年鉴',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    const Spacer(),
                    if (prof.lastRollupLocal.isNotEmpty)
                      Text(
                        '上次总复盘 ${prof.lastRollupLocal}',
                        style: TextStyle(
                          fontSize: 11,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  prof.longTermChronicle,
                  style: TextStyle(
                    fontSize: 13,
                    color: MobileTheme.textSoft,
                    height: 1.55,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        if (prof.projectPatterns.isNotEmpty) ...[
          _CardBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '🗂 分项目专属工作法（预测时按项目自动召回）',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.text,
                  ),
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < prof.projectPatterns.length; i++) ...[
                  if (i > 0) Divider(height: 14, color: MobileTheme.border),
                  Text(
                    '📁 ${prof.projectPatterns[i].project}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.accent,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    prof.projectPatterns[i].pattern,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: MobileTheme.textSoft,
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        if (prof.milestoneReviews.isNotEmpty) ...[
          Text(
            '🏔 阶段总复盘里程碑（${prof.milestoneReviews.length}）',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: MobileTheme.text,
            ),
          ),
          const SizedBox(height: 8),
          for (final ms in prof.milestoneReviews)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CardBox(
                borderColor: MobileTheme.amberBorder,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ms.title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${ms.local} · ${ms.sessionsCovered} 会话 / ${ms.feedbackCovered} 反馈 · 命中 ${ms.adoptionRate.toStringAsFixed(1)}%',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                    if (ms.coreInsights.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        '核心高杠杆规律：',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.jade,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final ins in ms.coreInsights)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '• $ins',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: MobileTheme.text,
                              height: 1.45,
                            ),
                          ),
                        ),
                    ],
                    if (ms.antiPatterns.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '预测误区与避坑：',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.amber,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final ap in ms.antiPatterns)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '⚠ $ap',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: MobileTheme.textSoft,
                              height: 1.45,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
        ],

        if (st.sessionDigests.isNotEmpty) ...[
          _CollapsibleSection(
            title: '🧾 永久会话决策记忆卡（共 ${st.sessionDigests.length} 个会话）',
            expanded: _showDigests,
            onToggle: () => setState(() => _showDigests = !_showDigests),
            children: st.sessionDigests.map((dg) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _CardBox(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              dg.title,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.text,
                              ),
                            ),
                          ),
                          Text(
                            '${dg.turnsCovered} 轮 · ${dg.lastUpdatedLocal}',
                            style: TextStyle(
                              fontSize: 11,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      for (final d in dg.keyDecisions.take(5))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(
                            '• $d',
                            style: TextStyle(
                              fontSize: 12,
                              color: MobileTheme.textSoft,
                              height: 1.4,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
        ],

        // 分页完整历史复盘日志
        Text(
          '🕒 完整历史复盘日志（共 $_reviewsTotal 条）',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        const SizedBox(height: 8),
        if (_loadingReviews && _reviews.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: CircularProgressIndicator(color: MobileTheme.accent),
            ),
          )
        else ...[
          for (final rev in _reviews)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: _CardBox(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: MobileTheme.accentBg,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            'v${rev.version} · ${rev.kind == 'rollup' ? '总复盘' : '增量'}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: MobileTheme.accent,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${rev.local} · 命中 ${rev.adoptionRate.toStringAsFixed(0)}%',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    if (rev.summary.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        rev.summary,
                        style: TextStyle(
                          fontSize: 13,
                          color: MobileTheme.text,
                          height: 1.45,
                        ),
                      ),
                    ],
                    if (rev.hitsAnalysis.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        '✓ 命中分析：${rev.hitsAnalysis}',
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.jade,
                          height: 1.4,
                        ),
                      ),
                    ],
                    if (rev.missesAnalysis.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '✗ 偏差复盘：${rev.missesAnalysis}',
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.amber,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          if (_reviews.length < _reviewsTotal)
            Center(
              child: OutlinedButton(
                onPressed: _loadingReviews
                    ? null
                    : () => _loadReviews(reset: false),
                child: Text(
                  _loadingReviews
                      ? '加载中…'
                      : '加载更多复盘（${_reviews.length}/$_reviewsTotal）',
                ),
              ),
            ),
        ],
      ],
      ),
    );
  }

  // ==================== TAB 2: 预测反馈记录 ====================

  Widget _buildFeedbackTab() {
    const outcomes = <(String, String)>[
      ('', '全部'),
      ('accepted_direct', '✓ 直接采纳'),
      ('accepted_edited', '✏️ 微调采纳'),
      ('ignored_overridden', '✗ 猜歪改写'),
      ('dismissed', '× 忽略'),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: TextField(
            controller: _fbSearchCtrl,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _loadFeedback(reset: true),
            style: TextStyle(fontSize: 13, color: MobileTheme.text),
            decoration: InputDecoration(
              hintText: '搜索会话名、项目或实际回复…',
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 18,
                color: MobileTheme.textMuted,
              ),
              suffixIcon: IconButton(
                icon: Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  color: MobileTheme.accent,
                ),
                onPressed: () => _loadFeedback(reset: true),
              ),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Row(
            children: [
              for (final (key, label) in outcomes)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _fbOutcome == key,
                    onSelected: (_) {
                      setState(() => _fbOutcome = key);
                      _loadFeedback(reset: true);
                    },
                    showCheckmark: false,
                    selectedColor: MobileTheme.accent,
                    backgroundColor: MobileTheme.bgCard,
                    side: BorderSide(
                      color: _fbOutcome == key
                          ? MobileTheme.accent
                          : MobileTheme.border,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight:
                          _fbOutcome == key ? FontWeight.w700 : FontWeight.w500,
                      color: _fbOutcome == key
                          ? MobileTheme.onAccent
                          : MobileTheme.textSoft,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: _loadingFeedback && _feedbacks.isEmpty
              ? Center(
                  child: CircularProgressIndicator(color: MobileTheme.accent),
                )
              : RefreshIndicator(
                  color: MobileTheme.accent,
                  onRefresh: () => _loadFeedback(reset: true),
                  child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 2, 14, 28),
                  itemCount: _feedbacks.length +
                      (_feedbacks.length < _feedbackTotal ? 1 : 0),
                  itemBuilder: (ctx, idx) {
                    if (idx >= _feedbacks.length) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: OutlinedButton(
                            onPressed: _loadingFeedback
                                ? null
                                : () => _loadFeedback(reset: false),
                            child: Text(
                              _loadingFeedback
                                  ? '加载中…'
                                  : '加载更多（${_feedbacks.length}/$_feedbackTotal）',
                            ),
                          ),
                        ),
                      );
                    }
                    final fb = _feedbacks[idx];
                    final (badgeTxt, badgeColor, badgeBg) = switch (fb.outcome) {
                      'accepted_direct' => (
                          '✓ 直接采纳',
                          MobileTheme.jade,
                          MobileTheme.jadeBg,
                        ),
                      'accepted_edited' => (
                          '✏️ 微调采纳',
                          MobileTheme.amber,
                          MobileTheme.amberBg,
                        ),
                      'ignored_overridden' => (
                          '✗ 猜歪改写',
                          MobileTheme.coral,
                          MobileTheme.coralBg,
                        ),
                      _ => (
                          '× 忽略',
                          MobileTheme.textMuted,
                          MobileTheme.bgSubtle,
                        ),
                    };

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: _CardBox(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: badgeBg,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    badgeTxt,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: badgeColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    fb.title.isNotEmpty ? fb.title : fb.project,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: MobileTheme.text,
                                    ),
                                  ),
                                ),
                                Text(
                                  fb.local,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                              ],
                            ),
                            if (fb.predictedOptions.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                '🔮 猜测：${fb.predictedOptions.first}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: MobileTheme.textSoft,
                                  height: 1.4,
                                ),
                              ),
                            ],
                            if (fb.actualUserText.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                '🗣️ 实际：${fb.actualUserText}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: MobileTheme.text,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
                ),
        ),
      ],
    );
  }

  // ==================== TAB 3: 长效设置 ====================

  Widget _buildConfigTab(StyleMirrorState st) {
    final seenIds = <String>{''};
    final modelOptions = <CatalogOption>[
      const CatalogOption(id: '', label: '默认（跟随工作台主模型）'),
      for (final m in widget.availableModels)
        if (seenIds.add(m.id)) m,
    ];
    final validModel = modelOptions.any((m) => m.id == _predictModel)
        ? _predictModel
        : '';

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
      children: [
        _CardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '自动猜想下一步回复',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '每当 Agent 完成一轮回复后，后台自动结合笔记与思维镜像预判下一步',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                value: _autoPredict,
                activeThumbColor: MobileTheme.onAccent,
                activeTrackColor: MobileTheme.accent,
                onChanged: (v) => setState(() => _autoPredict = v),
              ),
              Divider(height: 1, color: MobileTheme.border),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '后台定时自动增量学习',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '定期复盘新增对话与预测偏差，持续精炼决策规则',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                value: _autoLearn,
                activeThumbColor: MobileTheme.onAccent,
                activeTrackColor: MobileTheme.accent,
                onChanged: (v) => setState(() => _autoLearn = v),
              ),
              Divider(height: 12, color: MobileTheme.border),
              Text(
                '自动复盘间隔（小时）',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: MobileTheme.textSoft,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [2, 6, 12, 24].map((h) {
                  final sel = _intervalHours == h;
                  return ChoiceChip(
                    label: Text('$h 小时'),
                    selected: sel,
                    onSelected: (_) => setState(() => _intervalHours = h),
                    showCheckmark: false,
                    selectedColor: MobileTheme.accent,
                    backgroundColor: MobileTheme.bgSubtle,
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: sel ? MobileTheme.onAccent : MobileTheme.textSoft,
                      fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: validModel,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '预测与复盘专用模型',
                  isDense: true,
                ),
                items: modelOptions
                    .map(
                      (m) => DropdownMenuItem<String>(
                        value: m.id,
                        child: Text(
                          m.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _predictModel = v ?? ''),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _savingConfig ? null : _saveConfig,
                style: FilledButton.styleFrom(
                  backgroundColor: MobileTheme.accent,
                  foregroundColor: MobileTheme.onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: Text(_savingConfig ? '保存中…' : '保存长效设置'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _CardBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '深度维护操作',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '如需从零分批重扫所有历史会话重新提炼规则，可触发一次全量重学（耗时较长，后台静默运行）。',
                style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: st.learning
                    ? null
                    : () => _triggerLearn(forceFull: true),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 17),
                label: const Text('分批全量重学全部历史会话'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.value,
    required this.sub,
    this.highlight = false,
  });

  final String value;
  final String sub;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        decoration: BoxDecoration(
          color: highlight ? MobileTheme.accentBg : MobileTheme.bgSubtle,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: highlight ? MobileTheme.accentBorder : MobileTheme.border,
          ),
        ),
        child: Column(
          children: [
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: highlight ? MobileTheme.accent : MobileTheme.text,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10, color: MobileTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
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
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected ? MobileTheme.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(8.5),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: MobileTheme.shadowColor,
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? MobileTheme.text : MobileTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _CardBox extends StatelessWidget {
  const _CardBox({required this.child, this.borderColor});

  final Widget child;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: borderColor ??
              (MobileTheme.isDark
                  ? MobileTheme.border
                  : MobileTheme.border.withValues(alpha: 0.65)),
          width: 0.8,
        ),
      ),
      child: child,
    );
  }
}

class _CollapsibleSection extends StatelessWidget {
  const _CollapsibleSection({
    required this.title,
    required this.expanded,
    required this.onToggle,
    required this.children,
  });

  final String title;
  final bool expanded;
  final VoidCallback onToggle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: MobileTheme.bgSubtle,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: MobileTheme.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.textSoft,
                    ),
                  ),
                ),
                Icon(
                  expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: MobileTheme.textMuted,
                ),
              ],
            ),
          ),
        ),
        if (expanded) ...[
          const SizedBox(height: 8),
          ...children,
        ],
      ],
    );
  }
}

class _AddStyleRuleDialog extends StatefulWidget {
  const _AddStyleRuleDialog({
    required this.categories,
    required this.onSubmit,
    required this.onError,
  });

  final List<String> categories;
  final Future<StyleMirrorState?> Function({
    required String category,
    required String trigger,
    required String pattern,
  }) onSubmit;
  final void Function(Object error) onError;

  @override
  State<_AddStyleRuleDialog> createState() => _AddStyleRuleDialogState();
}

class _AddStyleRuleDialogState extends State<_AddStyleRuleDialog> {
  final TextEditingController _trigCtrl = TextEditingController();
  final TextEditingController _patCtrl = TextEditingController();
  String _cat = '个人偏好';
  bool _submitting = false;

  @override
  void dispose() {
    _trigCtrl.dispose();
    _patCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final trig = _trigCtrl.text.trim();
    final pat = _patCtrl.text.trim();
    if (trig.isEmpty || pat.isEmpty) return;

    setState(() => _submitting = true);
    try {
      final st = await widget.onSubmit(
        category: _cat,
        trigger: trig,
        pattern: pat,
      );
      if (mounted) {
        Navigator.of(context).pop(st);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
      }
      widget.onError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return AlertDialog(
      backgroundColor: MobileTheme.bgElev,
      title: const Text('新增决策铁律'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _cat,
              decoration: const InputDecoration(labelText: '规则分类'),
              items: widget.categories
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: _submitting
                  ? null
                  : (v) {
                      if (v != null) setState(() => _cat = v);
                    },
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _trigCtrl,
              enabled: !_submitting,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: '触发场景（当…）',
                hintText: '例如：重大代码修改方案未确认前',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _patCtrl,
              enabled: !_submitting,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: '决策习惯（→ …）',
                hintText: '例如：先做 5 点方案汇报，确认后再改代码',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: MobileTheme.accent,
            foregroundColor: MobileTheme.onAccent,
          ),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? '保存中…' : '保存并锁定'),
        ),
      ],
    );
  }
}
