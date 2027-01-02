import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/download_service.dart';
import '../core/mobile_theme.dart';
import '../core/notification_service.dart';
import '../core/swarm_api_client.dart';
import '../core/system_bridge_service.dart';
import '../models/swarm_models.dart';
import '../models/v170_models.dart';
import '../widgets/apple_badge.dart';
import '../widgets/top_toast.dart';
import 'file_viewer_page.dart';

/// 原生 A2A 站内信收件箱与对话页（Apple Mail & Messages 分组风格，支持浅/深色主题动态切换）。
class A2AInboxPage extends StatefulWidget {
  const A2AInboxPage({
    super.key,
    required this.api,
    this.onUnreadCountChanged,
    this.onSwitchToAssistant,
  });

  final SwarmApiClient api;
  final ValueChanged<int>? onUnreadCountChanged;
  final VoidCallback? onSwitchToAssistant;

  @override
  State<A2AInboxPage> createState() => _A2AInboxPageState();
}

class _A2AInboxPageState extends State<A2AInboxPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  A2AStateOverview? _state;
  int _sectionTab = 0; // 0 = 收件箱, 1 = 联系人
  bool _loading = true;
  bool _syncing = false;
  bool _markingAllRead = false;
  bool _unreadOnly = false;
  String _query = '';
  String? _error;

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
    try {
      final st = await widget.api.fetchA2AState(slim: true);
      if (!mounted) return;
      setState(() {
        _state = st;
        _loading = false;
        _error = null;
      });
      widget.onUnreadCountChanged?.call(st.unreadCount);
      if (st.unreadCount == 0) {
        unawaited(NotificationService.clearNotificationsByTag('a2a_mail'));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  void _applyOptimisticThreadRead(String threadId, int clearedUnread) {
    final cur = _state;
    if (cur == null || clearedUnread <= 0) return;
    final nextThreads = cur.threads
        .map(
          (t) => t.threadId == threadId && t.unreadCount > 0
              ? t.copyWith(unreadCount: 0)
              : t,
        )
        .toList();
    final nextUnread = (cur.unreadCount - clearedUnread).clamp(0, 999999);
    setState(() {
      _state = cur.copyWith(
        unreadCount: nextUnread,
        threads: nextThreads,
      );
    });
    widget.onUnreadCountChanged?.call(nextUnread);
    if (nextUnread == 0) {
      unawaited(NotificationService.clearNotificationsByTag('a2a_mail'));
    }
  }

  Future<void> _markAllRead() async {
    final cur = _state;
    if (_markingAllRead || cur == null || cur.unreadCount <= 0) return;
    final unreadIds = cur.threads
        .where((t) => t.unreadCount > 0)
        .map((t) => t.threadId)
        .toList();
    if (unreadIds.isEmpty) return;

    HapticFeedback.selectionClick();
    setState(() => _markingAllRead = true);
    try {
      await Future.wait<void>(
        unreadIds.map((tid) => widget.api.markA2AThreadRead(tid)),
      );
      if (!mounted) return;
      final nextThreads = cur.threads
          .map((t) => t.unreadCount > 0 ? t.copyWith(unreadCount: 0) : t)
          .toList();
      setState(() {
        _state = cur.copyWith(unreadCount: 0, threads: nextThreads);
      });
      widget.onUnreadCountChanged?.call(0);
      unawaited(NotificationService.clearNotificationsByTag('a2a_mail'));
      _showSnack('已将全部站内信标为已读');
    } catch (e) {
      _showSnack('标记已读失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _markingAllRead = false);
    }
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await widget.api.syncA2A();
      await _load();
      _showSnack('站内信已同步');
    } catch (e) {
      _showSnack('同步失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openProfileSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _A2AProfileSheet(api: widget.api),
    );
  }

  Future<void> _openStorageCleanupSheet() async {
    final cleaned = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _A2AStorageCleanupSheet(api: widget.api),
    );
    if (cleaned == true && mounted) {
      await _load();
    }
  }

  Future<void> _openComposeSheet({String? initialTo}) async {
    final peers = <String, String>{};
    for (final c in _state?.contacts ?? const <A2AContactItem>[]) {
      if (c.address.isNotEmpty) {
        peers[c.address] = c.displayName;
      }
    }
    for (final t in _state?.threads ?? const <A2AThreadItem>[]) {
      if (t.peerAddress.isNotEmpty) {
        peers.putIfAbsent(t.peerAddress, () => t.displayPeerName);
      }
    }
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _ComposeA2ASheet(
        api: widget.api,
        knownPeers: peers,
        initialTo: initialTo,
      ),
    );
    if (!mounted) return;
    if (result == 'sent') {
      await _load();
      _showSnack('站内信已发出');
    } else if (result == 'assistant') {
      _showSnack('已交由常驻助理代写发送');
      widget.onSwitchToAssistant?.call();
      Navigator.of(context).pop('assistant');
    }
  }

  Future<void> _openAddOrEditContactDialog({A2AContactItem? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _A2AContactDialog(
        api: widget.api,
        existing: existing,
      ),
    );
    if (saved == true && mounted) {
      await _load();
      _showSnack(existing == null ? '已添加联系人' : '已更新联系人备注');
    }
  }

  Future<void> _confirmDeleteContact(A2AContactItem c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('删除联系人？'),
        content: Text('确定删除「${c.displayName}」（${c.address}）吗？'),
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
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deleteA2AContact(c.key);
      await _load();
      _showSnack('已删除联系人');
    } catch (e) {
      _showSnack('删除失败：$e', isError: true);
    }
  }

  Future<void> _confirmDeleteThread(A2AThreadItem t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('删除整段站内信？'),
        content: Text('确定删除与「${t.displayPeerName}」的全部站内信记录吗？此操作无法撤销。'),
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
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deleteA2AThread(t.threadId);
      await _load();
      _showSnack('已删除该段站内信');
    } catch (e) {
      _showSnack('删除失败：$e', isError: true);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, msg, isError: isError);
  }

  List<A2AThreadItem> _filteredThreads(A2AStateOverview st) {
    final q = _query.trim().toLowerCase();
    return st.threads.where((t) {
      if (_unreadOnly && t.unreadCount <= 0) return false;
      if (q.isEmpty) return true;
      return t.displayPeerName.toLowerCase().contains(q) ||
          t.peerAssistantName.toLowerCase().contains(q) ||
          t.peerAddress.toLowerCase().contains(q) ||
          t.lastPreview.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final st = _state;
    final filtered = st != null ? _filteredThreads(st) : const <A2AThreadItem>[];

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 4,
        title: Text(
          '站内信',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: MobileTheme.text,
          ),
        ),
        actions: [
          if ((st?.unreadCount ?? 0) > 0)
            IconButton(
              tooltip: '全部标为已读',
              onPressed: _markingAllRead ? null : _markAllRead,
              icon: _markingAllRead
                  ? SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: MobileTheme.accent,
                      ),
                    )
                  : Icon(
                      Icons.done_all_rounded,
                      color: MobileTheme.accent,
                      size: 21,
                    ),
            ),
          IconButton(
            tooltip: '同步信箱',
            onPressed: _syncing ? null : _syncNow,
            icon: _syncing
                ? SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileTheme.accent,
                    ),
                  )
                : Icon(Icons.sync_rounded, color: MobileTheme.accent, size: 21),
          ),
          if (st?.configured == true)
            PopupMenuButton<String>(
              tooltip: '邮箱名片与空间清理',
              icon: Icon(
                Icons.tune_rounded,
                color: MobileTheme.accent,
                size: 20,
              ),
              onSelected: (choice) {
                if (choice == 'profile') {
                  _openProfileSheet();
                } else if (choice == 'storage') {
                  _openStorageCleanupSheet();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem<String>(
                  value: 'profile',
                  child: Row(
                    children: [
                      Icon(Icons.badge_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('我的发信名片'),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  value: 'storage',
                  child: Row(
                    children: [
                      Icon(Icons.cleaning_services_outlined, size: 18),
                      SizedBox(width: 8),
                      Text('邮箱空间与清理'),
                    ],
                  ),
                ),
              ],
            ),
          if (st?.configured == true)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton.icon(
                onPressed: () => _openComposeSheet(),
                icon: const Icon(Icons.edit_square, size: 16),
                label: const Text(
                  '写信',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: MobileTheme.accent,
                  backgroundColor: MobileTheme.accentBg,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 6,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : _error != null
              ? _buildErrorState()
              : st == null || !st.configured
                  ? _buildUnconfiguredState()
                  : RefreshIndicator(
                      color: MobileTheme.accent,
                      onRefresh: _syncNow,
                      child: ListView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 28),
                        children: [
                          // 分段切换：收件箱 / 联系人
                          Container(
                            padding: const EdgeInsets.all(3),
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: MobileTheme.bgSubtle,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                _SectionSwitchBtn(
                                  label: st.unreadCount > 0
                                      ? '收件箱 (${formatBadgeCount(st.unreadCount)})'
                                      : '收件箱',
                                  active: _sectionTab == 0,
                                  onTap: () => setState(() => _sectionTab = 0),
                                ),
                                _SectionSwitchBtn(
                                  label: '联系人 (${st.contacts.length})',
                                  active: _sectionTab == 1,
                                  onTap: () => setState(() => _sectionTab = 1),
                                ),
                              ],
                            ),
                          ),
                          if (_sectionTab == 1) ...[
                            _buildContactsSection(st),
                          ] else ...[
                          // 本机节点标识 + 全部/未读筛选行
                          Row(
                            children: [
                              if (st.selfNode.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: MobileTheme.bgCard,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: MobileTheme.border,
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: MobileTheme.jade,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        '本机 · ${st.selfNode}',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: MobileTheme.textSoft,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              const Spacer(),
                              _FilterPill(
                                label: '全部 ${st.threads.length}',
                                selected: !_unreadOnly,
                                onTap: () =>
                                    setState(() => _unreadOnly = false),
                              ),
                              const SizedBox(width: 6),
                              _FilterPill(
                                label: '未读 ${st.unreadCount}',
                                selected: _unreadOnly,
                                highlight: st.unreadCount > 0,
                                onTap: () =>
                                    setState(() => _unreadOnly = true),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          // 轻量 Apple 圆角搜索栏
                          Container(
                            decoration: BoxDecoration(
                              color: MobileTheme.bgSubtle,
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: (v) => setState(() => _query = v),
                              style: TextStyle(
                                fontSize: 14,
                                color: MobileTheme.text,
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                  color: MobileTheme.textMuted,
                                ),
                                prefixIconConstraints: const BoxConstraints(
                                  minWidth: 36,
                                  minHeight: 34,
                                ),
                                suffixIcon: _query.isNotEmpty
                                    ? GestureDetector(
                                        onTap: () {
                                          _searchCtrl.clear();
                                          setState(() => _query = '');
                                        },
                                        child: Icon(
                                          Icons.cancel_rounded,
                                          size: 17,
                                          color: MobileTheme.textMuted,
                                        ),
                                      )
                                    : null,
                                hintText: '搜索联系人、助理名或信件内容',
                                hintStyle: TextStyle(
                                  fontSize: 13.5,
                                  color: MobileTheme.textMuted,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),

                          if (filtered.isEmpty)
                            _buildEmptyListState()
                          else
                            Material(
                              color: MobileTheme.bgCard,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                                side: BorderSide(
                                  color: MobileTheme.isDark
                                      ? MobileTheme.border
                                      : MobileTheme.border
                                          .withValues(alpha: 0.65),
                                  width: 0.8,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                children: [
                                  for (var i = 0; i < filtered.length; i++) ...[
                                    if (i > 0)
                                      Divider(
                                        height: 0.6,
                                        thickness: 0.6,
                                        indent: 72,
                                        color: MobileTheme.border,
                                      ),
                                    _A2AThreadRow(
                                      thread: filtered[i],
                                      onLongPress: () =>
                                          _confirmDeleteThread(filtered[i]),
                                      onTap: () async {
                                        final tapped = filtered[i];
                                        Future<void>? markReadTask;
                                        if (tapped.unreadCount > 0) {
                                          _applyOptimisticThreadRead(
                                            tapped.threadId,
                                            tapped.unreadCount,
                                          );
                                          markReadTask = widget.api
                                              .markA2AThreadRead(
                                                tapped.threadId,
                                              )
                                              .catchError((_) {});
                                        }
                                        final detailRes =
                                            await Navigator.of(context)
                                                .push<String>(
                                          MaterialPageRoute<String>(
                                            builder: (_) =>
                                                _A2AThreadDetailPage(
                                              api: widget.api,
                                              thread: tapped,
                                              alreadyMarkedRead:
                                                  markReadTask != null,
                                            ),
                                          ),
                                        );
                                        if (markReadTask != null) {
                                          await markReadTask;
                                        }
                                        if (!mounted) return;
                                        if (detailRes == 'assistant') {
                                          widget.onSwitchToAssistant?.call();
                                          Navigator.of(this.context)
                                              .pop('assistant');
                                          return;
                                        }
                                        await _load();
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
    );
  }

  Widget _buildContactsSection(A2AStateOverview st) {
    final contacts = st.contacts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '已保存节点联系人',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: MobileTheme.textSoft,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: () => _openAddOrEditContactDialog(),
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
              label: const Text('添加联系人', style: TextStyle(fontSize: 12.5)),
            ),
          ],
        ),
        if (contacts.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
            decoration: BoxDecoration(
              color: MobileTheme.bgCard,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: MobileTheme.border, width: 0.7),
            ),
            child: Column(
              children: [
                Icon(
                  Icons.contacts_outlined,
                  size: 32,
                  color: MobileTheme.textMuted,
                ),
                const SizedBox(height: 8),
                Text(
                  '还没有保存外部节点联系人',
                  style: TextStyle(fontSize: 13.5, color: MobileTheme.textMuted),
                ),
              ],
            ),
          )
        else
          Material(
            color: MobileTheme.bgCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: MobileTheme.border, width: 0.8),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < contacts.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 0.6,
                      thickness: 0.6,
                      indent: 62,
                      color: MobileTheme.border,
                    ),
                  _buildContactTile(contacts[i]),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildContactTile(A2AContactItem c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _PeerAvatar(
                name: c.displayName,
                seed: c.address.isNotEmpty ? c.address : c.key,
                size: 38,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    Text(
                      c.address,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                    if (c.note.isNotEmpty)
                      Text(
                        c.note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: MobileTheme.textSoft,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '写信',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.mail_outline_rounded,
                    size: 18, color: MobileTheme.accent),
                onPressed: () => _openComposeSheet(initialTo: c.address),
              ),
              IconButton(
                tooltip: '编辑备注',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.edit_outlined,
                    size: 17, color: MobileTheme.textSoft),
                onPressed: () => _openAddOrEditContactDialog(existing: c),
              ),
              IconButton(
                tooltip: '删除联系人',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.delete_outline_rounded,
                    size: 17, color: MobileTheme.coral),
                onPressed: () => _confirmDeleteContact(c),
              ),
            ],
          ),
          if (c.pendingCard) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
              decoration: BoxDecoration(
                color: MobileTheme.amberBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: MobileTheme.amberBorder),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '收到新名片：${c.pendingCardName.isNotEmpty ? c.pendingCardName : c.displayName}${c.pendingCardBio.isNotEmpty ? " · ${c.pendingCardBio}" : ""}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: MobileTheme.text),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () async {
                      try {
                        await widget.api.acceptA2AContactCard(c.key);
                        await _load();
                        _showSnack('已更新对方名片');
                      } catch (e) {
                        _showSnack('操作失败：$e', isError: true);
                      }
                    },
                    child: const Text('接受'),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () async {
                      try {
                        await widget.api.dismissA2AContactCard(c.key);
                        await _load();
                      } catch (_) {}
                    },
                    child: Text('忽略',
                        style: TextStyle(color: MobileTheme.textMuted)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_rounded, size: 38, color: MobileTheme.coral),
            const SizedBox(height: 10),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: MobileTheme.coral, fontSize: 13.5),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: _load,
              style: FilledButton.styleFrom(
                backgroundColor: MobileTheme.accent,
                foregroundColor: MobileTheme.onAccent,
              ),
              child: const Text('重试加载'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnconfiguredState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: MobileTheme.bgSubtle,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.mail_outline_rounded,
                size: 28,
                color: MobileTheme.textMuted,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '暂未配置跨节点站内信',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: MobileTheme.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '可在电脑端或完整网页版中配置 A2A 中继连接后，即可在手机随时收发跨节点消息。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: MobileTheme.textMuted,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyListState() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 64),
      child: Column(
        children: [
          Icon(
            _unreadOnly
                ? Icons.mark_email_read_outlined
                : Icons.inbox_outlined,
            size: 38,
            color: MobileTheme.textMuted.withValues(alpha: 0.55),
          ),
          const SizedBox(height: 10),
          Text(
            _unreadOnly
                ? '没有未读站内信'
                : (_query.isNotEmpty ? '没有匹配「$_query」的信件' : '收件箱暂时为空'),
            style: TextStyle(
              fontSize: 14,
              color: MobileTheme.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _A2AThreadRow extends StatelessWidget {
  const _A2AThreadRow({
    required this.thread,
    required this.onTap,
    this.onLongPress,
  });

  final A2AThreadItem thread;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final hasUnread = thread.unreadCount > 0;
    final showAssistantTag = thread.peerAssistantName.isNotEmpty &&
        thread.peerAssistantName != thread.displayPeerName;
    final timeStr = _formatA2ATime(thread.lastAt);

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 未读蓝点 + 节点头像
            SizedBox(
              width: 52,
              child: Row(
                children: [
                  SizedBox(
                    width: 10,
                    child: hasUnread
                        ? Container(
                            width: 7.5,
                            height: 7.5,
                            decoration: BoxDecoration(
                              color: MobileTheme.accent,
                              shape: BoxShape.circle,
                            ),
                          )
                        : null,
                  ),
                  _PeerAvatar(
                    name: thread.displayPeerName,
                    seed: thread.peerAddress.isNotEmpty
                        ? thread.peerAddress
                        : thread.threadId,
                    size: 40,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          thread.displayPeerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.text,
                          ),
                        ),
                      ),
                      if (showAssistantTag) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: MobileTheme.indigoBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            thread.peerAssistantName,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: MobileTheme.indigo,
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      if (timeStr.isNotEmpty)
                        Text(
                          timeStr,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: hasUnread
                                ? MobileTheme.accent
                                : MobileTheme.textMuted,
                            fontWeight:
                                hasUnread ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 17,
                        color: MobileTheme.textMuted.withValues(alpha: 0.65),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Text(
                          thread.lastPreview.isEmpty
                              ? '暂无预览内容'
                              : thread.lastPreview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.38,
                            color: hasUnread
                                ? MobileTheme.textSoft
                                : MobileTheme.textMuted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (hasUnread)
                        AppleCountBadge(
                          count: thread.unreadCount,
                          size: 19,
                          fontSize: 10.5,
                        )
                      else if (thread.messageCount > 0)
                        Text(
                          '${thread.messageCount} 封',
                          style: TextStyle(
                            fontSize: 11,
                            color: MobileTheme.textMuted.withValues(alpha: 0.8),
                          ),
                        ),
                    ],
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

class _PeerAvatar extends StatelessWidget {
  const _PeerAvatar({
    required this.name,
    required this.seed,
    this.size = 40,
  });

  final String name;
  final String seed;
  final double size;

  static const List<Color> _palette = <Color>[
    Color(0xFF007AFF),
    Color(0xFF5856D6),
    Color(0xFF34C759),
    Color(0xFFFF9500),
    Color(0xFF30B0C7),
    Color(0xFFAF52DE),
  ];

  @override
  Widget build(BuildContext context) {
    final hash = seed.codeUnits.fold<int>(0, (acc, c) => acc * 31 + c);
    final base = _palette[hash.abs() % _palette.length];
    final clean = name.trim();
    final initial = clean.isNotEmpty ? clean.characters.first.toUpperCase() : '?';

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            base.withValues(alpha: 0.88),
            base,
          ],
        ),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          fontSize: size * 0.44,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    this.highlight = false,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? MobileTheme.accent
        : (highlight ? MobileTheme.coralBg : MobileTheme.bgCard);
    final fg = selected
        ? MobileTheme.onAccent
        : (highlight ? MobileTheme.coral : MobileTheme.textSoft);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: selected
              ? null
              : Border.all(
                  color: highlight ? MobileTheme.coralBorder : MobileTheme.border,
                  width: 0.7,
                ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected || highlight ? FontWeight.w700 : FontWeight.w500,
            color: fg,
          ),
        ),
      ),
    );
  }
}

/// Apple 风格写信半屏弹窗（支持一键点选已有联系人快捷芯片）。
class _ComposeA2ASheet extends StatefulWidget {
  const _ComposeA2ASheet({
    required this.api,
    required this.knownPeers,
    this.initialTo,
  });

  final SwarmApiClient api;
  final Map<String, String> knownPeers; // address -> displayName
  final String? initialTo;

  @override
  State<_ComposeA2ASheet> createState() => _ComposeA2ASheetState();
}

class _ComposeA2ASheetState extends State<_ComposeA2ASheet> {
  late final TextEditingController _toCtrl;
  final TextEditingController _bodyCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  final List<A2AAttachmentItem> _stagedAttachments = <A2AAttachmentItem>[];
  bool _assistMode = false; // false = 直接发送, true = 让助理按指令帮写
  bool _uploading = false;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _toCtrl = TextEditingController(text: widget.initialTo ?? '');
  }

  @override
  void dispose() {
    _toCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _showComposeAttachmentPicker() async {
    if (_uploading || _sending) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.photo_library_outlined,
                  color: MobileTheme.accent),
              title: const Text('从相册选图片'),
              onTap: () => Navigator.of(ctx).pop('image'),
            ),
            ListTile(
              leading: Icon(Icons.insert_drive_file_outlined,
                  color: MobileTheme.accent),
              title: const Text('选择手机文件'),
              subtitle: const Text('PDF、文档、代码、压缩包等，最大 50 MB'),
              onTap: () => Navigator.of(ctx).pop('file'),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'image') {
      await _pickAttachmentImage();
    } else if (choice == 'file') {
      await _pickAttachmentDocument();
    }
  }

  Future<void> _pickAttachmentImage() async {
    if (_uploading || _sending) return;
    try {
      final file = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 88,
        maxWidth: 2048,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _uploading = true;
        _error = null;
      });
      final lower = file.name.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      final staged = await widget.api.stageA2AAttachment(
        bytes: bytes,
        fileName: file.name,
        mimeType: mime,
      );
      if (!mounted) return;
      setState(() {
        _stagedAttachments.add(staged);
        _uploading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _error = '上传附件失败：$e';
      });
    }
  }

  Future<void> _pickAttachmentDocument() async {
    if (_uploading || _sending) return;
    PickedDocumentFile? picked;
    try {
      picked = await SystemBridgeService.pickDocumentFile();
      if (picked == null || !mounted) return;
      setState(() {
        _uploading = true;
        _error = null;
      });
      final bytes = await File(picked.path).readAsBytes();
      final staged = await widget.api.stageA2AAttachment(
        bytes: bytes,
        fileName: picked.name,
        mimeType: picked.mimeType,
      );
      if (!mounted) return;
      setState(() {
        _stagedAttachments.add(staged);
        _uploading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _error = '上传文件失败：$e';
      });
    } finally {
      if (picked != null) {
        unawaited(SystemBridgeService.deleteTempFile(picked.path));
      }
    }
  }

  Future<void> _send() async {
    final to = _toCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (to.isEmpty || body.isEmpty || _sending || _uploading) {
      setState(() => _error = _assistMode ? '请填写收件节点和给助理的写信要求' : '请填写收件节点地址和正文内容');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    final attPaths = _stagedAttachments
        .map((a) => a.path)
        .where((p) => p.isNotEmpty)
        .toList();
    try {
      if (_assistMode) {
        await widget.api.instructA2AMail(
          to: to,
          instruction: body,
          kind: 'request',
          attachments: attPaths,
        );
        if (mounted) Navigator.of(context).pop('assistant');
      } else {
        await widget.api.sendA2AMessage(
          to: to,
          body: body,
          kind: 'request',
          attachments: attPaths,
        );
        if (mounted) Navigator.of(context).pop('sent');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = '发送失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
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
              padding: const EdgeInsets.fromLTRB(18, 10, 10, 8),
              child: Row(
                children: [
                  Text(
                    '写新站内信',
                    style: TextStyle(
                      fontSize: 17.5,
                      fontWeight: FontWeight.w800,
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
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: MobileTheme.bgSubtle,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  children: [
                    _SectionSwitchBtn(
                      label: '直接发送',
                      active: !_assistMode,
                      onTap: () => setState(() => _assistMode = false),
                    ),
                    _SectionSwitchBtn(
                      label: '✨ 让助理帮写',
                      active: _assistMode,
                      onTap: () => setState(() => _assistMode = true),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Material(
                    color: MobileTheme.bgCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: MobileTheme.border, width: 0.8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TextField(
                                controller: _toCtrl,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: MobileTheme.text,
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  border: InputBorder.none,
                                  hintText: '收件节点（例如 swfly-pc@pupla.fun）',
                                  hintStyle: TextStyle(
                                    fontSize: 13.5,
                                    color: MobileTheme.textMuted,
                                  ),
                                  prefixIcon: Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Text(
                                      '发给',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: MobileTheme.textMuted,
                                      ),
                                    ),
                                  ),
                                  prefixIconConstraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 20,
                                  ),
                                ),
                              ),
                              if (widget.knownPeers.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                SizedBox(
                                  height: 28,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: widget.knownPeers.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(width: 6),
                                    itemBuilder: (_, idx) {
                                      final entry = widget.knownPeers.entries
                                          .elementAt(idx);
                                      final active =
                                          _toCtrl.text.trim() == entry.key;
                                      return GestureDetector(
                                        onTap: () => setState(
                                          () => _toCtrl.text = entry.key,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: active
                                                ? MobileTheme.accentBg
                                                : MobileTheme.bgSubtle,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            entry.value,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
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
                        Divider(
                          height: 0.6,
                          thickness: 0.6,
                          indent: 14,
                          color: MobileTheme.border,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                          child: TextField(
                            controller: _bodyCtrl,
                            maxLines: 5,
                            minLines: 3,
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.45,
                              color: MobileTheme.text,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: _assistMode
                                  ? '告诉助理要跟对方沟通什么事，助理会自动组织语言并发送…'
                                  : '输入要发送给对方节点的正文内容…',
                              hintStyle: TextStyle(
                                fontSize: 13.5,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: (_uploading || _sending)
                            ? null
                            : _showComposeAttachmentPicker,
                        icon: _uploading
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(strokeWidth: 1.8),
                              )
                            : const Icon(Icons.attach_file_rounded, size: 15),
                        label: Text(
                          _uploading ? '上传中…' : '添加附件',
                          style: const TextStyle(fontSize: 12),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (_stagedAttachments.isNotEmpty)
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: _stagedAttachments
                                  .map(
                                    (att) => Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: InputChip(
                                        label: Text(
                                          att.name,
                                          style: const TextStyle(fontSize: 11),
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        onDeleted: () => setState(
                                          () => _stagedAttachments.remove(att),
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: TextStyle(fontSize: 12.5, color: MobileTheme.coral),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 46,
                    child: FilledButton(
                      onPressed: (_sending || _uploading) ? null : _send,
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      child: _sending
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: MobileTheme.onAccent,
                              ),
                            )
                          : Text(
                              _assistMode ? '交由助理帮写发送' : '发送站内信',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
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

/// Apple Messages 风格站内信会话详情页。
class _A2AThreadDetailPage extends StatefulWidget {
  const _A2AThreadDetailPage({
    required this.api,
    required this.thread,
    this.alreadyMarkedRead = false,
  });

  final SwarmApiClient api;
  final A2AThreadItem thread;
  final bool alreadyMarkedRead;

  @override
  State<_A2AThreadDetailPage> createState() => _A2AThreadDetailPageState();
}

class _A2AThreadDetailPageState extends State<_A2AThreadDetailPage> {
  final TextEditingController _replyCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  final List<A2AAttachmentItem> _stagedReplyAtts = <A2AAttachmentItem>[];
  late List<A2AMessageItem> _messages;
  bool _loadingThread = false;
  bool _uploadingAtt = false;
  bool _sending = false;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _messages = List<A2AMessageItem>.from(widget.thread.messages);
    if (!widget.alreadyMarkedRead && widget.thread.unreadCount > 0) {
      unawaited(
        widget.api
            .markA2AThreadRead(widget.thread.threadId)
            .catchError((_) {}),
      );
    }
    if (_messages.isEmpty) {
      _loadingThread = true;
      unawaited(_fetchThreadMessages());
    }
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchThreadMessages() async {
    try {
      final t = await widget.api.fetchA2AThread(widget.thread.threadId);
      if (!mounted) return;
      setState(() {
        _messages = List<A2AMessageItem>.from(t.messages);
        _loadingThread = false;
      });
    } catch (_) {
      try {
        final fresh = await widget.api.fetchA2AState();
        final updated = fresh.threads.cast<A2AThreadItem?>().firstWhere(
              (t) => t?.threadId == widget.thread.threadId,
              orElse: () => null,
            );
        if (!mounted) return;
        setState(() {
          if (updated != null) {
            _messages = List<A2AMessageItem>.from(updated.messages);
          }
          _loadingThread = false;
        });
      } catch (_) {
        if (mounted) setState(() => _loadingThread = false);
      }
    }
  }

  Future<void> _refreshThread() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await widget.api.syncA2A();
      await _fetchThreadMessages();
      if (widget.thread.unreadCount > 0) {
        unawaited(
          widget.api
              .markA2AThreadRead(widget.thread.threadId)
              .catchError((_) {}),
        );
      }
      if (mounted) setState(() => _refreshing = false);
    } catch (_) {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _showReplyAttachmentPicker() async {
    if (_uploadingAtt || _sending) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.photo_library_outlined,
                  color: MobileTheme.accent),
              title: const Text('从相册选图片'),
              onTap: () => Navigator.of(ctx).pop('image'),
            ),
            ListTile(
              leading: Icon(Icons.insert_drive_file_outlined,
                  color: MobileTheme.accent),
              title: const Text('选择手机文件'),
              subtitle: const Text('PDF、文档、代码、压缩包等，最大 50 MB'),
              onTap: () => Navigator.of(ctx).pop('file'),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'image') {
      await _pickReplyAttachment();
    } else if (choice == 'file') {
      await _pickReplyDocument();
    }
  }

  Future<void> _pickReplyAttachment() async {
    if (_uploadingAtt || _sending) return;
    try {
      final file = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 88,
        maxWidth: 2048,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() => _uploadingAtt = true);
      final lower = file.name.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      final staged = await widget.api.stageA2AAttachment(
        bytes: bytes,
        fileName: file.name,
        mimeType: mime,
      );
      if (!mounted) return;
      setState(() {
        _stagedReplyAtts.add(staged);
        _uploadingAtt = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingAtt = false);
      TopToast.show(context, '附件上传失败：$e', isError: true);
    }
  }

  Future<void> _pickReplyDocument() async {
    if (_uploadingAtt || _sending) return;
    PickedDocumentFile? picked;
    try {
      picked = await SystemBridgeService.pickDocumentFile();
      if (picked == null || !mounted) return;
      setState(() => _uploadingAtt = true);
      final bytes = await File(picked.path).readAsBytes();
      final staged = await widget.api.stageA2AAttachment(
        bytes: bytes,
        fileName: picked.name,
        mimeType: picked.mimeType,
      );
      if (!mounted) return;
      setState(() {
        _stagedReplyAtts.add(staged);
        _uploadingAtt = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingAtt = false);
      TopToast.show(context, '文件上传失败：$e', isError: true);
    } finally {
      if (picked != null) {
        unawaited(SystemBridgeService.deleteTempFile(picked.path));
      }
    }
  }

  Future<void> _sendReply() async {
    final text = _replyCtrl.text.trim();
    if ((text.isEmpty && _stagedReplyAtts.isEmpty) || _sending || _uploadingAtt) {
      return;
    }
    setState(() => _sending = true);
    try {
      final attPaths = _stagedReplyAtts
          .map((a) => a.path)
          .where((p) => p.isNotEmpty)
          .toList();
      await widget.api.sendA2AMessage(
        to: widget.thread.peerAddress,
        body: text.isNotEmpty ? text : '[发送了 ${attPaths.length} 个附件]',
        kind: 'reply',
        threadId: widget.thread.threadId,
        replyTo: _messages.isNotEmpty ? _messages.last.id : null,
        attachments: attPaths,
      );
      _replyCtrl.clear();
      _stagedReplyAtts.clear();
      await _fetchThreadMessages();
      if (mounted) setState(() => _sending = false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      TopToast.show(context, '回复失败：$e', isError: true);
    }
  }

  Future<void> _handoffMessage(A2AMessageItem m) async {
    try {
      await widget.api.handoffA2AMessage(msgId: m.id);
      if (!mounted) return;
      TopToast.show(context, '已转交常驻助理处理');
      Navigator.of(context).pop('assistant');
    } catch (e) {
      if (mounted) TopToast.show(context, '转交失败：$e', isError: true);
    }
  }

  Future<void> _confirmDeleteMessage(A2AMessageItem m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('删除这条站内信？'),
        content: const Text('删除后无法恢复，确定继续吗？'),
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
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deleteA2AMessage(m.id);
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((x) => x.id == m.id);
      });
      TopToast.show(context, '已删除该条站内信');
    } catch (e) {
      if (mounted) TopToast.show(context, '删除失败：$e', isError: true);
    }
  }

  Future<void> _confirmDeleteCurrentThread() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('删除整段对话？'),
        content: Text('确定删除与「${widget.thread.displayPeerName}」的全部站内信记录吗？'),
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
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deleteA2AThread(widget.thread.threadId);
      if (mounted) {
        TopToast.show(context, '已删除整段对话');
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) TopToast.show(context, '删除失败：$e', isError: true);
    }
  }

  Future<void> _openAttachment(
    A2AMessageItem m,
    A2AAttachmentItem att, {
    bool forceDownload = false,
  }) async {
    final relUrl = att.url.isNotEmpty
        ? att.url
        : '/api/a2a/attachments/${Uri.encodeComponent(m.id)}/${Uri.encodeComponent(att.id)}';
    if (!forceDownload && att.isPreviewable) {
      final mediaUri = att.mediaUri(m.id);
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => FileViewerPage(
            api: widget.api,
            targetPath: mediaUri.isNotEmpty ? mediaUri : relUrl,
            titleHint: att.name,
            fallbackDirectUrl: relUrl,
            fallbackMime: att.mime,
          ),
        ),
      );
      return;
    }
    final res = await DownloadService.downloadHttpUrl(
      url: widget.api.resolveUrl('$relUrl?download=1'),
      suggestedFileName: att.name,
      mimeType: att.mime,
      cookieHeader: widget.api.cookieHeader,
    );
    if (mounted) {
      TopToast.show(
        context,
        res.success ? '已保存到下载：${res.fileName ?? att.name}' : res.message,
        isError: !res.success,
      );
    }
  }

  String _kindLabel(String kind) => switch (kind.toLowerCase()) {
        'notify' => '通知',
        'reply' => '回复',
        'request' => '请求',
        _ => '',
      };

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final showAssistant = widget.thread.peerAssistantName.isNotEmpty &&
        widget.thread.peerAssistantName != widget.thread.displayPeerName;
    final titleText = showAssistant
        ? '${widget.thread.displayPeerName} · ${widget.thread.peerAssistantName}'
        : widget.thread.displayPeerName;

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bgElev,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: Row(
          children: [
            _PeerAvatar(
              name: widget.thread.displayPeerName,
              seed: widget.thread.peerAddress.isNotEmpty
                  ? widget.thread.peerAddress
                  : widget.thread.threadId,
              size: 32,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titleText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  Text(
                    widget.thread.peerAddress,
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
          ],
        ),
        actions: [
          IconButton(
            tooltip: '刷新最新回复',
            onPressed: _refreshing ? null : _refreshThread,
            icon: _refreshing
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileTheme.accent,
                    ),
                  )
                : Icon(
                    Icons.refresh_rounded,
                    size: 20,
                    color: MobileTheme.textSoft,
                  ),
          ),
          IconButton(
            tooltip: '删除整段对话',
            onPressed: _confirmDeleteCurrentThread,
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 20,
              color: MobileTheme.coral,
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.7),
          child: Divider(height: 0.7, color: MobileTheme.border),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loadingThread
                ? Center(
                    child: CircularProgressIndicator(color: MobileTheme.accent),
                  )
                : GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: ListView.builder(
                reverse: true,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              itemCount: _messages.length,
              itemBuilder: (_, idx) {
                final m = _messages[_messages.length - 1 - idx];
                final timeLabel = _formatA2ATime(m.time);
                final kindLabel = _kindLabel(m.kind);
                final fullCopy = (m.body.isNotEmpty && m.body != m.summary)
                    ? (m.summary.isNotEmpty ? '${m.summary}\n\n${m.body}' : m.body)
                    : (m.summary.isNotEmpty ? m.summary : m.body);

                return RepaintBoundary(
                  child: Align(
                    alignment: m.isOutbound
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.of(context).size.width * 0.88,
                      ),
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
                      decoration: BoxDecoration(
                        color: m.isOutbound
                            ? MobileTheme.userBubbleBg
                            : MobileTheme.bgCard,
                        borderRadius: BorderRadius.only(
                          topLeft: const Radius.circular(16),
                          topRight: const Radius.circular(16),
                          bottomLeft: Radius.circular(m.isOutbound ? 16 : 5),
                          bottomRight: Radius.circular(m.isOutbound ? 5 : 16),
                        ),
                        border: Border.all(
                          color: m.isOutbound
                              ? MobileTheme.userBubbleBorder
                              : MobileTheme.border,
                          width: 0.8,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                m.isOutbound
                                    ? '本机发出'
                                    : widget.thread.displayPeerName,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: m.isOutbound
                                      ? MobileTheme.accent
                                      : MobileTheme.indigo,
                                ),
                              ),
                              if (kindLabel.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5.5,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: MobileTheme.bgSubtle,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    kindLabel,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: MobileTheme.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                              const Spacer(),
                              if (timeLabel.isNotEmpty)
                                Text(
                                  timeLabel,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                              if (fullCopy.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: () {
                                    Clipboard.setData(
                                      ClipboardData(text: fullCopy),
                                    );
                                    TopToast.show(context, '已复制站内信内容');
                                  },
                                  child: Icon(
                                    Icons.copy_rounded,
                                    size: 13.5,
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                              ],
                              if (m.id.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Tooltip(
                                  message: '转交助理处理',
                                  child: GestureDetector(
                                    onTap: () => _handoffMessage(m),
                                    child: Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 14,
                                      color: MobileTheme.accent,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () => _confirmDeleteMessage(m),
                                  child: Icon(
                                    Icons.delete_outline_rounded,
                                    size: 14,
                                    color: MobileTheme.coral,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (m.summary.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              m.summary,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                height: 1.45,
                                color: MobileTheme.text,
                              ),
                            ),
                          ],
                          if (m.body.isNotEmpty && m.body != m.summary) ...[
                            if (m.summary.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Divider(
                                height: 0.6,
                                thickness: 0.6,
                                color: MobileTheme.border,
                              ),
                              const SizedBox(height: 8),
                            ] else
                              const SizedBox(height: 6),
                            SelectableText(
                              m.body,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: MobileTheme.textSoft,
                                height: 1.55,
                              ),
                            ),
                          ],
                          if (m.attachments.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: m.attachments.map((att) {
                                final url = widget.api.resolveUrl(
                                  att.url.isNotEmpty
                                      ? att.url
                                      : '/api/a2a/attachments/${Uri.encodeComponent(m.id)}/${Uri.encodeComponent(att.id)}',
                                );
                                if (att.isImage) {
                                  return GestureDetector(
                                    onTap: () => _openAttachment(m, att),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: Image.network(
                                        url,
                                        headers: widget.api.imageAuthHeaders,
                                        width: 112,
                                        height: 84,
                                        fit: BoxFit.cover,
                                        cacheWidth: 320,
                                        errorBuilder: (_, _, _) => Container(
                                          width: 112,
                                          height: 84,
                                          color: MobileTheme.bgSubtle,
                                          alignment: Alignment.center,
                                          child: Icon(
                                            Icons.broken_image_outlined,
                                            color: MobileTheme.textMuted,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }
                                final tag = att.badgeTag;
                                return Container(
                                  decoration: BoxDecoration(
                                    color: MobileTheme.bgSubtle,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: att.isPreviewable
                                          ? MobileTheme.accentBorder
                                          : MobileTheme.border,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      InkWell(
                                        borderRadius:
                                            const BorderRadius.horizontal(
                                          left: Radius.circular(10),
                                        ),
                                        onTap: () => _openAttachment(m, att),
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            8,
                                            6,
                                            6,
                                            6,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (tag.isNotEmpty)
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 5,
                                                    vertical: 1,
                                                  ),
                                                  margin: const EdgeInsets.only(
                                                      right: 5),
                                                  decoration: BoxDecoration(
                                                    color: MobileTheme.accentBg,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            4),
                                                  ),
                                                  child: Text(
                                                    tag,
                                                    style: TextStyle(
                                                      fontSize: 9.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: MobileTheme.accent,
                                                    ),
                                                  ),
                                                )
                                              else
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          right: 5),
                                                  child: Icon(
                                                    Icons
                                                        .insert_drive_file_outlined,
                                                    size: 14,
                                                    color: MobileTheme.accent,
                                                  ),
                                                ),
                                              ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                        maxWidth: 165),
                                                child: Text(
                                                  att.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: MobileTheme.text,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      if (att.isPreviewable)
                                        InkWell(
                                          borderRadius:
                                              const BorderRadius.horizontal(
                                            right: Radius.circular(10),
                                          ),
                                          onTap: () => _openAttachment(
                                            m,
                                            att,
                                            forceDownload: true,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 6,
                                            ),
                                            child: Icon(
                                              Icons.download_rounded,
                                              size: 14.5,
                                              color: MobileTheme.textMuted,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            ),
          ),

          // Apple Messages 胶囊回复栏（支持附加图片）
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            decoration: BoxDecoration(
              color: MobileTheme.bgElev,
              border: Border(top: BorderSide(color: MobileTheme.border)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_stagedReplyAtts.isNotEmpty)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 6),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _stagedReplyAtts
                              .map(
                                (att) => Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: InputChip(
                                    label: Text(
                                      att.name,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    onDeleted: () => setState(
                                      () => _stagedReplyAtts.remove(att),
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: '添加图片或文件附件',
                        visualDensity: VisualDensity.compact,
                        onPressed: (_uploadingAtt || _sending)
                            ? null
                            : _showReplyAttachmentPicker,
                        icon: _uploadingAtt
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: MobileTheme.accent,
                                ),
                              )
                            : Icon(
                                Icons.attach_file_rounded,
                                size: 20,
                                color: MobileTheme.textSoft,
                              ),
                      ),
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: MobileTheme.bgSubtle,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: MobileTheme.border,
                              width: 0.7,
                            ),
                          ),
                          child: TextField(
                            controller: _replyCtrl,
                            minLines: 1,
                            maxLines: 4,
                            style: TextStyle(fontSize: 14, color: MobileTheme.text),
                            decoration: InputDecoration(
                              hintText: '回复 ${widget.thread.displayPeerName}…',
                              hintStyle: TextStyle(
                                fontSize: 13.5,
                                color: MobileTheme.textMuted,
                              ),
                              isDense: true,
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _replyCtrl,
                        builder: (_, val, _) {
                          final canSend =
                              (val.text.trim().isNotEmpty ||
                                      _stagedReplyAtts.isNotEmpty) &&
                                  !_sending &&
                                  !_uploadingAtt;
                          return GestureDetector(
                            onTap: canSend ? _sendReply : null,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: canSend
                                    ? MobileTheme.accent
                                    : MobileTheme.bgSubtle,
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: _sending
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: MobileTheme.onAccent,
                                      ),
                                    )
                                  : Icon(
                                      Icons.arrow_upward_rounded,
                                      size: 20,
                                      color: canSend
                                          ? MobileTheme.onAccent
                                          : MobileTheme.textMuted,
                                    ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionSwitchBtn extends StatelessWidget {
  const _SectionSwitchBtn({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? MobileTheme.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? MobileTheme.text : MobileTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _A2AContactDialog extends StatefulWidget {
  const _A2AContactDialog({
    required this.api,
    this.existing,
  });

  final SwarmApiClient api;
  final A2AContactItem? existing;

  @override
  State<_A2AContactDialog> createState() => _A2AContactDialogState();
}

class _A2AContactDialogState extends State<_A2AContactDialog> {
  late final TextEditingController _addrCtrl;
  late final TextEditingController _aliasCtrl;
  late final TextEditingController _noteCtrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _addrCtrl = TextEditingController(text: widget.existing?.address ?? '');
    _aliasCtrl = TextEditingController(text: widget.existing?.alias ?? '');
    _noteCtrl = TextEditingController(text: widget.existing?.note ?? '');
  }

  @override
  void dispose() {
    _addrCtrl.dispose();
    _aliasCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final addr = _addrCtrl.text.trim();
    if (widget.existing == null && addr.isEmpty) {
      setState(() => _error = '请填写节点地址');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.existing == null) {
        await widget.api.createA2AContact(
          address: addr,
          alias: _aliasCtrl.text.trim(),
          note: _noteCtrl.text.trim(),
        );
      } else {
        await widget.api.updateA2AContact(
          widget.existing!.key,
          alias: _aliasCtrl.text.trim(),
          note: _noteCtrl.text.trim(),
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final isEdit = widget.existing != null;
    return AlertDialog(
      backgroundColor: MobileTheme.bgElev,
      title: Text(isEdit ? '编辑联系人备注' : '添加节点联系人'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _addrCtrl,
              enabled: !isEdit && !_saving,
              decoration: const InputDecoration(
                labelText: '节点地址',
                hintText: '例如 swfly-pc@pupla.fun',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _aliasCtrl,
              enabled: !_saving,
              decoration: const InputDecoration(labelText: '备注名称'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _noteCtrl,
              enabled: !_saving,
              maxLines: 2,
              decoration: const InputDecoration(labelText: '备注说明（可选）'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(fontSize: 12, color: MobileTheme.coral),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? '保存中…' : '保存'),
        ),
      ],
    );
  }
}

String _formatA2ATime(String iso) {
  final dt = DateTime.tryParse(iso)?.toLocal();
  if (dt == null) return '';
  final now = DateTime.now();
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
    return '$hh:$mm';
  }
  final yesterday = now.subtract(const Duration(days: 1));
  if (dt.year == yesterday.year &&
      dt.month == yesterday.month &&
      dt.day == yesterday.day) {
    return '昨天 $hh:$mm';
  }
  final mo = dt.month.toString().padLeft(2, '0');
  final da = dt.day.toString().padLeft(2, '0');
  return '$mo-$da';
}

String _fmtBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '$bytes B';
}

/// 站内信个人发信名片设置抽屉（昵称、简介、相册上传/复用助理头像/移除头像）。
class _A2AProfileSheet extends StatefulWidget {
  const _A2AProfileSheet({required this.api});

  final SwarmApiClient api;

  @override
  State<_A2AProfileSheet> createState() => _A2AProfileSheetState();
}

class _A2AProfileSheetState extends State<_A2AProfileSheet> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _bioCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  A2AProfileInfo? _profile;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bioCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await widget.api.fetchA2AProfile();
      if (!mounted) return;
      _nameCtrl.text = p.displayName;
      _bioCtrl.text = p.bio;
      setState(() {
        _profile = p;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _saveProfile() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await widget.api.patchA2AProfile(
        displayName: _nameCtrl.text.trim(),
        bio: _bioCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _profile = updated;
        _busy = false;
      });
      TopToast.show(context, '已保存发信名片');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '保存失败：$e', isError: true);
    }
  }

  Future<void> _pickAndUploadAvatar() async {
    if (_busy) return;
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    if (picked == null) return;
    setState(() => _busy = true);
    try {
      final bytes = await picked.readAsBytes();
      final lower = picked.name.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      final updated = await widget.api.uploadA2AProfileAvatar(
        bytes: bytes,
        mimeType: mime,
      );
      if (!mounted) return;
      setState(() {
        _profile = updated;
        _busy = false;
      });
      TopToast.show(context, '已更新发信头像');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '上传头像失败：$e', isError: true);
    }
  }

  Future<void> _useAssistantAvatar() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await widget.api.useAssistantAvatarForA2AProfile();
      if (!mounted) return;
      setState(() {
        _profile = updated;
        _busy = false;
      });
      TopToast.show(context, '已复用助理品牌头像');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '复用失败：$e', isError: true);
    }
  }

  Future<void> _clearAvatar() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await widget.api.clearA2AProfileAvatar();
      if (!mounted) return;
      setState(() {
        _profile = updated;
        _busy = false;
      });
      TopToast.show(context, '已清除自定义头像');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '清除失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final p = _profile;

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
                '我的发信名片',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '发送跨节点站内信时可附带名片信息，方便对方一键认领备注与头像。',
                style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
              ),
              const SizedBox(height: 14),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null && p == null)
                Text(_error!, style: TextStyle(color: MobileTheme.coral))
              else ...[
                Row(
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: MobileTheme.accentBg,
                      backgroundImage: (p?.hasAvatar == true &&
                              p!.avatarUrl.isNotEmpty)
                          ? NetworkImage(
                              widget.api.resolveUrl(p.avatarUrl),
                              headers: widget.api.imageAuthHeaders,
                            )
                          : null,
                      child: (p?.hasAvatar != true)
                          ? Icon(
                              Icons.person_rounded,
                              size: 28,
                              color: MobileTheme.accent,
                            )
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          OutlinedButton(
                            onPressed: _busy ? null : _pickAndUploadAvatar,
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            child: const Text('相册换头像'),
                          ),
                          OutlinedButton(
                            onPressed: _busy ? null : _useAssistantAvatar,
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            child: const Text('用助理头像'),
                          ),
                          if (p?.hasAvatar == true)
                            TextButton(
                              onPressed: _busy ? null : _clearAvatar,
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: MobileTheme.coral,
                              ),
                              child: const Text('移除'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameCtrl,
                  maxLength: 48,
                  decoration: const InputDecoration(
                    labelText: '名片昵称',
                    border: OutlineInputBorder(),
                    isDense: true,
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bioCtrl,
                  maxLength: 120,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: '个人签名 / 简介（可选）',
                    border: OutlineInputBorder(),
                    isDense: true,
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _busy ? null : _saveProfile,
                  child: Text(_busy ? '保存中…' : '保存名片'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 站内信空间统计、自动保留策略与试算清理抽屉（默认清理 30 天前已读，强制先试算再确认）。
class _A2AStorageCleanupSheet extends StatefulWidget {
  const _A2AStorageCleanupSheet({required this.api});

  final SwarmApiClient api;

  @override
  State<_A2AStorageCleanupSheet> createState() =>
      _A2AStorageCleanupSheetState();
}

class _A2AStorageCleanupSheetState extends State<_A2AStorageCleanupSheet> {
  A2AStorageStats? _stats;
  A2ACleanupResult? _preview;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  String _mode = 'old_read';
  final TextEditingController _daysCtrl = TextEditingController(text: '30');
  final TextEditingController _autoDaysCtrl = TextEditingController(text: '30');
  final TextEditingController _attDaysCtrl = TextEditingController(text: '0');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _daysCtrl.dispose();
    _autoDaysCtrl.dispose();
    _attDaysCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final st = await widget.api.fetchA2AStorage();
      if (!mounted) return;
      _autoDaysCtrl.text = '${st.autoCleanupDays}';
      _attDaysCtrl.text = '${st.attachmentRetentionDays}';
      setState(() {
        _stats = st;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _saveRetention() async {
    final autoDays = int.tryParse(_autoDaysCtrl.text.trim());
    final attDays = int.tryParse(_attDaysCtrl.text.trim());
    if (autoDays == null || attDays == null || autoDays < 0 || attDays < 0) {
      TopToast.show(context, '请填写非负整数天数（0 表示关闭）', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.patchA2ARetention(
        autoCleanupDays: autoDays,
        attachmentRetentionDays: attDays,
      );
      if (!mounted) return;
      TopToast.show(context, '已保存自动清理保留策略');
      await _load();
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '保存策略失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runDryRunPreview() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final days = int.tryParse(_daysCtrl.text.trim());
      final res = await widget.api.cleanupA2AMail(
        mode: _mode,
        olderThanDays: (_mode == 'old_read' || _mode == 'attachments_only')
            ? (days ?? 30)
            : null,
        includeUnread: false,
        dryRun: true,
      );
      if (!mounted) return;
      setState(() {
        _preview = res;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '试算失败：$e', isError: true);
    }
  }

  Future<void> _executeCleanup() async {
    final pre = _preview;
    if (pre == null || _busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('确认清理站内信？'),
        content: Text(
          '将删除 ${pre.deletedMessages} 封邮件、${pre.deletedActivity} 条活动日志、${pre.freedFiles} 个附件文件（预计释放 ${_fmtBytes(pre.freedBytes)}），受保护与未读邮件会自动跳过。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: MobileTheme.coral),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认清理'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final days = int.tryParse(_daysCtrl.text.trim());
      final res = await widget.api.cleanupA2AMail(
        mode: _mode,
        olderThanDays: (_mode == 'old_read' || _mode == 'attachments_only')
            ? (days ?? 30)
            : null,
        includeUnread: false,
        dryRun: false,
      );
      if (!mounted) return;
      TopToast.show(
        context,
        '清理完成：删 ${res.deletedMessages} 封，释放 ${_fmtBytes(res.freedBytes)}',
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '清理失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final st = _stats;
    final pre = _preview;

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
                '邮箱空间统计与清理',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 10),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null && st == null)
                Text(_error!, style: TextStyle(color: MobileTheme.coral))
              else if (st != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: MobileTheme.bgCard,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: MobileTheme.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '总占用：${_fmtBytes(st.totalBytes)} · ${st.messageCount} 封信（${st.threadCount} 会话，${st.unreadCount} 未读）',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '附件 ${st.attachmentFiles} 个（${_fmtBytes(st.attachmentBytes)}） · 孤立文件 ${st.orphanAttachmentFiles} 个 · 活动日志 ${st.activityCount} 条',
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '自动保留策略（天，0 表示关闭）',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.textSoft,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _autoDaysCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '已读自动清理',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _attDaysCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '附件单独保留',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _busy ? null : _saveRetention,
                      child: const Text('保存'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  '手动清理（先试算预览，跳过未读）',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.textSoft,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: const [
                    ('old_read', '过期已读'),
                    ('all_read', '全部已读'),
                    ('attachments_only', '仅清旧附件'),
                    ('orphans_only', '清孤立文件'),
                    ('activity_log', '清活动日志'),
                  ].map((pair) {
                    return ChoiceChip(
                      label: Text(pair.$2, style: const TextStyle(fontSize: 12)),
                      selected: _mode == pair.$1,
                      onSelected: (_) => setState(() {
                        _mode = pair.$1;
                        _preview = null;
                      }),
                    );
                  }).toList(growable: false),
                ),
                if (_mode == 'old_read' || _mode == 'attachments_only') ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _daysCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() => _preview = null),
                    decoration: const InputDecoration(
                      labelText: '清理多少天之前的记录（默认 30 天）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                if (pre != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: MobileTheme.amberBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: MobileTheme.amberBorder),
                    ),
                    child: Text(
                      '试算结果：可删 ${pre.deletedMessages} 封邮件、${pre.deletedActivity} 条日志、${pre.freedFiles} 个文件，预计释放 ${_fmtBytes(pre.freedBytes)}${pre.skippedProtected > 0 ? '（自动保护 ${pre.skippedProtected} 封）' : ''}。',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.amber,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _busy ? null : _runDryRunPreview,
                        child: Text(_busy ? '试算中…' : '试算影响范围'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: MobileTheme.coral,
                        ),
                        onPressed: (_busy ||
                                pre == null ||
                                (pre.deletedMessages == 0 &&
                                    pre.deletedActivity == 0 &&
                                    pre.freedFiles == 0))
                            ? null
                            : _executeCleanup,
                        child: const Text('确认执行清理'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
