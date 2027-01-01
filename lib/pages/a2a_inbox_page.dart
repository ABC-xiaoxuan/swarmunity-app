import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/notification_service.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../widgets/apple_badge.dart';
import '../widgets/top_toast.dart';

/// 原生 A2A 站内信收件箱与对话页（Apple Mail & Messages 分组风格，支持浅/深色主题动态切换）。
class A2AInboxPage extends StatefulWidget {
  const A2AInboxPage({
    super.key,
    required this.api,
    this.onUnreadCountChanged,
  });

  final SwarmApiClient api;
  final ValueChanged<int>? onUnreadCountChanged;

  @override
  State<A2AInboxPage> createState() => _A2AInboxPageState();
}

class _A2AInboxPageState extends State<A2AInboxPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  A2AStateOverview? _state;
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
      final st = await widget.api.fetchA2AState();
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

  Future<void> _openComposeSheet({String? initialTo}) async {
    final peers = <String, String>{};
    for (final t in _state?.threads ?? const <A2AThreadItem>[]) {
      if (t.peerAddress.isNotEmpty) {
        peers[t.peerAddress] = t.displayPeerName;
      }
    }
    final sent = await showModalBottomSheet<bool>(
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
    if (sent == true) {
      await _load();
      _showSnack('站内信已发出');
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
                                        await Navigator.of(context).push(
                                          MaterialPageRoute<void>(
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
                                        if (mounted) {
                                          await _load();
                                        }
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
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
  });

  final A2AThreadItem thread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasUnread = thread.unreadCount > 0;
    final showAssistantTag = thread.peerAssistantName.isNotEmpty &&
        thread.peerAssistantName != thread.displayPeerName;
    final timeStr = _formatA2ATime(thread.lastAt);

    return InkWell(
      onTap: onTap,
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

  Future<void> _send() async {
    final to = _toCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (to.isEmpty || body.isEmpty || _sending) {
      setState(() => _error = '请填写收件节点地址和正文内容');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.api.sendA2AMessage(
        to: to,
        body: body,
        kind: 'request',
      );
      if (mounted) Navigator.of(context).pop(true);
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
                    onPressed: () => Navigator.of(context).pop(false),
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
                              hintText: '输入要发送给对方节点的正文内容…',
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
                      onPressed: _sending ? null : _send,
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
                          : const Text(
                              '发送站内信',
                              style: TextStyle(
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
  late List<A2AMessageItem> _messages;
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
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshThread() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await widget.api.syncA2A();
      final fresh = await widget.api.fetchA2AState();
      final updated = fresh.threads.cast<A2AThreadItem?>().firstWhere(
            (t) => t?.threadId == widget.thread.threadId,
            orElse: () => null,
          );
      if (!mounted) return;
      if (updated != null && updated.unreadCount > 0) {
        unawaited(
          widget.api
              .markA2AThreadRead(widget.thread.threadId)
              .catchError((_) {}),
        );
      }
      setState(() {
        if (updated != null) {
          _messages = List<A2AMessageItem>.from(updated.messages);
        }
        _refreshing = false;
      });
    } catch (_) {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _sendReply() async {
    final text = _replyCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await widget.api.sendA2AMessage(
        to: widget.thread.peerAddress,
        body: text,
        kind: 'reply',
        threadId: widget.thread.threadId,
        replyTo: _messages.isNotEmpty ? _messages.last.id : null,
      );
      _replyCtrl.clear();
      final fresh = await widget.api.fetchA2AState();
      final updatedThread = fresh.threads.cast<A2AThreadItem?>().firstWhere(
            (t) => t?.threadId == widget.thread.threadId,
            orElse: () => null,
          );
      if (!mounted) return;
      setState(() {
        if (updatedThread != null) {
          _messages = List<A2AMessageItem>.from(updatedThread.messages);
        }
        _sending = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      TopToast.show(context, '回复失败：$e', isError: true);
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
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.7),
          child: Divider(height: 0.7, color: MobileTheme.border),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: GestureDetector(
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
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            ),
          ),

          // Apple Messages 胶囊回复栏
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: MobileTheme.bgElev,
              border: Border(top: BorderSide(color: MobileTheme.border)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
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
                      final canSend = val.text.trim().isNotEmpty && !_sending;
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
            ),
          ),
        ],
      ),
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
