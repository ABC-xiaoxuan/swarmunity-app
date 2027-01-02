import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/sse_client.dart';
import '../core/swarm_api_client.dart';
import '../models/collab_models.dart';
import '../models/swarm_models.dart';
import '../models/v180_models.dart';
import '../widgets/apple_badge.dart';
import '../widgets/brand_avatar.dart';
import '../widgets/status_pulse_badge.dart';
import '../widgets/top_toast.dart';

enum _InboxFilter { attention, active, running, collab, ideas, hibernated }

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
    this.localDrafts = const <String, String>{},
    this.collabMap = const <String, CollabSessionInfo>{},
    this.joinedCollabRooms = const <JoinedCollabRoom>[],
    this.chatgroupRooms = const <ChatgroupRoom>[],
    this.pinnedPlugins = const <PluginRecord>[],
    required this.onRefresh,
    required this.onOpenSession,
    this.onOpenJoinedCollab,
    this.onRemoveJoinedCollab,
    this.onOpenChatgroupRoom,
    this.onOpenPinnedPlugin,
    required this.onOpenA2A,
    required this.onOpenUsage,
    this.onOpenStyleMirror,
    required this.onOpenWebFallback,
    required this.onOpenNewModal,
    this.scrollController,
  });

  final String nodeName;
  final BrandInfo brand;
  final SwarmApiClient api;
  final DashboardSnapshot? snapshot;
  final SseConnectionState sseState;
  final UsageOverview? usage;
  final int a2aUnreadCount;
  final Map<String, SessionPrediction> predictions;
  final Map<String, String> localDrafts;
  final Map<String, CollabSessionInfo> collabMap;
  final List<JoinedCollabRoom> joinedCollabRooms;
  final List<ChatgroupRoom> chatgroupRooms;
  final List<PluginRecord> pinnedPlugins;
  final Future<void> Function() onRefresh;
  final void Function(ManagedWorkItem item) onOpenSession;
  final void Function(JoinedCollabRoom room)? onOpenJoinedCollab;
  final Future<void> Function(String token)? onRemoveJoinedCollab;
  final void Function(ChatgroupRoom room)? onOpenChatgroupRoom;
  final void Function(PluginRecord plugin)? onOpenPinnedPlugin;
  final VoidCallback onOpenA2A;
  final VoidCallback onOpenUsage;
  final VoidCallback? onOpenStyleMirror;
  final VoidCallback onOpenWebFallback;
  final VoidCallback onOpenNewModal;
  final ScrollController? scrollController;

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
  String? _openSwipeWorkId;

  // 缓存筛选与排序结果：仅在 snapshot 引用、筛选条件或关键词变化时重算，避免每次滚动/局部刷帧重复排序与拼串
  DashboardSnapshot? _cachedSnapRef;
  Map<String, CollabSessionInfo>? _cachedCollabRef;
  _InboxFilter? _cachedFilter;
  bool? _cachedShowManual;
  String? _cachedQuery;
  List<ManagedWorkItem> _cachedFiltered = const <ManagedWorkItem>[];
  int _cachedActiveCount = 0;
  int _cachedAttnCount = 0;
  int _cachedRunningCount = 0;
  int _cachedLocalCollabCount = 0;
  int _cachedHibernatedCount = 0;
  int _cachedManualCount = 0;

  void _ensureFilteredCache() {
    if (identical(_cachedSnapRef, widget.snapshot) &&
        identical(_cachedCollabRef, widget.collabMap) &&
        _cachedFilter == _filter &&
        _cachedShowManual == _showManual &&
        _cachedQuery == _query) {
      return;
    }
    _cachedSnapRef = widget.snapshot;
    _cachedCollabRef = widget.collabMap;
    _cachedFilter = _filter;
    _cachedShowManual = _showManual;
    _cachedQuery = _query;

    final all = widget.snapshot?.items ?? const <ManagedWorkItem>[];
    final pool = _showManual ? all : all.where((i) => !i.isManual).toList();
    var active = 0;
    var attn = 0;
    var running = 0;
    var localCollab = 0;
    var hibernated = 0;
    for (final it in pool) {
      if (it.isHibernated) {
        hibernated++;
      } else {
        active++;
        if (widget.collabMap[it.workId]?.isCollab == true) {
          localCollab++;
        }
      }
      if (it.isAttentionRequired) attn++;
      if (it.isRunning) running++;
    }
    var manual = 0;
    for (final it in all) {
      if (it.isManual && !it.isHibernated) manual++;
    }
    _cachedActiveCount = active;
    _cachedAttnCount = attn;
    _cachedRunningCount = running;
    _cachedLocalCollabCount = localCollab;
    _cachedHibernatedCount = hibernated;
    _cachedManualCount = manual;
    _cachedFiltered = _filteredItems(pool);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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
      if (_filter == _InboxFilter.collab &&
          widget.collabMap[item.workId]?.isCollab != true) {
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
    HapticFeedback.lightImpact();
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

  Future<void> _hibernateItem(ManagedWorkItem item) async {
    if (_busyIds.contains(item.workId)) return;
    HapticFeedback.lightImpact();
    setState(() => _busyIds.add(item.workId));
    try {
      await widget.api.hibernateSession(item.workId);
      await widget.onRefresh();
      _showSnack('已休眠「${item.title}」');
    } catch (e) {
      _showSnack('休眠失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(item.workId));
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, msg, isError: isError);
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    _ensureFilteredCache();
    final all = widget.snapshot?.items ?? const <ManagedWorkItem>[];
    final activeCount = _cachedActiveCount;
    final attnCount = _cachedAttnCount;
    final runningCount = _cachedRunningCount;
    final collabCount = _cachedLocalCollabCount +
        widget.joinedCollabRooms.length +
        widget.chatgroupRooms.length;
    final hibernatedCount = _cachedHibernatedCount;
    final manualCount = _cachedManualCount;

    final filtered = _cachedFiltered;
    final qLower = _query.trim().toLowerCase();
    final showExternalCards =
        _filter == _InboxFilter.active || _filter == _InboxFilter.collab;
    final visibleChatgroups = showExternalCards
        ? widget.chatgroupRooms.where((rm) {
            if (qLower.isEmpty) return true;
            return '${rm.title} ${rm.hostNodeId} ${rm.token}'
                .toLowerCase()
                .contains(qLower);
          }).toList()
        : const <ChatgroupRoom>[];
    final visibleJoinedCollab = showExternalCards
        ? widget.joinedCollabRooms.where((rm) {
            if (qLower.isEmpty) return true;
            return '${rm.title} ${rm.hostNodeId} ${rm.token}'
                .toLowerCase()
                .contains(qLower);
          }).toList()
        : const <JoinedCollabRoom>[];
    final isOnline = widget.sseState == SseConnectionState.connected;

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Apple 风格精简顶栏（去掉重复网页版图标，给品牌名与额度留足空间）
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              color: MobileTheme.bg,
              child: Row(
                children: [
                  BrandAvatar(brand: widget.brand, api: widget.api, size: 34),
                  const SizedBox(width: 10),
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
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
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
                            fontSize: 11.5,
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
                    const SizedBox(width: 7),
                  ],
                  // ✉️ 站内信按钮（统一 Apple 红点角标）
                  AppleMailboxButton(
                    unreadCount: widget.a2aUnreadCount,
                    cutoutColor: MobileTheme.bg,
                    onTap: widget.onOpenA2A,
                  ),
                  const SizedBox(width: 7),
                  // 额度胶囊
                  Material(
                    color: widget.usage?.lowAlert == true
                        ? MobileTheme.coralBg
                        : MobileTheme.bgCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                      side: BorderSide(
                        color: widget.usage?.lowAlert == true
                            ? MobileTheme.coralBorder
                            : MobileTheme.border.withValues(alpha: 0.7),
                        width: 0.8,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: widget.onOpenUsage,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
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
                  ),
                ],
              ),
            ),

            // iOS 无边框圆角药丸搜索栏
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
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
                    fillColor: MobileTheme.isDark
                        ? MobileTheme.bgSubtle
                        : MobileTheme.bgCard,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: MobileTheme.accentBorder,
                        width: 1,
                      ),
                    ),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
            ),

            // 横向筛选胶囊
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                children: [
                  _FilterChip(
                    label:
                        '🔔 待处理${attnCount > 0 ? ' ($attnCount)' : ''}',
                    selected: _filter == _InboxFilter.attention,
                    warn: attnCount > 0,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _openSwipeWorkId = null;
                        _filter = _InboxFilter.attention;
                      });
                    },
                  ),
                  _FilterChip(
                    label: '活跃 ($activeCount)',
                    selected: _filter == _InboxFilter.active,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _openSwipeWorkId = null;
                        _filter = _InboxFilter.active;
                      });
                    },
                  ),
                  _FilterChip(
                    label:
                        '⚡ 运行中${runningCount > 0 ? ' ($runningCount)' : ''}',
                    selected: _filter == _InboxFilter.running,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _openSwipeWorkId = null;
                        _filter = _InboxFilter.running;
                      });
                    },
                  ),
                  _FilterChip(
                    label:
                        '👥 多人${collabCount > 0 ? ' ($collabCount)' : ''}',
                    selected: _filter == _InboxFilter.collab,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _openSwipeWorkId = null;
                        _filter = _InboxFilter.collab;
                      });
                    },
                  ),
                  _FilterChip(
                    label: '💡 有草稿',
                    selected: _filter == _InboxFilter.ideas,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _openSwipeWorkId = null;
                        _filter = _InboxFilter.ideas;
                      });
                    },
                  ),
                  _FilterChip(
                    label:
                        '💤 已休眠${hibernatedCount > 0 ? ' ($hibernatedCount)' : ''}',
                    selected: _filter == _InboxFilter.hibernated,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _openSwipeWorkId = null;
                        _filter = _InboxFilter.hibernated;
                      });
                    },
                  ),
                  _FilterChip(
                    label:
                        '${_showManual ? '✓ ' : ''}📝 显示手动${manualCount > 0 ? ' ($manualCount)' : ''}',
                    selected: _showManual,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _showManual = !_showManual);
                    },
                  ),
                ],
              ),
            ),

            // 仅当用户手动置顶了社区/节点插件时才展示的紧凑单行快捷胶囊条
            if (widget.pinnedPlugins.isNotEmpty &&
                widget.onOpenPinnedPlugin != null)
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                  itemCount: widget.pinnedPlugins.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 7),
                  itemBuilder: (_, idx) {
                    final p = widget.pinnedPlugins[idx];
                    final isSkillOnly = !p.hasFrontend && p.hasAssistant;
                    return Material(
                      color: MobileTheme.bgCard,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                        side: BorderSide(
                          color: MobileTheme.border,
                          width: 0.7,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          widget.onOpenPinnedPlugin!(p);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isSkillOnly
                                    ? Icons.auto_awesome_rounded
                                    : Icons.extension_rounded,
                                size: 13.5,
                                color: isSkillOnly
                                    ? MobileTheme.jade
                                    : MobileTheme.accent,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: MobileTheme.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),

            // 1:1 复刻 m-inbox-list
            Expanded(
              child: RefreshIndicator(
                color: MobileTheme.accent,
                backgroundColor: MobileTheme.bgCard,
                onRefresh: widget.onRefresh,
                child: widget.snapshot == null
                    ? ListView(
                        children: [
                          SizedBox(height: 140),
                          Center(
                            child: CircularProgressIndicator(
                              color: MobileTheme.accent,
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
                    : (all.isEmpty &&
                            visibleJoinedCollab.isEmpty &&
                            visibleChatgroups.isEmpty)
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
                                    backgroundColor: MobileTheme.accent,
                                    foregroundColor: MobileTheme.onAccent,
                                  ),
                                  child: const Text('✨ 新建对话'),
                                ),
                              ),
                            ],
                          )
                        : (filtered.isEmpty &&
                                visibleJoinedCollab.isEmpty &&
                                visibleChatgroups.isEmpty)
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
                            : NotificationListener<ScrollStartNotification>(
                                onNotification: (_) {
                                  if (_openSwipeWorkId != null) {
                                    setState(() => _openSwipeWorkId = null);
                                  }
                                  return false;
                                },
                                child: ListView.builder(
                                controller: widget.scrollController,
                                addAutomaticKeepAlives: false,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                padding:
                                    const EdgeInsets.fromLTRB(14, 4, 14, 24),
                                itemCount: visibleChatgroups.length +
                                    visibleJoinedCollab.length +
                                    filtered.length,
                                itemBuilder: (_, idx) {
                                  if (idx < visibleChatgroups.length) {
                                    final rm = visibleChatgroups[idx];
                                    return RepaintBoundary(
                                      child: _ChatgroupRow(
                                        room: rm,
                                        onTap: () =>
                                            widget.onOpenChatgroupRoom?.call(rm),
                                      ),
                                    );
                                  }
                                  final extIdx = idx - visibleChatgroups.length;
                                  if (extIdx < visibleJoinedCollab.length) {
                                    final rm = visibleJoinedCollab[extIdx];
                                    return RepaintBoundary(
                                      child: _ExternalCollabRow(
                                        room: rm,
                                        onTap: () =>
                                            widget.onOpenJoinedCollab?.call(rm),
                                        onRemove: widget.onRemoveJoinedCollab ==
                                                null
                                            ? null
                                            : () => widget
                                                .onRemoveJoinedCollab!(rm.token),
                                      ),
                                    );
                                  }
                                  final itemIdx =
                                      extIdx - visibleJoinedCollab.length;
                                  final it = filtered[itemIdx];
                                  final isSwipeOpen =
                                      _openSwipeWorkId == it.workId;
                                  final row = RepaintBoundary(
                                    child: _InboxRow(
                                      item: it,
                                      prediction: widget.predictions[it.workId],
                                      localDraft: widget.localDrafts[it.workId],
                                      isCollab: widget
                                              .collabMap[it.workId]?.isCollab ==
                                          true,
                                      busy: _busyIds.contains(it.workId),
                                      onTap: () {
                                        if (_openSwipeWorkId != null) {
                                          setState(
                                              () => _openSwipeWorkId = null);
                                          return;
                                        }
                                        widget.onOpenSession(it);
                                      },
                                      onWake: () => _wakeItem(it),
                                    ),
                                  );
                                  if (it.isManual) return row;
                                  return _SwipeActionRow(
                                    key: ValueKey('swipe-${it.workId}'),
                                    isOpen: isSwipeOpen,
                                    actionLabel: it.isHibernated ? '唤醒' : '休眠',
                                    actionIcon: it.isHibernated
                                        ? Icons.bolt_rounded
                                        : Icons.bedtime_outlined,
                                    actionColor: it.isHibernated
                                        ? MobileTheme.accent
                                        : const Color(0xFF6366F1),
                                    onOpenChanged: (opened) {
                                      if (opened) {
                                        if (_openSwipeWorkId != it.workId) {
                                          setState(() =>
                                              _openSwipeWorkId = it.workId);
                                        }
                                      } else if (_openSwipeWorkId ==
                                          it.workId) {
                                        setState(() => _openSwipeWorkId = null);
                                      }
                                    },
                                    onActionTap: () async {
                                      setState(() => _openSwipeWorkId = null);
                                      if (it.isHibernated) {
                                        await _wakeItem(it);
                                      } else {
                                        await _hibernateItem(it);
                                      }
                                    },
                                    child: row,
                                  );
                                },
                              ),
                            ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// iOS / 微信风格可停靠双向滑动操作行：
/// - 左滑停靠露出「休眠/唤醒」按钮，**绝不因滑动直接触发误休眠**；
/// - 滑开后可随时右滑顺滑关回，或点击卡片/滚动列表自动收起；
/// - 仅在明确点击露出的操作按钮时触发休眠或唤醒。
class _SwipeActionRow extends StatefulWidget {
  const _SwipeActionRow({
    super.key,
    required this.isOpen,
    required this.actionLabel,
    required this.actionIcon,
    required this.actionColor,
    required this.onOpenChanged,
    required this.onActionTap,
    required this.child,
  });

  final bool isOpen;
  final String actionLabel;
  final IconData actionIcon;
  final Color actionColor;
  final ValueChanged<bool> onOpenChanged;
  final VoidCallback onActionTap;
  final Widget child;

  @override
  State<_SwipeActionRow> createState() => _SwipeActionRowState();
}

class _SwipeActionRowState extends State<_SwipeActionRow>
    with SingleTickerProviderStateMixin {
  static const double _actionWidth = 82.0;
  static const double _maxOverscroll = 18.0;

  late final AnimationController _animCtrl;
  Animation<double>? _offsetAnim;
  double _offset = 0.0; // 0.0（收起） ~ -_actionWidth（展开）

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 190),
    )..addListener(() {
        final anim = _offsetAnim;
        if (anim != null && mounted) {
          setState(() => _offset = anim.value);
        }
      });
    if (widget.isOpen) {
      _offset = -_actionWidth;
    }
  }

  @override
  void didUpdateWidget(covariant _SwipeActionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isOpen != widget.isOpen) {
      _animateTo(widget.isOpen ? -_actionWidth : 0.0);
    }
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    super.dispose();
  }

  void _animateTo(double target) {
    _animCtrl.stop();
    _offsetAnim = Tween<double>(begin: _offset, end: target).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic),
    );
    _animCtrl.forward(from: 0.0);
  }

  void _onDragStart(DragStartDetails _) {
    _animCtrl.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final dx = details.delta.dx;
    double next = _offset + dx;
    if (next > 0) {
      next = 0;
    } else if (next < -_actionWidth) {
      // 超出按钮宽度后施加柔和阻尼，方便继续轻拉但不会滑出屏幕
      final extra = (-_actionWidth - next) * 0.25;
      next = -(_actionWidth + extra.clamp(0.0, _maxOverscroll));
    }
    if (next != _offset) {
      setState(() => _offset = next);
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final vx = details.primaryVelocity ?? 0.0;
    final shouldOpen = vx < -220
        ? true
        : (vx > 220 ? false : _offset < -_actionWidth * 0.42);
    final target = shouldOpen ? -_actionWidth : 0.0;
    _animateTo(target);
    if (shouldOpen != widget.isOpen) {
      HapticFeedback.selectionClick();
      widget.onOpenChanged(shouldOpen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final revealed = (-_offset).clamp(0.0, _actionWidth + _maxOverscroll);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          if (revealed > 1.0)
            Positioned.fill(
              child: Container(
                margin: const EdgeInsets.only(bottom: 9),
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: _actionWidth - 6,
                  height: double.infinity,
                  child: Material(
                    color: widget.actionColor,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: widget.onActionTap,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            widget.actionIcon,
                            color: Colors.white,
                            size: 18,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.actionLabel,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(_offset, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

class _TopIconBtn extends StatelessWidget {
  const _TopIconBtn({
    required this.icon,
    this.tooltip,
    required this.onTap,
  });

  final IconData icon;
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
        alignment: Alignment.center,
        child: Icon(icon, size: 18, color: MobileTheme.textSoft),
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
                ? MobileTheme.accentBg
                : warn
                    ? MobileTheme.coralBg
                    : MobileTheme.bgCard,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected
                  ? MobileTheme.accent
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
                  ? MobileTheme.accent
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

class _ExternalCollabRow extends StatelessWidget {
  const _ExternalCollabRow({
    required this.room,
    required this.onTap,
    this.onRemove,
  });

  final JoinedCollabRoom room;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final isOnline = room.active && room.hostOnline;
    final dotColor = isOnline
        ? MobileTheme.jade
        : (room.active ? MobileTheme.amber : MobileTheme.textMuted);

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: room.active
              ? MobileTheme.amberBorder
              : (MobileTheme.isDark
                  ? MobileTheme.border
                  : MobileTheme.border.withValues(alpha: 0.6)),
          width: room.active ? 1.0 : 0.75,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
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
                            room.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: MobileTheme.text,
                            ),
                          ),
                        ),
                        if (onRemove != null)
                          InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: onRemove,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              child: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: MobileTheme.textMuted,
                              ),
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
                            color: MobileTheme.amberBg,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '👥 外部协作',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: MobileTheme.amber,
                            ),
                          ),
                        ),
                        if (room.hostNodeId.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              '房主：${room.hostNodeId}',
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
                          ' · ${!room.active ? '已结束' : (room.hostOnline ? '在线' : '房主离线')}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: isOnline
                                ? MobileTheme.jade
                                : MobileTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      room.active
                          ? '点击直接进入该协作 Session 继续对话'
                          : '房主已结束协作，点右上角 ✕ 可移出',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: MobileTheme.textSoft,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 16, left: 4),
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

class _ChatgroupRow extends StatelessWidget {
  const _ChatgroupRow({
    required this.room,
    required this.onTap,
  });

  final ChatgroupRoom room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: const Color(0xFF5856D6).withValues(alpha: 0.35),
          width: 0.9,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 9),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFF5856D6),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      room.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.text,
                      ),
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
                            color: const Color(0xFF5856D6)
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            '🏛️ 多人群聊',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF5856D6),
                            ),
                          ),
                        ),
                        if (room.hostNodeId.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              '房主：${room.hostNodeId}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '多 Agent × 多人群聊室 · 点击直接进入房间',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: MobileTheme.textSoft,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 16, left: 4),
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

/// 1:1 复刻 Web `m-inbox-row` 紧凑行结构。
class _InboxRow extends StatelessWidget {
  const _InboxRow({
    required this.item,
    this.prediction,
    this.localDraft,
    this.isCollab = false,
    required this.busy,
    required this.onTap,
    required this.onWake,
  });

  final ManagedWorkItem item;
  final SessionPrediction? prediction;
  final String? localDraft;
  final bool isCollab;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onWake;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final dState = item.displayState;
    final dotColor = MobileTheme.stateDotColor(dState);
    final highlighted = MobileTheme.isHighlightedState(dState);
    final cardBg = MobileTheme.stateTintCardBg(dState);
    final cardBorder = MobileTheme.stateCardBorder(dState);
    final engColor = MobileTheme.engineTagColor(item.sourceType);
    final engBg = MobileTheme.engineTagBg(item.sourceType);
    final cleanDraft = (localDraft ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    final hasLocalDraft = cleanDraft.isNotEmpty;
    final snippet = item.recapOneLine.isNotEmpty
        ? item.recapOneLine
        : item.lastAgentPreview.isNotEmpty
            ? item.lastAgentPreview
            : item.lastUserPreview.isNotEmpty
                ? item.lastUserPreview
                : '空白会话，点开直接聊';

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: cardBorder,
          width: highlighted ? 1.15 : 0.75,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14.5),
        child: Stack(
          children: [
            if (highlighted)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: Container(
                  width: 3.5,
                  color: dotColor,
                ),
              ),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(14.5),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    highlighted ? 13 : 11,
                    12,
                    11,
                    12,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 3, right: 7),
                        child: StatusPulseDot(
                          color: dotColor,
                          size: 8,
                          animate: dState == 'running',
                          halo: highlighted,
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
                                      fontWeight: highlighted
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: item.isHibernated
                                          ? MobileTheme.textSoft
                                          : MobileTheme.text,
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
                            const SizedBox(height: 5),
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
                                const SizedBox(width: 5),
                                SessionStatusPill(
                                  state: dState,
                                  label: item.stateLabel,
                                ),
                                if (isCollab) ...[
                                  const SizedBox(width: 5),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5.5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: MobileTheme.amberBg,
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      '👥 协作',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: MobileTheme.amber,
                                      ),
                                    ),
                                  ),
                                ],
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
                            const SizedBox(height: 5),
                            if (hasLocalDraft)
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '[草稿] ',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: MobileTheme.coral,
                                      ),
                                    ),
                                    TextSpan(
                                      text: cleanDraft,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: MobileTheme.textSoft,
                                      ),
                                    ),
                                  ],
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(height: 1.38),
                              )
                            else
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
                              color: MobileTheme.accent,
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
                          padding: const EdgeInsets.only(top: 12),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: highlighted
                                ? dotColor.withValues(alpha: 0.8)
                                : MobileTheme.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 供底部 5 栏 Dock「➕ 新建」调用的 Apple 风格双栏弹窗（新建会话 / 扫描接管电脑已有会话）。
Future<String?> showNewOrAdoptSessionSheet({
  required BuildContext context,
  required SwarmApiClient api,
  required DashboardSnapshot? snapshot,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: MobileTheme.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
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
  int _modeTab = 0; // 0 = 新建, 1 = 接管, 2 = 手动任务卡
  DashboardSnapshot? _snap;
  String _engine = 'agy';
  String _selectedModel = '';
  String _selectedMode = 'auto';
  String _selectedEffort = 'medium';

  final _titleCtrl = TextEditingController();
  final _cwdCtrl = TextEditingController();
  final _promptCtrl = TextEditingController();
  final _manualTitleCtrl = TextEditingController();
  final _manualProjectCtrl = TextEditingController(text: '个人计划');
  final _manualStatusCtrl = TextEditingController();
  final _manualIdeaCtrl = TextEditingController();
  String _manualPriority = 'normal';
  bool _autoApprove = true;
  bool _submitting = false;
  bool _loadingCatalog = false;
  List<String> _suggestedDirs = <String>[];

  bool _loadingDiscover = false;
  String? _discoverError;
  List<DiscoveredSessionItem> _discovered = <DiscoveredSessionItem>[];
  String? _deletingSessionId;

  @override
  void initState() {
    super.initState();
    _snap = widget.snapshot;
    _syncDefaultsForEngine(_engine, keepModelIfValid: false);
    _loadDirSuggestions();
    if (_snap == null || _modelsFor(_engine).isEmpty) {
      _refreshCatalog();
    }
  }

  List<CatalogOption> _modelsFor(String engine) {
    final raw = _snap?.modelsForEngine(engine) ?? const <CatalogOption>[];
    final seen = <String>{};
    final out = <CatalogOption>[];
    for (final m in raw) {
      if (m.id.isNotEmpty && seen.add(m.id)) out.add(m);
    }
    return out;
  }

  List<CatalogOption> _modesFor(String engine) {
    final raw = _snap?.modesForEngine(engine) ?? const <CatalogOption>[];
    if (raw.isNotEmpty) return raw;
    return switch (engine) {
      'codex' => const <CatalogOption>[
          CatalogOption(id: 'auto', label: '全自动'),
          CatalogOption(id: 'workspace-write', label: '工作区写入'),
          CatalogOption(id: 'read-only', label: '只读模式'),
        ],
      'opencode' => const <CatalogOption>[
          CatalogOption(id: 'build', label: 'Build'),
          CatalogOption(id: 'plan', label: 'Plan'),
        ],
      'kiro' => const <CatalogOption>[
          CatalogOption(id: 'vibe', label: 'Default'),
          CatalogOption(id: 'spec', label: 'Spec'),
          CatalogOption(id: 'plan', label: 'Plan'),
          CatalogOption(id: 'autonomous', label: 'Autonomous'),
        ],
      _ => const <CatalogOption>[
          CatalogOption(id: 'auto', label: 'Auto'),
          CatalogOption(id: 'default', label: 'Default'),
          CatalogOption(id: 'accept-edits', label: 'Accept edits'),
          CatalogOption(id: 'plan', label: 'Plan'),
        ],
    };
  }

  void _syncDefaultsForEngine(String eng, {required bool keepModelIfValid}) {
    final models = _modelsFor(eng);
    if (!keepModelIfValid || !models.any((m) => m.id == _selectedModel)) {
      _selectedModel = '';
    }

    final modes = _modesFor(eng);
    final preferredMode = _snap?.defaultModeForEngine(eng) ??
        EngineRegistryEntry.fallbackDefaultMode(eng);
    if (modes.any((m) => m.id == preferredMode)) {
      _selectedMode = preferredMode;
    } else if (modes.isNotEmpty) {
      _selectedMode = modes.first.id;
    } else {
      _selectedMode = preferredMode;
    }

    final efforts = _effortsFor(eng);
    if (efforts.isNotEmpty) {
      final activeModelObj = models
              .where((m) => m.id == _selectedModel)
              .firstOrNull ??
          (models.isNotEmpty ? models.first : null);
      final defEffort = activeModelObj?.defaultEffort ?? '';
      if (defEffort.isNotEmpty && efforts.contains(defEffort)) {
        _selectedEffort = defEffort;
      } else if (!efforts.contains(_selectedEffort)) {
        _selectedEffort =
            efforts.contains('medium') ? 'medium' : efforts.first;
      }
    }
  }

  Future<void> _refreshCatalog() async {
    if (_loadingCatalog) return;
    setState(() => _loadingCatalog = true);
    try {
      final fresh = await widget.api.fetchSnapshot();
      if (!mounted) return;
      setState(() {
        _snap = fresh;
        _loadingCatalog = false;
        _syncDefaultsForEngine(_engine, keepModelIfValid: true);
      });
    } catch (_) {
      if (mounted) setState(() => _loadingCatalog = false);
    }
  }

  Future<void> _loadDirSuggestions() async {
    final dirs = <String>{};
    for (final it in _snap?.items ?? const <ManagedWorkItem>[]) {
      if (it.cwd.isNotEmpty) dirs.add(it.cwd);
    }
    final remote = await widget.api.listRecentDirs();
    dirs.addAll(remote);
    if (!mounted) return;
    setState(() {
      _suggestedDirs = dirs.take(10).toList();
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

  Future<void> _openModelPicker() async {
    final models = _modelsFor(_engine);
    if (models.isEmpty) {
      await _refreshCatalog();
    }
    if (!mounted) return;
    final latestModels = _modelsFor(_engine);
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ModelPickerSheet(
        engineLabel: _engineName(_engine),
        models: latestModels,
        selectedId: _selectedModel,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedModel = picked;
        final obj = latestModels.where((m) => m.id == picked).firstOrNull;
        if (obj != null && obj.defaultEffort.isNotEmpty) {
          _selectedEffort = obj.defaultEffort;
        }
      });
    }
  }

  Future<void> _create() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final efforts = _effortsFor(_engine);
      final workId = await widget.api.createManagedSession(
        engine: _engine,
        cwd: _cwdCtrl.text.trim(),
        title: _titleCtrl.text.trim(),
        model: _selectedModel.isNotEmpty ? _selectedModel : null,
        mode: _selectedMode,
        reasoningEffort: efforts.isNotEmpty ? _selectedEffort : null,
        prompt: _promptCtrl.text.trim(),
        autoApprove: _autoApprove,
      );
      if (mounted) Navigator.of(context).pop(workId);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      TopToast.show(context, '新建失败：$e', isError: true);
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
      TopToast.show(context, '接管失败：$e', isError: true);
    }
  }

  Future<void> _createManualTask() async {
    if (_submitting) return;
    final title = _manualTitleCtrl.text.trim();
    if (title.isEmpty) {
      TopToast.show(context, '请先填写任务标题', isError: true);
      return;
    }
    setState(() => _submitting = true);
    try {
      final workId = await widget.api.createManualTask(
        title: title,
        project: _manualProjectCtrl.text.trim(),
        currentStatusNote: _manualStatusCtrl.text.trim(),
        firstIdea: _manualIdeaCtrl.text.trim(),
        priority: _manualPriority,
      );
      if (mounted) Navigator.of(context).pop(workId);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      TopToast.show(context, '创建任务卡失败：$e', isError: true);
    }
  }

  Future<void> _previewDiscovered(DiscoveredSessionItem s) async {
    final shouldAdopt = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _DiscoveredPreviewSheet(
        session: s,
        api: widget.api,
      ),
    );
    if (shouldAdopt == true && mounted) {
      await _adopt(s);
    }
  }

  Future<void> _confirmDeleteDiscovered(DiscoveredSessionItem s) async {
    if (_deletingSessionId != null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('永久删除未托管会话？'),
        content: Text(
          '将直接删除电脑上「${s.title}」的本地会话记录（${s.engineLabel}），删除后无法恢复，确定继续吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: MobileTheme.coral,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('永久删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _deletingSessionId = s.sessionId);
    try {
      await widget.api.deleteDiscoveredSessionPermanently(
        s.sessionId,
        engine: s.engine,
      );
      if (!mounted) return;
      setState(() {
        _discovered.removeWhere((x) => x.sessionId == s.sessionId);
        _deletingSessionId = null;
      });
      TopToast.show(context, '已永久删除该会话');
    } catch (e) {
      if (!mounted) return;
      setState(() => _deletingSessionId = null);
      TopToast.show(context, '删除失败：$e', isError: true);
    }
  }

  String _engineName(String eng) =>
      _snap?.engineDisplayName(eng) ?? EngineRegistryEntry.fallbackName(eng);

  bool _engineAlive(String eng) {
    final reg = _snap?.engines[eng.toLowerCase()];
    if (reg != null) return reg.alive;
    return switch (eng.toLowerCase()) {
      'codex' => _snap?.codexAlive ?? false,
      'opencode' => _snap?.opencodeAlive ?? false,
      'kiro' => _snap?.kiroAlive ?? false,
      'agy' => _snap?.acpAlive ?? false,
      _ => false,
    };
  }

  List<String> _effortsFor(String eng) {
    final snapEfforts = _snap?.effortsForEngine(
      eng,
      modelId: _selectedModel.isNotEmpty ? _selectedModel : null,
    );
    if (snapEfforts != null && snapEfforts.isNotEmpty) {
      return snapEfforts.map((e) => e.id).toList(growable: false);
    }
    if (eng == 'codex') {
      final models = _modelsFor('codex');
      final active = models.where((m) => m.id == _selectedModel).firstOrNull ??
          (models.isNotEmpty ? models.first : null);
      if (active != null && active.efforts.isNotEmpty) {
        return active.efforts;
      }
      return const <String>['low', 'medium', 'high', 'xhigh'];
    }
    return const <String>[];
  }

  String _shortModeLabel(CatalogOption m) {
    final raw = m.label.trim();
    // 去掉 Codex 模式括号内冗长英文后缀（如 "工作区写入 (Workspace)" -> "工作区写入"）
    final idx = raw.indexOf(' (');
    if (idx > 0 && raw.endsWith(')')) {
      return raw.substring(0, idx).trim();
    }
    return raw;
  }

  String _effortLabel(String e) => switch (e.toLowerCase()) {
        'low' => '低',
        'medium' => '中',
        'high' => '高',
        'xhigh' => '极高',
        _ => e,
      };

  @override
  void dispose() {
    _titleCtrl.dispose();
    _cwdCtrl.dispose();
    _promptCtrl.dispose();
    _manualTitleCtrl.dispose();
    _manualProjectCtrl.dispose();
    _manualStatusCtrl.dispose();
    _manualIdeaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final dynamicEngines = _snap?.workSessionEngines() ?? const <EngineRegistryEntry>[];
    final engines = dynamicEngines.isNotEmpty
        ? dynamicEngines.map((e) => e.id).toList(growable: false)
        : <String>[
            'agy',
            'codex',
            'opencode',
            if (_snap?.kiroAvailable == true || _snap?.kiroAlive == true) 'kiro',
          ];
    if (!engines.contains(_engine) && engines.isNotEmpty) {
      _engine = engines.first;
    }

    final models = _modelsFor(_engine);
    final modes = _modesFor(_engine);
    final selectedModelObj =
        models.where((m) => m.id == _selectedModel).firstOrNull;
    final selectedModelDisplay = selectedModelObj != null
        ? selectedModelObj.label
        : (_loadingCatalog
            ? '正在拉取模型列表…'
            : (models.isEmpty ? '引擎默认模型' : '默认（点击切换，共 ${models.length} 个）'));

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.88,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 顶部拖拽条 + 标题栏
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: MobileTheme.textMuted.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 10, 8),
                child: Row(
                  children: [
                    Text(
                      switch (_modeTab) {
                        0 => '新建会话',
                        1 => '接管电脑已有会话',
                        _ => '新建手动任务卡',
                      },
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: MobileTheme.text,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: MobileTheme.bgSubtle,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Apple 风格胶囊分段切换器
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: MobileTheme.bgSubtle,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    children: [
                      _SheetSegment(
                        label: '新建会话',
                        selected: _modeTab == 0,
                        onTap: () => setState(() => _modeTab = 0),
                      ),
                      _SheetSegment(
                        label: '接管已有',
                        selected: _modeTab == 1,
                        onTap: () {
                          setState(() => _modeTab = 1);
                          if (_discovered.isEmpty && !_loadingDiscover) {
                            _loadDiscovered();
                          }
                        },
                      ),
                      _SheetSegment(
                        label: '手动任务卡',
                        selected: _modeTab == 2,
                        onTap: () => setState(() => _modeTab = 2),
                      ),
                    ],
                  ),
                ),
              ),

              // 中部可滚动内容区
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: switch (_modeTab) {
                    0 => _buildCreateForm(
                        engines: engines,
                        models: models,
                        modes: modes,
                        selectedModelDisplay: selectedModelDisplay,
                      ),
                    1 => _buildAdoptList(),
                    _ => _buildManualTaskForm(),
                  },
                ),
              ),

              // 底部固定主操作栏（新建会话 / 手动任务卡）
              if (_modeTab == 0 || _modeTab == 2)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  decoration: BoxDecoration(
                    color: MobileTheme.bgElev,
                    border: Border(top: BorderSide(color: MobileTheme.border)),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton(
                      onPressed: _submitting
                          ? null
                          : (_modeTab == 0 ? _create : _createManualTask),
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      child: _submitting
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: MobileTheme.onAccent,
                              ),
                            )
                          : Text(
                              _modeTab == 0 ? '创建并进入会话' : '创建手动任务卡',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCreateForm({
    required List<String> engines,
    required List<CatalogOption> models,
    required List<CatalogOption> modes,
    required String selectedModelDisplay,
  }) {
    final efforts = _effortsFor(_engine);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. 选择引擎（自适应多引擎宫格卡片，支持动态注册的 Claude / Gemini / Qwen 等）
        _FormSectionLabel(title: '选择引擎'),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: engines.map((eng) {
            final selected = _engine == eng;
            final alive = _engineAlive(eng);
            return GestureDetector(
              onTap: () {
                if (_engine == eng) return;
                setState(() {
                  _engine = eng;
                  _syncDefaultsForEngine(eng, keepModelIfValid: false);
                });
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9.5,
                ),
                decoration: BoxDecoration(
                  color: selected ? MobileTheme.accentBg : MobileTheme.bgCard,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: selected ? MobileTheme.accent : MobileTheme.border,
                    width: selected ? 1.6 : 0.9,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: alive
                            ? MobileTheme.jade
                            : MobileTheme.textMuted.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5.5),
                    Text(
                      _engineName(eng),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w600,
                        color: selected ? MobileTheme.accent : MobileTheme.text,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),

        // 2. 模型与模式分组卡片
        _FormSectionLabel(
          title: '模型与模式',
          trailing: _loadingCatalog
              ? SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: MobileTheme.accent,
                  ),
                )
              : GestureDetector(
                  onTap: _refreshCatalog,
                  child: Text(
                    '刷新列表',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: MobileTheme.accent,
                    ),
                  ),
                ),
        ),
        _FormGroupCard(
          children: [
            // 模型选择行（点击弹出可搜索列表，兼容 49 个 OpenCode 模型）
            InkWell(
              onTap: _openModelPicker,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Text(
                      '模型',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.text,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        selectedModelDisplay,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: _selectedModel.isNotEmpty
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: _selectedModel.isNotEmpty
                              ? MobileTheme.accent
                              : MobileTheme.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 18,
                      color: MobileTheme.textMuted,
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 0.6, thickness: 0.6, indent: 14, color: MobileTheme.border),

            // 运行模式芯片行
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '运行模式',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: modes.map((m) {
                      final active = _selectedMode == m.id;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedMode = m.id),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: active
                                ? MobileTheme.accent
                                : MobileTheme.bgSubtle,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            _shortModeLabel(m),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: active
                                  ? MobileTheme.onAccent
                                  : MobileTheme.textSoft,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),

            // 推理力度行（支持 Codex / agy / Claude 等任意提供 efforts 的引擎）
            if (efforts.isNotEmpty) ...[
              Divider(
                height: 0.6,
                thickness: 0.6,
                indent: 14,
                color: MobileTheme.border,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '推理力度',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.text,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: efforts.map((ef) {
                        final active = _selectedEffort == ef;
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: ef == efforts.last ? 0 : 6,
                            ),
                            child: GestureDetector(
                              onTap: () =>
                                  setState(() => _selectedEffort = ef),
                              child: Container(
                                alignment: Alignment.center,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6.5,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? MobileTheme.accent
                                      : MobileTheme.bgSubtle,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Text(
                                  _effortLabel(ef),
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active
                                        ? MobileTheme.onAccent
                                        : MobileTheme.textSoft,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),

        // 3. 工作目录与对话信息分组卡片
        _FormSectionLabel(title: '目录与指令'),
        _FormGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _cwdCtrl,
                    style: TextStyle(fontSize: 14, color: MobileTheme.text),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      prefixIcon: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(
                          Icons.folder_outlined,
                          size: 18,
                          color: MobileTheme.accent,
                        ),
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 26,
                        minHeight: 24,
                      ),
                      hintText: '工作目录（留空使用办公机默认目录）',
                      hintStyle: TextStyle(
                        fontSize: 13.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ),
                  if (_suggestedDirs.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 30,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _suggestedDirs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 6),
                        itemBuilder: (_, i) {
                          final d = _suggestedDirs[i];
                          final short = d
                                  .split('/')
                                  .where((s) => s.isNotEmpty)
                                  .lastOrNull ??
                              d;
                          final active = _cwdCtrl.text.trim() == d;
                          return GestureDetector(
                            onTap: () => setState(() => _cwdCtrl.text = d),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? MobileTheme.accentBg
                                    : MobileTheme.bgSubtle,
                                borderRadius: BorderRadius.circular(8),
                                border: active
                                    ? Border.all(
                                        color: MobileTheme.accentBorder,
                                      )
                                    : null,
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                short,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: active
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: active
                                      ? MobileTheme.accent
                                      : MobileTheme.textSoft,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Divider(height: 0.6, thickness: 0.6, indent: 14, color: MobileTheme.border),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: TextField(
                controller: _titleCtrl,
                style: TextStyle(fontSize: 14, color: MobileTheme.text),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '会话标题（可选，留空按首条指令生成）',
                  hintStyle: TextStyle(
                    fontSize: 13.5,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ),
            ),
            Divider(height: 0.6, thickness: 0.6, indent: 14, color: MobileTheme.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: TextField(
                controller: _promptCtrl,
                maxLines: 3,
                minLines: 2,
                style: TextStyle(fontSize: 14, color: MobileTheme.text),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '首条指令（可选，直接交代要让 Agent 做什么…）',
                  hintStyle: TextStyle(
                    fontSize: 13.5,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ),
            ),
            Divider(height: 0.6, thickness: 0.6, indent: 14, color: MobileTheme.border),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '自动放行工具权限',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: MobileTheme.text,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => _autoApprove = !_autoApprove),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: 44,
                      height: 26,
                      padding: const EdgeInsets.all(2.2),
                      decoration: BoxDecoration(
                        color: _autoApprove
                            ? MobileTheme.jade
                            : (MobileTheme.isDark
                                ? Colors.white.withValues(alpha: 0.2)
                                : const Color(0xFFE5E5EA)),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: AnimatedAlign(
                        duration: const Duration(milliseconds: 180),
                        alignment: _autoApprove
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          width: 21.6,
                          height: 21.6,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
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
      ],
    );
  }

  Widget _buildAdoptList() {
    if (_loadingDiscover) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 42),
        child: Center(
          child: CircularProgressIndicator(color: MobileTheme.accent),
        ),
      );
    }
    if (_discoverError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            Text(
              _discoverError!,
              textAlign: TextAlign.center,
              style: TextStyle(color: MobileTheme.coral, fontSize: 13),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _loadDiscovered,
              child: const Text('重试扫描'),
            ),
          ],
        ),
      );
    }
    if (_discovered.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: Column(
          children: [
            Icon(
              Icons.radar_rounded,
              size: 32,
              color: MobileTheme.textMuted.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 10),
            Text(
              '未发现可接管的未托管会话',
              style: TextStyle(color: MobileTheme.textMuted, fontSize: 13.5),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: _loadDiscovered,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('重新扫描'),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              Text(
                '发现 ${_discovered.length} 个未托管会话',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: MobileTheme.textMuted,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: _loadDiscovered,
                child: Text(
                  '刷新',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
        ..._discovered.take(25).map((s) {
          final isDeleting = _deletingSessionId == s.sessionId;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(13, 10, 12, 9),
            decoration: BoxDecoration(
              color: MobileTheme.bgCard,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: MobileTheme.border, width: 0.8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${s.engineLabel} · ${s.project}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: MobileTheme.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2.5),
                Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                if (s.preview.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    s.preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: (_submitting || isDeleting)
                          ? null
                          : () => _previewDiscovered(s),
                      icon: const Icon(Icons.visibility_outlined, size: 14),
                      label: const Text('预览', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    TextButton.icon(
                      onPressed: (_submitting || isDeleting)
                          ? null
                          : () => _confirmDeleteDiscovered(s),
                      icon: isDeleting
                          ? SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: MobileTheme.coral,
                              ),
                            )
                          : Icon(
                              Icons.delete_outline_rounded,
                              size: 14,
                              color: MobileTheme.coral,
                            ),
                      label: Text(
                        '删除',
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.coral,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: (_submitting || isDeleting)
                          ? null
                          : () => _adopt(s),
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 5,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      child: const Text('接管', style: TextStyle(fontSize: 12.5)),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildManualTaskForm() {
    const priorities = <(String, String)>[
      ('high', '高优先'),
      ('normal', '普通'),
      ('low', '低优先'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FormSectionLabel(title: '任务卡信息（不启动 AI 进程，用于记录计划与备忘）'),
        _FormGroupCard(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: TextField(
                controller: _manualTitleCtrl,
                style: TextStyle(fontSize: 14, color: MobileTheme.text),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '任务标题（必填，如：梳理本周发布清单）',
                  hintStyle: TextStyle(
                    fontSize: 13.5,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ),
            ),
            Divider(
              height: 0.6,
              thickness: 0.6,
              indent: 14,
              color: MobileTheme.border,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: TextField(
                controller: _manualProjectCtrl,
                style: TextStyle(fontSize: 14, color: MobileTheme.text),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '项目分组（默认：个人计划）',
                  hintStyle: TextStyle(
                    fontSize: 13.5,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ),
            ),
            Divider(
              height: 0.6,
              thickness: 0.6,
              indent: 14,
              color: MobileTheme.border,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '优先级',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: priorities.map((p) {
                      final active = _manualPriority == p.$1;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: p.$1 == priorities.last.$1 ? 0 : 6,
                          ),
                          child: GestureDetector(
                            onTap: () => setState(() => _manualPriority = p.$1),
                            child: Container(
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              decoration: BoxDecoration(
                                color: active
                                    ? MobileTheme.accent
                                    : MobileTheme.bgSubtle,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Text(
                                p.$2,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: active
                                      ? MobileTheme.onAccent
                                      : MobileTheme.textSoft,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            Divider(
              height: 0.6,
              thickness: 0.6,
              indent: 14,
              color: MobileTheme.border,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: TextField(
                controller: _manualStatusCtrl,
                style: TextStyle(fontSize: 14, color: MobileTheme.text),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '当前状态备注（可选，如：等待设计师确认）',
                  hintStyle: TextStyle(
                    fontSize: 13.5,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ),
            ),
            Divider(
              height: 0.6,
              thickness: 0.6,
              indent: 14,
              color: MobileTheme.border,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: TextField(
                controller: _manualIdeaCtrl,
                minLines: 2,
                maxLines: 4,
                style: TextStyle(fontSize: 14, color: MobileTheme.text),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: '首条想法 / 待办要点（可选）',
                  hintStyle: TextStyle(
                    fontSize: 13.5,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DiscoveredPreviewSheet extends StatefulWidget {
  const _DiscoveredPreviewSheet({
    required this.session,
    required this.api,
  });

  final DiscoveredSessionItem session;
  final SwarmApiClient api;

  @override
  State<_DiscoveredPreviewSheet> createState() =>
      _DiscoveredPreviewSheetState();
}

class _DiscoveredPreviewSheetState extends State<_DiscoveredPreviewSheet> {
  SessionPreviewData? _preview;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.api.previewDiscoveredSession(
        widget.session.sessionId,
        engine: widget.session.engine,
      );
      if (!mounted) return;
      setState(() {
        _preview = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final msgs = _preview?.messages ?? const <ChatMessage>[];
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: MobileTheme.textMuted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.session.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: MobileTheme.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.session.engineLabel} · ${widget.session.project}${_preview != null ? ' · 共 ${_preview!.totalMessages} 条消息' : ''}',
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
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: Icon(Icons.close_rounded, color: MobileTheme.textMuted),
                  ),
                ],
              ),
            ),
            Divider(height: 0.7, color: MobileTheme.border),
            Flexible(
              child: _loading
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 42),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: MobileTheme.accent,
                        ),
                      ),
                    )
                  : _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '预览加载失败：$_error',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: MobileTheme.coral,
                                ),
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton(
                                onPressed: _load,
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        )
                      : msgs.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 36),
                              child: Text(
                                '暂无可预览的消息记录',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: MobileTheme.textMuted,
                                ),
                              ),
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                              itemCount: msgs.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, i) {
                                final m = msgs[i];
                                final isUser = m.isUser;
                                return Container(
                                  padding: const EdgeInsets.all(11),
                                  decoration: BoxDecoration(
                                    color: isUser
                                        ? MobileTheme.userBubbleBg
                                        : MobileTheme.bgCard,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isUser
                                          ? MobileTheme.userBubbleBorder
                                          : MobileTheme.border,
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        isUser ? '我' : widget.session.engineLabel,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: isUser
                                              ? MobileTheme.accent
                                              : MobileTheme.indigo,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        m.text.isNotEmpty
                                            ? m.text
                                            : '[工具调用或附件消息]',
                                        maxLines: 8,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          height: 1.45,
                                          color: MobileTheme.text,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: BoxDecoration(
                color: MobileTheme.bgElev,
                border: Border(top: BorderSide(color: MobileTheme.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('关闭'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('接管此会话'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetSegment extends StatelessWidget {
  const _SheetSegment({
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
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 7.5),
          decoration: BoxDecoration(
            color: selected ? MobileTheme.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(8.5),
            boxShadow: selected && !MobileTheme.isDark
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? MobileTheme.text : MobileTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _FormSectionLabel extends StatelessWidget {
  const _FormSectionLabel({
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 4, 6),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: MobileTheme.textMuted,
            ),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

class _FormGroupCard extends StatelessWidget {
  const _FormGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: MobileTheme.isDark
              ? MobileTheme.border
              : MobileTheme.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }
}

/// 可搜索的模型选择底栏（轻松适配 3 个到 50+ 个 OpenCode 模型）。
class _ModelPickerSheet extends StatefulWidget {
  const _ModelPickerSheet({
    required this.engineLabel,
    required this.models,
    required this.selectedId,
  });

  final String engineLabel;
  final List<CatalogOption> models;
  final String selectedId;

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.models
        : widget.models
            .where(
              (m) =>
                  m.label.toLowerCase().contains(q) ||
                  m.id.toLowerCase().contains(q),
            )
            .toList();

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: MobileTheme.textMuted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
              child: Row(
                children: [
                  Text(
                    '选择 ${widget.engineLabel} 模型',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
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
            if (widget.models.length > 6)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v),
                  style: TextStyle(fontSize: 14, color: MobileTheme.text),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: MobileTheme.bgCard,
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: MobileTheme.textMuted,
                    ),
                    hintText: '搜索模型名称或 ID（共 ${widget.models.length} 个）',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: MobileTheme.textMuted,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: MobileTheme.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: MobileTheme.border),
                    ),
                  ),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  _FormGroupCard(
                    children: [
                      _ModelPickerRow(
                        title: '使用引擎默认模型',
                        subtitle: '由后端按默认策略选择',
                        selected: widget.selectedId.isEmpty,
                        onTap: () => Navigator.of(context).pop(''),
                      ),
                      for (final m in filtered) ...[
                        Divider(
                          height: 0.6,
                          thickness: 0.6,
                          indent: 14,
                          color: MobileTheme.border,
                        ),
                        _ModelPickerRow(
                          title: m.label,
                          subtitle: m.id != m.label ? m.id : null,
                          selected: widget.selectedId == m.id,
                          onTap: () => Navigator.of(context).pop(m.id),
                        ),
                      ],
                    ],
                  ),
                  if (filtered.isEmpty && q.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 18),
                      child: Center(
                        child: Text(
                          '没有匹配「$q」的模型',
                          style: TextStyle(
                            fontSize: 13,
                            color: MobileTheme.textMuted,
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
    );
  }
}

class _ModelPickerRow extends StatelessWidget {
  const _ModelPickerRow({
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? MobileTheme.accent : MobileTheme.text,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 1.5),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (selected)
              Icon(
                Icons.check_rounded,
                size: 19,
                color: MobileTheme.accent,
              ),
          ],
        ),
      ),
    );
  }
}
