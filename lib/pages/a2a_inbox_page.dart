import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';

/// 原生 A2A 站内信收件箱与会话回复页（支持 Apple 浅色 / 深色动态切换）。
class A2AInboxPage extends StatefulWidget {
  const A2AInboxPage({
    super.key,
    required this.api,
  });

  final SwarmApiClient api;

  @override
  State<A2AInboxPage> createState() => _A2AInboxPageState();
}

class _A2AInboxPageState extends State<A2AInboxPage> {
  A2AStateOverview? _state;
  bool _loading = true;
  bool _syncing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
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
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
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

  Future<void> _openComposeDialog() async {
    final toCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();
    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        MobileTheme.watch(ctx);
        return AlertDialog(
          backgroundColor: MobileTheme.bgElev,
          title: const Text('发送新站内信'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: toCtrl,
                decoration: const InputDecoration(
                  labelText: '目标节点地址',
                  hintText: '例如：node_id 或对端地址',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bodyCtrl,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: '消息正文',
                  hintText: '输入要发送的内容…',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: MobileTheme.accent,
                foregroundColor: MobileTheme.onAccent,
              ),
              onPressed: () async {
                if (toCtrl.text.trim().isEmpty ||
                    bodyCtrl.text.trim().isEmpty) {
                  return;
                }
                try {
                  await widget.api.sendA2AMessage(
                    to: toCtrl.text.trim(),
                    body: bodyCtrl.text.trim(),
                    kind: 'request',
                  );
                  if (ctx.mounted) Navigator.of(ctx).pop(true);
                } catch (e) {
                  _showSnack('发送失败：$e', isError: true);
                }
              },
              child: const Text('发送'),
            ),
          ],
        );
      },
    );
    toCtrl.dispose();
    bodyCtrl.dispose();
    if (sent == true) {
      await _load();
      _showSnack('站内信已发出');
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
    final st = _state;
    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bgElev,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '站内信（A2A）',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: MobileTheme.text,
              ),
            ),
            if (st != null && st.selfNode.isNotEmpty)
              Text(
                '本机：${st.selfNode}',
                style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '同步信箱',
            icon: _syncing
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileTheme.accent,
                    ),
                  )
                : Icon(Icons.sync_rounded, color: MobileTheme.textSoft),
            onPressed: _syncNow,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: MobileTheme.border),
        ),
      ),
      floatingActionButton: (st?.configured == true)
          ? FloatingActionButton.extended(
              onPressed: _openComposeDialog,
              backgroundColor: MobileTheme.accent,
              foregroundColor: MobileTheme.onAccent,
              icon: const Icon(Icons.edit_outlined),
              label: const Text(
                '写信',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            )
          : null,
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: MobileTheme.coral),
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                )
              : st == null || !st.configured
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Text(
                          '当前节点暂未配置 A2A 站内信中继连接，可在电脑端或完整网页版中配置后使用。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: MobileTheme.textMuted,
                            height: 1.5,
                          ),
                        ),
                      ),
                    )
                  : st.threads.isEmpty
                      ? Center(
                          child: Text(
                            '收件箱暂时为空',
                            style: TextStyle(color: MobileTheme.textMuted),
                          ),
                        )
                      : RefreshIndicator(
                          color: MobileTheme.accent,
                          onRefresh: _syncNow,
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 80),
                            itemCount: st.threads.length,
                            itemBuilder: (_, idx) {
                              final thread = st.threads[idx];
                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  color: MobileTheme.bgCard,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: thread.unreadCount > 0
                                        ? MobileTheme.accentBorder
                                        : MobileTheme.border,
                                  ),
                                ),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 6,
                                  ),
                                  title: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          thread.displayPeerName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 15,
                                            color: MobileTheme.text,
                                          ),
                                        ),
                                      ),
                                      if (thread.unreadCount > 0)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: MobileTheme.coral,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            '${thread.unreadCount} 未读',
                                            style: const TextStyle(
                                              fontSize: 10.5,
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 5),
                                    child: Text(
                                      thread.lastPreview.isEmpty
                                          ? '暂无预览内容'
                                          : thread.lastPreview,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: MobileTheme.textMuted,
                                      ),
                                    ),
                                  ),
                                  onTap: () async {
                                    await Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => _A2AThreadDetailPage(
                                          api: widget.api,
                                          thread: thread,
                                        ),
                                      ),
                                    );
                                    _load();
                                  },
                                ),
                              );
                            },
                          ),
                        ),
    );
  }
}

class _A2AThreadDetailPage extends StatefulWidget {
  const _A2AThreadDetailPage({
    required this.api,
    required this.thread,
  });

  final SwarmApiClient api;
  final A2AThreadItem thread;

  @override
  State<_A2AThreadDetailPage> createState() => _A2AThreadDetailPageState();
}

class _A2AThreadDetailPageState extends State<_A2AThreadDetailPage> {
  final TextEditingController _replyCtrl = TextEditingController();
  late List<A2AMessageItem> _messages;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _messages = List<A2AMessageItem>.from(widget.thread.messages);
    if (widget.thread.unreadCount > 0) {
      widget.api.markA2AThreadRead(widget.thread.threadId).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _replyCtrl.dispose();
    super.dispose();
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
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('回复失败：$e'),
            backgroundColor: MobileTheme.coral,
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bgElev,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.thread.displayPeerName,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: MobileTheme.text,
              ),
            ),
            Text(
              widget.thread.peerAddress,
              style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: MobileTheme.border),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              reverse: true,
              padding: const EdgeInsets.all(14),
              itemCount: _messages.length,
              itemBuilder: (_, idx) {
                final m = _messages[_messages.length - 1 - idx];
                return Align(
                  alignment: m.isOutbound
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.86,
                    ),
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: m.isOutbound
                          ? MobileTheme.userBubbleBg
                          : MobileTheme.bgCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: m.isOutbound
                            ? MobileTheme.userBubbleBorder
                            : MobileTheme.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.isOutbound ? '本机发出' : widget.thread.displayPeerName,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: m.isOutbound
                                ? MobileTheme.accent
                                : MobileTheme.indigo,
                          ),
                        ),
                        if (m.summary.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            m.summary,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: MobileTheme.text,
                            ),
                          ),
                        ],
                        if (m.body.isNotEmpty && m.body != m.summary) ...[
                          const SizedBox(height: 5),
                          SelectableText(
                            m.body,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: MobileTheme.textSoft,
                              height: 1.48,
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
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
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
                    child: TextField(
                      controller: _replyCtrl,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: '直接回复对方节点…',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: MobileTheme.accent,
                      foregroundColor: MobileTheme.onAccent,
                    ),
                    icon: _sending
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: MobileTheme.onAccent,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 20),
                    onPressed: _sending ? null : _sendReply,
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
