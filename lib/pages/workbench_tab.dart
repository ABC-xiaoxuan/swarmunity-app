import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/sse_client.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../widgets/brand_avatar.dart';

enum _InboxFilter { attention, active, running, ideas, hibernated }

/// 1:1 复刻 `MobileApp.jsx` 的「💬 会话」主列表页（顶部品牌/站内信/额度胶囊 + 单行筛选 + 搜索 + 紧凑行）。
class WorkbenchTab extends StatefulWidget {
  const WorkbenchTab({
    super.key,
    required this.nodeName,
    required this.brand,
    required this.api,
    required this.snapshot,
    required this.sseState,
    required this.usage,
    required this.a2aUnreadCount,
    this.predictions = const <String, SessionPrediction>{},
    required this.onRefresh,
    required this.onOpenSession,
    required this.onOpenA2A,
    required this.onOpenUsage,
    this.onOpenStyleMirror,
    required this.onOpenWebFallback,
    required this.onOpenNewModal,
  });

  final String nodeName;
  final BrandInfo brand;
  final SwarmApiClient api;
  final DashboardSnapshot? snapshot;
  final SseConnectionState sseState;
  final UsageOverview? usage;
  final int a2aUnreadCount;
  final Map<String, SessionPrediction> predictions;
  final Future<void> Function() onRefresh;
  final void Function(ManagedWorkItem item) onOpenSession;
  final VoidCallback onOpenA2A;
  final VoidCallback onOpenUsage;
  final VoidCallback? onOpenStyleMirror;
  final VoidCallback onOpenWebFallback;
  final VoidCallback onOpenNewModal;

  @override
  State<WorkbenchTab> createState() => _WorkbenchTabState();
}

class _WorkbenchTabState extends State<WorkbenchTab> {
  // 1:1 对齐 MobileApp.jsx：默认选中「活跃」（隐藏休眠项，画面极度清爽）
  _InboxFilter _filter = _InboxFilter.active;
  bool _showManual = false;
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  final Set<String> _busyIds = <String>{};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<ManagedWorkItem> _visiblePool() {
    final all = widget.snapshot?.items ?? const <ManagedWorkItem>[];
    return _showManual ? all : all.where((i) => !i.isManual).toList();
  }

  List<ManagedWorkItem> _filteredItems(List<ManagedWorkItem> pool) {
    final q = _query.trim().toLowerCase();
    final list = pool.where((item) {
      if (_filter == _InboxFilter.attention && !item.isAttentionRequired) {
        return false;
      }
      if (_filter == _InboxFilter.active && item.isHibernated) {
        return false;
      }
      if (_filter == _InboxFilter.running && !item.isRunning) {
        return false;
      }
      if (_filter == _InboxFilter.ideas && !item.hasPendingIdeas) {
        return false;
      }
      if (_filter == _InboxFilter.hibernated && !item.isHibernated) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          item.title,
          item.project,
          item.cwd,
          item.recapOneLine,
          item.lastAgentPreview,
          item.engineLabel,
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    int rank(ManagedWorkItem it) {
      if (it.isWaitingApproval) return 0;
      if (it.isError) return 1;
      if (it.isRunning) return 2;
      if (it.state == 'waiting_input') return 3;
      if (!it.isHibernated) return 4;
      return 5;
    }

    list.sort((a, b) {
      final ra = rank(a);
      final rb = rank(b);
      if (ra != rb) return ra.compareTo(rb);
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  Future<void> _wakeItem(ManagedWorkItem item) async {
    if (_busyIds.contains(item.workId)) return;
    setState(() => _busyIds.add(item.workId));
    try {
      await widget.api.wakeSession(item.workId);
      await widget.onRefresh();
      _showSnack('已唤醒「${item.title}」');
    } catch (e) {
      _showSnack('唤醒失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(item.workId));
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError ? MobileTheme.coral : null,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final all = widget.snapshot?.items ?? const <ManagedWorkItem>[];
    final pool = _visiblePool();
    final activeCount = pool.where((i) => !i.isHibernated).length;
    final attnCount = pool.where((i) => i.isAttentionRequired).length;
    final runningCount = pool.where((i) => i.isRunning).length;
    final hibernatedCount = pool.where((i) => i.isHibernated).length;
    final manualCount = all.where((i) => i.isManual && !i.isHibernated).length;

    final filtered = _filteredItems(pool);
    final isOnline = widget.sseState == SseConnectionState.connected;

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // 1:1 复刻 MobileApp.jsx 的 m-topbar
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: MobileTheme.bgElev,
                border: Border(bottom: BorderSide(color: MobileTheme.border)),
              ),
              child: Row(
                children: [
                  BrandAvatar(brand: widget.brand, api: widget.api, size: 32),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.brand.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: MobileTheme.text,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: isOnline
                                    ? MobileTheme.jade
                                    : MobileTheme.amber,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          isOnline ? widget.nodeName : '连接中…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onOpenStyleMirror != null) ...[
                    _TopIconBtn(
                      icon: Icons.psychology_alt_outlined,
                      tooltip: '思维镜像',
                      onTap: widget.onOpenStyleMirror!,
                    ),
                    const SizedBox(width: 6),
                  ],
                  // ✉️ 站内信按钮（带红点）
                  _TopIconBtn(
                    icon: Icons.mail_outline_rounded,
                    badge: widget.a2aUnreadCount > 0
                        ? (widget.a2aUnreadCount > 99
                            ? '99+'
                            : '${widget.a2aUnreadCount}')
                        : null,
                    onTap: widget.onOpenA2A,
                  ),
                  const SizedBox(width: 6),
                  // 1:1 复刻 usage-pill-btn compact
                  InkWell(
                    onTap: widget.onOpenUsage,
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: widget.usage?.lowAlert == true
                            ? MobileTheme.coralBg
                            : MobileTheme.bgCard,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: widget.usage?.lowAlert == true
                              ? MobileTheme.coralBorder
                              : MobileTheme.border,
                        ),
                      ),
                      child: Text(
                        MobileTheme.formatUsagePill(widget.usage),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: widget.usage?.lowAlert == true
                              ? MobileTheme.coral
                              : MobileTheme.textSoft,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _TopIconBtn(
                    icon: Icons.public_rounded,
                    tooltip: '完整网页版',
                    onTap: widget.onOpenWebFallback,
                  ),
                ],
              ),
            ),

            // 1:1 复刻 m-filter-bar
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                children: [
                  _FilterChip(
                    label:
                        '🔔 待处理${attnCount > 0 ? ' ($attnCount)' : ''}',
                    selected: _filter == _InboxFilter.attention,
                    warn: attnCount > 0,
                    onTap: () =>
                        setState(() => _filter = _InboxFilter.attention),
                  ),
                  _FilterChip(
                    label: '活跃 ($activeCount)',
                    selected: _filter == _InboxFilter.active,
                    onTap: () => setState(() => _filter = _InboxFilter.active),
                  ),
                  _FilterChip(
                    label:
                        '⚡ 运行中${runningCount > 0 ? ' ($runningCount)' : ''}',
                    selected: _filter == _InboxFilter.running,
                    onTap: () => setState(() => _filter = _InboxFilter.running),
                  ),
                  _FilterChip(
                    label: '💡 有草稿',
                    selected: _filter == _InboxFilter.ideas,
                    onTap: () => setState(() => _filter = _InboxFilter.ideas),
                  ),
                  _FilterChip(
                    label:
                        '💤 已休眠${hibernatedCount > 0 ? ' ($hibernatedCount)' : ''}',
                    selected: _filter == _InboxFilter.hibernated,
                    onTap: () =>
                        setState(() => _filter = _InboxFilter.hibernated),
                  ),
                  _FilterChip(
                    label:
                        '${_showManual ? '✓ ' : ''}📝 显示手动${manualCount > 0 ? ' ($manualCount)' : ''}',
                    selected: _showManual,
                    onTap: () => setState(() => _showManual = !_showManual),
                  ),
                ],
              ),
            ),

            // 1:1 复刻 m-search-bar
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
              child: SizedBox(
                height: 38,
                child: TextField(
                  controller: _searchCtrl,
                  style: TextStyle(fontSize: 13.5, color: MobileTheme.text),
                  decoration: InputDecoration(
                    hintText: '搜索会话、项目或内容…',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: MobileTheme.textMuted,
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: MobileTheme.textMuted,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: MobileTheme.bgSubtle,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: MobileTheme.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: MobileTheme.border),
                    ),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
            ),

            // 1:1 复刻 m-inbox-list
            Expanded(
              child: RefreshIndicator(
                color: MobileTheme.amber,
                backgroundColor: MobileTheme.bgCard,
                onRefresh: widget.onRefresh,
                child: widget.snapshot == null
                    ? ListView(
                        children: [
                          SizedBox(height: 140),
                          Center(
                            child: CircularProgressIndicator(
                              color: MobileTheme.amber,
                            ),
                          ),
                          SizedBox(height: 12),
                          Center(
                            child: Text(
                              '正在同步节点会话…',
                              style: TextStyle(color: MobileTheme.textMuted),
                            ),
                          ),
                        ],
                      )
                    : all.isEmpty
                        ? ListView(
                            children: [
                              const SizedBox(height: 100),
                              Center(
                                child: BrandAvatar(
                                  brand: widget.brand,
                                  api: widget.api,
                                  size: 56,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Center(
                                child: Text(
                                  '${widget.brand.name}已就位',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: MobileTheme.text,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Center(
                                child: Text(
                                  '还没有进行中的对话，点下方「新建」开始吧。',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Center(
                                child: FilledButton(
                                  onPressed: widget.onOpenNewModal,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: MobileTheme.amber,
                                    foregroundColor: MobileTheme.onAccent,
                                  ),
                                  child: const Text('✨ 新建对话'),
                                ),
                              ),
                            ],
                          )
                        : filtered.isEmpty
                            ? ListView(
                                children: [
                                  const SizedBox(height: 110),
                                  Center(
                                    child: Text(
                                      _filter == _InboxFilter.attention
                                          ? '✨ 当前没有等待你输入的会话'
                                          : '当前筛选下没有会话',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: MobileTheme.textMuted,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : ListView.builder(
                                padding:
                                    const EdgeInsets.fromLTRB(10, 2, 10, 18),
                                itemCount: filtered.length,
                                itemBuilder: (_, idx) {
                                  final it = filtered[idx];
                                  return _InboxRow(
                                    item: it,
                                    prediction: widget.predictions[it.workId],
                                    busy: _busyIds.contains(it.workId),
                                    onTap: () => widget.onOpenSession(it),
                                    onWake: () => _wakeItem(it),
                                  );
                                },
                              ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopIconBtn extends StatelessWidget {
  const _TopIconBtn({
    required this.icon,
    this.badge,
    this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String? badge;
  final String? tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: MobileTheme.bgCard,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: MobileTheme.border),
        ),
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            Icon(icon, size: 18, color: MobileTheme.textSoft),
            if (badge != null)
              Positioned(
                right: -4,
                top: -4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 0.5,
                  ),
                  decoration: BoxDecoration(
                    color: MobileTheme.coral,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    badge!,
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip!, child: btn) : btn;
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.warn = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? MobileTheme.amberBg
                : warn
                    ? MobileTheme.coralBg
                    : MobileTheme.bgCard,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? MobileTheme.amber
                  : warn
                      ? MobileTheme.coralBorder
                      : MobileTheme.border,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? MobileTheme.amber
                  : warn
                      ? MobileTheme.coral
                      : MobileTheme.textSoft,
            ),
          ),
        ),
      ),
    );
  }
}

/// 1:1 复刻 Web `m-inbox-row` 紧凑行结构。
class _InboxRow extends StatelessWidget {
  const _InboxRow({
    required this.item,
    this.prediction,
    required this.busy,
    required this.onTap,
    required this.onWake,
  });

  final ManagedWorkItem item;
  final SessionPrediction? prediction;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onWake;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final dState = item.displayState;
    final dotColor = MobileTheme.stateDotColor(dState);
    final engColor = MobileTheme.engineTagColor(item.sourceType);
    final engBg = MobileTheme.engineTagBg(item.sourceType);
    final snippet = item.recapOneLine.isNotEmpty
        ? item.recapOneLine
        : item.lastAgentPreview.isNotEmpty
            ? item.lastAgentPreview
            : item.lastUserPreview.isNotEmpty
                ? item.lastUserPreview
                : '空白会话，点开直接聊';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: item.isAttentionRequired
              ? MobileTheme.amberBorder
              : item.isRunning
                  ? MobileTheme.indigoBorder
                  : MobileTheme.border,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(11, 10, 10, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 9),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: MobileTheme.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          MobileTheme.formatRelativeTime(item.updatedAt),
                          style: TextStyle(
                            fontSize: 11,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: engBg,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            item.engineLabel,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: engColor,
                            ),
                          ),
                        ),
                        if (item.project.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              item.project,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ),
                        ],
                        Text(
                          ' · ${item.stateLabel}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: item.isRunning
                                ? MobileTheme.indigo
                                : item.isError
                                    ? MobileTheme.coral
                                    : MobileTheme.textMuted,
                          ),
                        ),
                        if (!item.isHibernated &&
                            prediction?.isReplyReady == true) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: MobileTheme.indigoBg,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '🔮 猜',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.indigo,
                              ),
                            ),
                          ),
                        ] else if (!item.isHibernated &&
                            prediction?.isParkReady == true) ...[
                          const SizedBox(width: 5),
                          Text(
                            '💤',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      snippet,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: MobileTheme.textSoft,
                        height: 1.38,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (item.isHibernated)
                InkWell(
                  onTap: busy ? null : onWake,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: MobileTheme.amber,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: busy
                        ? SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: MobileTheme.onAccent,
                            ),
                          )
                        : const Text(
                            '⚡',
                            style: TextStyle(fontSize: 12),
                          ),
                  ),
                )
              else
                Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: MobileTheme.textMuted,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 供底部 5 栏 Dock「➕ 新建」调用的独立双栏弹窗（新建会话 / 扫描接管电脑已有会话）。
Future<String?> showNewOrAdoptSessionSheet({
  required BuildContext context,
  required SwarmApiClient api,
  required DashboardSnapshot? snapshot,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: MobileTheme.bgElev,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _NewOrAdoptSheet(api: api, snapshot: snapshot),
  );
}

class _NewOrAdoptSheet extends StatefulWidget {
  const _NewOrAdoptSheet({
    required this.api,
    required this.snapshot,
  });

  final SwarmApiClient api;
  final DashboardSnapshot? snapshot;

  @override
  State<_NewOrAdoptSheet> createState() => _NewOrAdoptSheetState();
}

class _NewOrAdoptSheetState extends State<_NewOrAdoptSheet> {
  int _modeTab = 0; // 0 = 新建, 1 = 接管
  String _engine = 'agy';
  final _titleCtrl = TextEditingController();
  final _cwdCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();
  bool _autoApprove = true;
  bool _submitting = false;
  List<String> _suggestedDirs = <String>[];

  bool _loadingDiscover = false;
  String? _discoverError;
  List<DiscoveredSessionItem> _discovered = <DiscoveredSessionItem>[];

  @override
  void initState() {
    super.initState();
    _loadDirSuggestions();
  }

  Future<void> _loadDirSuggestions() async {
    final dirs = <String>{};
    for (final it in widget.snapshot?.items ?? const <ManagedWorkItem>[]) {
      if (it.cwd.isNotEmpty) dirs.add(it.cwd);
    }
    final remote = await widget.api.listRecentDirs();
    dirs.addAll(remote);
    if (!mounted) return;
    setState(() {
      _suggestedDirs = dirs.take(8).toList();
      if (_cwdCtrl.text.isEmpty && _suggestedDirs.isNotEmpty) {
        _cwdCtrl.text = _suggestedDirs.first;
      }
    });
  }

  Future<void> _loadDiscovered() async {
    setState(() {
      _loadingDiscover = true;
      _discoverError = null;
    });
    try {
      final list = await widget.api.discoverSessions();
      if (!mounted) return;
      setState(() {
        _discovered = list.where((s) => !s.alreadyManaged).toList();
        _loadingDiscover = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDiscover = false;
        _discoverError = '$e';
      });
    }
  }

  Future<void> _create() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final workId = await widget.api.createManagedSession(
        engine: _engine,
        cwd: _cwdCtrl.text.trim(),
        title: _titleCtrl.text.trim(),
        prompt: _promptCtrl.text.trim(),
        autoApprove: _autoApprove,
      );
      if (mounted) Navigator.of(context).pop(workId);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('新建失败：$e'),
            backgroundColor: MobileTheme.coral,
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Future<void> _adopt(DiscoveredSessionItem s) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final workId = await widget.api.adoptSession(s);
      if (mounted) Navigator.of(context).pop(workId);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('接管失败：$e'),
            backgroundColor: MobileTheme.coral,
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _cwdCtrl.dispose();
    _promptCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final engines = <String>['agy', 'codex', 'opencode'];
    if (widget.snapshot?.kiroAvailable == true ||
        widget.snapshot?.kiroAlive == true) {
      engines.add('kiro');
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 16, 18, bottomInset + 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    _modeTab == 0 ? '新建对话' : '接管电脑已有会话',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment<int>(
                    value: 0,
                    label: Text('新建对话'),
                    icon: Icon(Icons.add_circle_outline, size: 17),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    label: Text('接管已有会话'),
                    icon: Icon(Icons.radar_rounded, size: 17),
                  ),
                ],
                selected: <int>{_modeTab},
                onSelectionChanged: (sel) {
                  final next = sel.first;
                  setState(() => _modeTab = next);
                  if (next == 1 && _discovered.isEmpty && !_loadingDiscover) {
                    _loadDiscovered();
                  }
                },
              ),
              const SizedBox(height: 12),
              if (_modeTab == 0) ...[
                Wrap(
                  spacing: 8,
                  children: engines.map((eng) {
                    return ChoiceChip(
                      label: Text(eng == 'agy'
                          ? 'agy'
                          : eng == 'codex'
                              ? 'Codex'
                              : eng == 'opencode'
                                  ? 'OpenCode'
                                  : 'Kiro'),
                      selected: _engine == eng,
                      onSelected: (_) => setState(() => _engine = eng),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _cwdCtrl,
                  decoration: const InputDecoration(
                    labelText: '工作目录（办公机路径）',
                    hintText: '留空使用默认目录',
                  ),
                ),
                if (_suggestedDirs.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _suggestedDirs.map((d) {
                      final short =
                          d.split('/').where((s) => s.isNotEmpty).lastOrNull ??
                              d;
                      return ActionChip(
                        label: Text(short, style: const TextStyle(fontSize: 11.5)),
                        onPressed: () => setState(() => _cwdCtrl.text = d),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(
                    labelText: '标题（可选）',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _promptCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '首条指令（可选）',
                    hintText: '交代要让 Agent 开始做什么…',
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自动放行工具权限', style: TextStyle(fontSize: 13.5)),
                  value: _autoApprove,
                  activeThumbColor: MobileTheme.onAccent,
                  activeTrackColor: MobileTheme.amber,
                  onChanged: (v) => setState(() => _autoApprove = v),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: _submitting ? null : _create,
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileTheme.amber,
                    foregroundColor: MobileTheme.onAccent,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  child: Text(
                    _submitting ? '创建中…' : '创建并进入会话',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ] else if (_loadingDiscover)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(
                    child: CircularProgressIndicator(color: MobileTheme.amber),
                  ),
                )
              else if (_discoverError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      Text(
                        _discoverError!,
                        style: TextStyle(color: MobileTheme.coral),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton(
                        onPressed: _loadDiscovered,
                        child: const Text('重试扫描'),
                      ),
                    ],
                  ),
                )
              else if (_discovered.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      '未发现可接管的未托管会话',
                      style: TextStyle(color: MobileTheme.textMuted),
                    ),
                  ),
                )
              else
                ..._discovered.take(25).map((s) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgCard,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: MobileTheme.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${s.engineLabel} · ${s.project}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: MobileTheme.amber,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: MobileTheme.text,
                                ),
                              ),
                              if (s.preview.isNotEmpty)
                                Text(
                                  s.preview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _submitting ? null : () => _adopt(s),
                          style: FilledButton.styleFrom(
                            backgroundColor: MobileTheme.amber,
                            foregroundColor: MobileTheme.onAccent,
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('接管'),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }
}
