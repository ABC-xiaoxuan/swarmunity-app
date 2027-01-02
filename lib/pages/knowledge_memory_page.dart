import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/v180_models.dart';
import '../widgets/top_toast.dart';

/// 原生「长期知识记忆库（Knowledge Memory）」管理页，对齐上游 `KnowledgeMemoryPanel.jsx`
/// （含 `stories.md` 核心页、归档搜索、手动触发整理、自动整理开关与快照回滚）。
class KnowledgeMemoryPage extends StatefulWidget {
  const KnowledgeMemoryPage({
    super.key,
    required this.api,
  });

  final SwarmApiClient api;

  @override
  State<KnowledgeMemoryPage> createState() => _KnowledgeMemoryPageState();
}

class _KnowledgeMemoryPageState extends State<KnowledgeMemoryPage> {
  KnowledgeMemoryOverview? _overview;
  bool _loading = true;
  bool _hydratingBusy = false;
  bool _togglingAuto = false;
  bool _searching = false;
  bool _includeArchive = false;
  String? _error;

  final TextEditingController _searchCtrl = TextEditingController();
  List<KnowledgeMemorySearchHit>? _searchHits;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final ov = await widget.api.fetchKnowledgeMemory();
      if (!mounted) return;
      setState(() {
        _overview = ov;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _runSearch() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty) {
      setState(() => _searchHits = null);
      return;
    }
    setState(() => _searching = true);
    try {
      final hits = await widget.api.searchKnowledgeMemory(
        q,
        includeArchive: _includeArchive,
        limit: 16,
      );
      if (!mounted) return;
      setState(() {
        _searchHits = hits;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _searching = false);
      TopToast.show(context, '搜索失败：$e', isError: true);
    }
  }

  Future<void> _toggleAutoHydrate(bool next) async {
    if (_togglingAuto) return;
    HapticFeedback.selectionClick();
    setState(() => _togglingAuto = true);
    try {
      await widget.api.patchKnowledgeMemoryConfig(autoHydrate: next);
      if (!mounted) return;
      TopToast.show(context, next ? '已开启后台定期整理记忆' : '已关闭后台自动整理');
      await _load();
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '保存失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _togglingAuto = false);
    }
  }

  Future<void> _triggerHydrate() async {
    if (_hydratingBusy) return;
    HapticFeedback.mediumImpact();
    setState(() => _hydratingBusy = true);
    try {
      await widget.api.triggerKnowledgeMemoryHydrate(force: true);
      if (!mounted) return;
      TopToast.show(context, '已触发后台知识记忆整理');
      await _load();
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '触发整理失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _hydratingBusy = false);
    }
  }

  Future<void> _openSnapshotsSheet() async {
    final snaps = _overview?.snapshots ?? const <KnowledgeMemorySnapshotEntry>[];
    if (snaps.isEmpty) {
      TopToast.show(context, '暂无历史快照可回滚');
      return;
    }
    final picked = await showModalBottomSheet<KnowledgeMemorySnapshotEntry>(
      context: context,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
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
                '记忆历史快照（${snaps.length}）',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: snaps.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: MobileTheme.border),
                  itemBuilder: (_, idx) {
                    final s = snaps[idx];
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        s.reason.isNotEmpty ? s.reason : s.id,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: MobileTheme.text,
                        ),
                      ),
                      subtitle: Text(
                        '${MobileTheme.formatRelativeTime(s.createdAt)}${s.pageCount > 0 ? ' · ${s.pageCount} 页' : ''}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                      trailing: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(s),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('恢复'),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('确认恢复历史快照？'),
        content: Text(
          '将把知识记忆库恢复到「${picked.reason.isNotEmpty ? picked.reason : picked.id}」的状态，当前内容会被服务端自动备份为新快照。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: MobileTheme.amber),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final restored =
          await widget.api.restoreKnowledgeMemorySnapshot(picked.id);
      if (!mounted) return;
      setState(() => _overview = restored);
      TopToast.show(context, '已恢复到选定历史快照');
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '恢复快照失败：$e', isError: true);
    }
  }

  Future<void> _openPageEditor(String path, {bool isNew = false}) async {
    final updated = await Navigator.of(context).push<KnowledgeMemoryOverview>(
      MaterialPageRoute<KnowledgeMemoryOverview>(
        builder: (_) => _MemoryPageEditorPage(
          api: widget.api,
          initialPath: path,
          isNew: isNew,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _overview = updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final ov = _overview;
    final pages = ov?.pages ?? const <KnowledgeMemoryPageMeta>[];

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          '长期知识记忆库',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        actions: [
          if ((ov?.snapshots.isNotEmpty ?? false))
            IconButton(
              tooltip: '历史快照回滚',
              onPressed: _openSnapshotsSheet,
              icon: Icon(Icons.history_rounded, color: MobileTheme.amber),
            ),
          IconButton(
            tooltip: '新建记忆页',
            onPressed: () => _openPageEditor('', isNew: true),
            icon: Icon(Icons.add_circle_rounded, color: MobileTheme.accent),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : _error != null && ov == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: MobileTheme.accent,
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 36),
                    children: [
                      _buildStatusCard(ov!),
                      const SizedBox(height: 12),
                      _buildSearchCard(),
                      const SizedBox(height: 14),
                      if (_searchHits != null)
                        _buildSearchResults(_searchHits!)
                      else ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '活跃记忆页面',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.textSoft,
                              ),
                            ),
                            Text(
                              '${pages.length} 页${ov.archivedCount > 0 ? ' · 已归档 ${ov.archivedCount}' : ''}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (final p in pages) ...[
                          _buildPageCard(p),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _buildStatusCard(KnowledgeMemoryOverview ov) {
    final lastStr = ov.lastHydratedAt.isNotEmpty
        ? '上次整理：${MobileTheme.formatRelativeTime(ov.lastHydratedAt)}'
        : '尚未自动整理过';
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: MobileTheme.border.withValues(alpha: 0.72),
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ov.hydrating ? '后台正在整理记忆…' : lastStr,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ov.hydrating
                            ? MobileTheme.accent
                            : MobileTheme.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '每 ${ov.hydrateIntervalHours} 小时自动增量整理（零改动不耗额度）',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: ov.autoHydrate,
                activeTrackColor: MobileTheme.accent,
                onChanged: _togglingAuto ? null : _toggleAutoHydrate,
              ),
            ],
          ),
          if (ov.lastRunSummary.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              ov.lastRunSummary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: MobileTheme.textSoft),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _hydratingBusy || ov.hydrating
                      ? null
                      : _triggerHydrate,
                  icon: _hydratingBusy
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: MobileTheme.accent,
                          ),
                        )
                      : const Icon(Icons.auto_fix_high_rounded, size: 15),
                  label: Text(_hydratingBusy ? '整理中…' : '立即整理记忆'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _openSnapshotsSheet,
                icon: const Icon(Icons.history_rounded, size: 15),
                label: Text('快照 (${ov.snapshots.length})'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSearchCard() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _runSearch(),
                onChanged: (v) {
                  if (v.trim().isEmpty && _searchHits != null) {
                    setState(() => _searchHits = null);
                  }
                },
                decoration: InputDecoration(
                  hintText: '秒搜人名、项目、承诺或故事关键词…',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 17),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _searchHits = null);
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: MobileTheme.bgCard,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: MobileTheme.border),
                  ),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _searching ? null : _runSearch,
              style: FilledButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              child: Text(_searching ? '…' : '搜索'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        FilterChip(
          label: const Text('同时搜索冷归档', style: TextStyle(fontSize: 11.5)),
          selected: _includeArchive,
          onSelected: (v) {
            setState(() => _includeArchive = v);
            if (_searchCtrl.text.trim().isNotEmpty) _runSearch();
          },
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Widget _buildSearchResults(List<KnowledgeMemorySearchHit> hits) {
    if (hits.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        alignment: Alignment.center,
        child: Text(
          '未搜到匹配的记忆页面',
          style: TextStyle(fontSize: 13, color: MobileTheme.textMuted),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '搜索结果（${hits.length}）',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: MobileTheme.textSoft,
          ),
        ),
        const SizedBox(height: 8),
        for (final h in hits) ...[
          Material(
            color: MobileTheme.bgCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: MobileTheme.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: h.archived ? null : () => _openPageEditor(h.path),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          h.title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.text,
                          ),
                        ),
                        if (h.archived)
                          _tag('冷归档', MobileTheme.amber, MobileTheme.amberBg),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      h.path,
                      style: TextStyle(
                        fontSize: 11,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                    if (h.snippet.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        h.snippet,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: MobileTheme.textSoft,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildPageCard(KnowledgeMemoryPageMeta p) {
    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: p.isCorePage
              ? MobileTheme.accentBorder
              : MobileTheme.border.withValues(alpha: 0.72),
          width: p.isCorePage ? 1.0 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openPageEditor(p.path),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 11, 11, 11),
          child: Row(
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
                          p.displayTitle,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: p.enabled
                                ? MobileTheme.text
                                : MobileTheme.textMuted,
                          ),
                        ),
                        if (p.isCorePage)
                          _tag('核心', MobileTheme.accent, MobileTheme.accentBg),
                        if (p.locked)
                          _tag('已锁', MobileTheme.amber, MobileTheme.amberBg),
                        if (!p.enabled)
                          _tag('未注入', MobileTheme.textMuted,
                              MobileTheme.bgSubtle),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      p.path,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                    if (p.summary.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        p.summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: MobileTheme.textSoft,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: MobileTheme.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tag(String label, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _MemoryPageEditorPage extends StatefulWidget {
  const _MemoryPageEditorPage({
    required this.api,
    required this.initialPath,
    required this.isNew,
  });

  final SwarmApiClient api;
  final String initialPath;
  final bool isNew;

  @override
  State<_MemoryPageEditorPage> createState() => _MemoryPageEditorPageState();
}

class _MemoryPageEditorPageState extends State<_MemoryPageEditorPage> {
  final TextEditingController _pathCtrl = TextEditingController();
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _summaryCtrl = TextEditingController();
  final TextEditingController _tagsCtrl = TextEditingController();
  final TextEditingController _bodyCtrl = TextEditingController();

  bool _enabled = true;
  bool _locked = false;
  bool _loading = false;
  bool _saving = false;
  bool _previewMode = false;
  bool _isCore = false;

  @override
  void initState() {
    super.initState();
    _pathCtrl.text = widget.initialPath;
    _isCore = KnowledgeMemoryPageMeta.corePagePaths.contains(widget.initialPath);
    if (!widget.isNew && widget.initialPath.isNotEmpty) {
      _loadDetail();
    }
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    _titleCtrl.dispose();
    _summaryCtrl.dispose();
    _tagsCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDetail() async {
    setState(() => _loading = true);
    try {
      final page = await widget.api.fetchKnowledgeMemoryPage(widget.initialPath);
      if (!mounted) return;
      _titleCtrl.text = page.title;
      _summaryCtrl.text = page.summary;
      _tagsCtrl.text = page.tags.join(', ');
      _bodyCtrl.text = page.body;
      setState(() {
        _enabled = page.enabled;
        _locked = page.locked;
        _isCore = page.isCorePage;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      TopToast.show(context, '加载记忆页失败：$e', isError: true);
    }
  }

  Future<void> _save() async {
    final path = _pathCtrl.text.trim();
    if (path.isEmpty) {
      TopToast.show(context, '请填写记忆路径（如 notes/foo.md）', isError: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final tags = _tagsCtrl.text
          .split(RegExp(r'[,，]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final (_, overview) = await widget.api.upsertKnowledgeMemoryPage(
        path: path,
        title: _titleCtrl.text.trim(),
        summary: _summaryCtrl.text.trim(),
        body: _bodyCtrl.text,
        enabled: _enabled,
        locked: _locked,
        tags: tags,
      );
      if (!mounted) return;
      TopToast.show(context, '已保存并同步记忆索引');
      Navigator.of(context).pop(overview);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      TopToast.show(context, '保存失败：$e', isError: true);
    }
  }

  Future<void> _archivePage() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('移入冷归档？'),
        content: const Text('移入冷归档后不再占用日常记忆注意力，但仍可在搜索时勾选归档查到。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('移入归档'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _saving = true);
    try {
      final ov = await widget.api.archiveKnowledgeMemoryPage(widget.initialPath);
      if (!mounted) return;
      TopToast.show(context, '已移入冷归档');
      Navigator.of(context).pop(ov);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      TopToast.show(context, '归档失败：$e', isError: true);
    }
  }

  Future<void> _deletePage() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('永久删除此记忆页？'),
        content: Text('确定删除「${widget.initialPath}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: MobileTheme.coral),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _saving = true);
    try {
      final ov = await widget.api.deleteKnowledgeMemoryPage(widget.initialPath);
      if (!mounted) return;
      TopToast.show(context, '已删除记忆页');
      Navigator.of(context).pop(ov);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      TopToast.show(context, '删除失败：$e', isError: true);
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
          widget.isNew ? '新建记忆页' : widget.initialPath,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        actions: [
          IconButton(
            tooltip: _previewMode ? '切回编辑' : '预览排版',
            onPressed: () => setState(() => _previewMode = !_previewMode),
            icon: Icon(
              _previewMode ? Icons.edit_rounded : Icons.visibility_rounded,
              color: MobileTheme.accent,
            ),
          ),
          TextButton(
            onPressed: _saving ? null : _save,
            child: Text(
              _saving ? '保存中…' : '保存',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                if (widget.isNew) ...[
                  TextField(
                    controller: _pathCtrl,
                    decoration: const InputDecoration(
                      labelText: '路径（如 people/alice.md 或 notes/plan.md）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(
                    labelText: '标题',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _summaryCtrl,
                  decoration: const InputDecoration(
                    labelText: '一句话摘要',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tagsCtrl,
                  decoration: const InputDecoration(
                    labelText: '标签（逗号分隔，如 project, rule）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Material(
                  color: MobileTheme.bgCard,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: MobileTheme.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      SwitchListTile.adaptive(
                        dense: true,
                        title: const Text('允许注入助理记忆索引',
                            style: TextStyle(fontSize: 13)),
                        value: _enabled,
                        onChanged: (v) => setState(() => _enabled = v),
                      ),
                      Divider(height: 0.6, color: MobileTheme.border),
                      SwitchListTile.adaptive(
                        dense: true,
                        title: const Text('锁定页面（禁止后台自动改写）',
                            style: TextStyle(fontSize: 13)),
                        value: _locked,
                        onChanged: (v) => setState(() => _locked = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (_previewMode)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: MobileTheme.border),
                    ),
                    child: MarkdownBody(
                      data: _bodyCtrl.text.isEmpty ? '*暂无内容*' : _bodyCtrl.text,
                      selectable: true,
                      contextMenuBuilder: (context, editableTextState) =>
                          AdaptiveTextSelectionToolbar.editableText(
                        editableTextState: editableTextState,
                      ),
                    ),
                  )
                else
                  TextField(
                    controller: _bodyCtrl,
                    maxLines: 16,
                    minLines: 10,
                    style: const TextStyle(fontSize: 13.5, height: 1.5),
                    decoration: const InputDecoration(
                      labelText: '记忆正文（Markdown）',
                      alignLabelWithHint: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                if (!widget.isNew && !_isCore) ...[
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _saving ? null : _archivePage,
                          icon: const Icon(Icons.archive_outlined, size: 16),
                          label: const Text('移入冷归档'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: MobileTheme.coral,
                          ),
                          onPressed: _saving ? null : _deletePage,
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 16),
                          label: const Text('删除页面'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }
}
