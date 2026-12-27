import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/swarm_api_client.dart';
import '../models/collab_models.dart';
import '../models/swarm_models.dart';
import '../widgets/markdown_bubble.dart';
import '../widgets/top_toast.dart';

/// 1:1 复刻 `CollabRoomView.jsx` 的原生外部协作房间页面：
/// 实时轮询房主协作 Session 状态与消息、支持署名发言、修改我的发言署名、复制分享链接与移出房间。
class CollabRoomPage extends StatefulWidget {
  const CollabRoomPage({
    super.key,
    required this.room,
    required this.api,
    this.storage,
    this.onRemoveRoom,
  });

  final JoinedCollabRoom room;
  final SwarmApiClient api;
  final NodeStorage? storage;
  final Future<void> Function(String token)? onRemoveRoom;

  @override
  State<CollabRoomPage> createState() => _CollabRoomPageState();
}

class _CollabRoomPageState extends State<CollabRoomPage>
    with WidgetsBindingObserver {
  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _inputCtrl = TextEditingController();

  CollabRoomState? _state;
  bool _loading = true;
  bool _sending = false;
  bool _showScrollToBottom = false;
  bool _appForeground = true;
  bool _closed = false;
  String _closedMsg = '';
  String _errMsg = '';
  String _nick = '';
  Timer? _pollTimer;
  Timer? _draftDebounce;
  bool _polling = false;
  int _lastMessageCount = 0;

  String get _draftKey => 'collab_${widget.room.token}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollCtrl.addListener(_onScrollChanged);
    _inputCtrl.addListener(_onDraftChanged);
    _initLocalPrefs();
    _pollOnce(scrollToBottom: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _draftDebounce?.cancel();
    unawaited(
      widget.storage?.saveDraft(widget.api.node.id, _draftKey, _inputCtrl.text),
    );
    _scrollCtrl.dispose();
    _inputCtrl.removeListener(_onDraftChanged);
    _inputCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _appForeground) return;
    _appForeground = fg;
    if (fg && !_closed) {
      _pollTimer?.cancel();
      _pollOnce();
    } else if (!fg) {
      _pollTimer?.cancel();
    }
  }

  Future<void> _initLocalPrefs() async {
    final savedNick = await widget.storage?.getCollabNickname() ?? '';
    final savedDraft =
        await widget.storage?.getDraft(widget.api.node.id, _draftKey) ?? '';
    if (!mounted) return;
    if (savedNick.isNotEmpty) {
      setState(() => _nick = savedNick);
    }
    if (savedDraft.trim().isNotEmpty && _inputCtrl.text.isEmpty) {
      _inputCtrl.text = savedDraft;
      _inputCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _inputCtrl.text.length),
      );
    }
  }

  void _onDraftChanged() {
    final text = _inputCtrl.text;
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(widget.storage?.saveDraft(widget.api.node.id, _draftKey, text));
    });
  }

  void _onScrollChanged() {
    if (!_scrollCtrl.hasClients) return;
    final show = _scrollCtrl.position.pixels > 240;
    if (show != _showScrollToBottom && mounted) {
      setState(() => _showScrollToBottom = show);
    }
  }

  void _scrollToBottomSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      if (_scrollCtrl.position.pixels <= 1.0) return;
      _scrollCtrl.animateTo(
        0.0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  void _scheduleNextPoll(int delayMs) {
    _pollTimer?.cancel();
    if (!mounted || _closed || !_appForeground) return;
    _pollTimer = Timer(Duration(milliseconds: delayMs), () {
      if (mounted && !_closed && _appForeground) {
        _pollOnce();
      }
    });
  }

  Future<void> _pollOnce({bool scrollToBottom = false}) async {
    if (_polling || _closed || !mounted) return;
    _polling = true;
    try {
      final st = await widget.api.fetchCollabRoomState(
        widget.room.token,
        limit: 120,
      );
      if (!mounted) return;
      final grew = st.messages.length > _lastMessageCount;
      _lastMessageCount = st.messages.length;
      setState(() {
        _state = st;
        _loading = false;
        _errMsg = '';
      });
      if (scrollToBottom || (grew && !_showScrollToBottom)) {
        _scrollToBottomSoon();
      }
      _scheduleNextPoll(st.isRunning ? 1200 : 2800);
    } on SwarmApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 404 || e.statusCode == 410) {
        setState(() {
          _loading = false;
          _closed = true;
          _closedMsg = e.message.isNotEmpty
              ? e.message
              : '房主已切回普通 Session，本次协作已结束';
          _errMsg = '';
        });
      } else {
        setState(() {
          _loading = false;
          _errMsg = e.message;
        });
        _scheduleNextPoll(3000);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errMsg = '网络波动，正在自动重连…';
      });
      _scheduleNextPoll(3000);
    } finally {
      _polling = false;
    }
  }

  String get _effectiveSpeaker {
    if (_nick.trim().isNotEmpty) return _nick.trim();
    final visitor = _state?.visitorNode.trim() ?? '';
    if (visitor.isNotEmpty) return visitor;
    if (widget.api.node.nodeId.trim().isNotEmpty) {
      return widget.api.node.nodeId.trim();
    }
    return '协作者';
  }

  void _quoteIntoInput(String rawText) {
    final cleaned = rawText.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.isEmpty) return;
    final excerpt =
        cleaned.length > 120 ? '${cleaned.substring(0, 120)}…' : cleaned;
    final quote = '> $excerpt\n\n';
    final current = _inputCtrl.text;
    _inputCtrl.text = current.isEmpty ? quote : '$quote$current';
    _inputCtrl.selection = TextSelection.fromPosition(
      TextPosition(offset: _inputCtrl.text.length),
    );
    TopToast.show(context, '已引用到输入框');
  }

  Future<void> _send() async {
    final text = _inputCtrl.text.trim();
    final isRunning = _state?.isRunning ?? false;
    if (text.isEmpty || _sending || isRunning || _closed) return;
    HapticFeedback.lightImpact();
    setState(() {
      _sending = true;
      _errMsg = '';
    });
    try {
      await widget.api.sendCollabRoomMessage(
        widget.room.token,
        prompt: text,
        sender: _effectiveSpeaker,
      );
      if (!mounted) return;
      _inputCtrl.clear();
      unawaited(widget.storage?.saveDraft(widget.api.node.id, _draftKey, ''));
      setState(() => _sending = false);
      _pollTimer?.cancel();
      await _pollOnce(scrollToBottom: true);
    } on SwarmApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _errMsg = e.message;
      });
      TopToast.show(context, e.message, isError: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _errMsg = '发送失败：$e';
      });
      TopToast.show(context, '发送失败：$e', isError: true);
    }
  }

  Future<void> _openRoomInfoSheet() async {
    HapticFeedback.selectionClick();
    final hostLabel = (_state?.hostLabel.isNotEmpty == true)
        ? _state!.hostLabel
        : widget.room.hostNodeId;
    final engineLabel = _state?.engineLabel ?? 'agy';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _CollabRoomInfoSheet(
        hostLabel: hostLabel,
        engineLabel: engineLabel,
        shareUrl: widget.room.shareUrl,
        visitorFallback: _state?.visitorNode ?? '',
        initialNick: _nick,
        onSaveNick: (val) async {
          await widget.storage?.setCollabNickname(val);
          if (mounted) {
            setState(() => _nick = val.trim());
            TopToast.show(context, '已保存发言署名');
          }
        },
        onRemoveRoom: widget.onRemoveRoom == null
            ? null
            : () async {
                await widget.onRemoveRoom!(widget.room.token);
                if (mounted) Navigator.of(context).pop();
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final st = _state;
    final title = (st?.title.isNotEmpty == true)
        ? st!.title
        : widget.room.displayTitle;
    final hostLabel = (st?.hostLabel.isNotEmpty == true)
        ? st!.hostLabel
        : widget.room.hostNodeId;
    final engineLabel = st?.engineLabel ?? 'agy';
    final isRunning = st?.isRunning ?? false;
    final displayState = _closed
        ? 'hibernated'
        : isRunning
            ? 'running'
            : (st?.lastError.isNotEmpty == true ? 'error' : 'waiting_input');
    final statusText = _closed
        ? '已结束'
        : isRunning
            ? (st?.statusDetail.isNotEmpty == true ? st!.statusDetail : '运行中…')
            : (st?.lastError.isNotEmpty == true ? '异常' : '在线');
    final messages = st?.messages ?? const <ChatMessage>[];
    final bannerText = _closed
        ? '👤 $_closedMsg'
        : (_errMsg.isNotEmpty
            ? '⚠ $_errMsg'
            : (st?.lastError.isNotEmpty == true ? '⚠ ${st!.lastError}' : ''));

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            // Apple 风格单行顶栏
            Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: MobileTheme.bg,
                border: Border(
                  bottom: BorderSide(
                    color: MobileTheme.border.withValues(alpha: 0.65),
                    width: 0.6,
                  ),
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      size: 21,
                      color: MobileTheme.text,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: _openRoomInfoSheet,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color:
                                        MobileTheme.stateDotColor(displayState),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: MobileTheme.text,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '👥 ${hostLabel.isNotEmpty ? '$hostLabel · ' : ''}$engineLabel · $statusText',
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
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新房间',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.refresh_rounded,
                      size: 19,
                      color: MobileTheme.textSoft,
                    ),
                    onPressed: _closed
                        ? null
                        : () {
                            _pollTimer?.cancel();
                            _pollOnce();
                          },
                  ),
                  IconButton(
                    tooltip: '协作房间信息与署名',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 22,
                      color: MobileTheme.textSoft,
                    ),
                    onPressed: _openRoomInfoSheet,
                  ),
                ],
              ),
            ),

            if (bannerText.isNotEmpty)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: MobileTheme.coralBg,
                  border: Border(
                    bottom: BorderSide(color: MobileTheme.coralBorder),
                  ),
                ),
                child: Text(
                  bannerText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: MobileTheme.coral),
                ),
              ),

            // 倒序消息流
            Expanded(
              child: Stack(
                children: [
                  if (_loading)
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: MobileTheme.accent),
                          const SizedBox(height: 12),
                          Text(
                            '正在连接房主协作 Session…',
                            style: TextStyle(
                              fontSize: 13,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (messages.isEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: Text(
                          _closed
                              ? _closedMsg
                              : '多人协作已就绪，直接在下方以「$_effectiveSpeaker」发言即可。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: MobileTheme.textMuted,
                            height: 1.5,
                          ),
                        ),
                      ),
                    )
                  else
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      child: ListView.builder(
                        controller: _scrollCtrl,
                        reverse: true,
                        addAutomaticKeepAlives: false,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                        padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
                        itemCount: messages.length,
                        itemBuilder: (_, idx) {
                          final msg = messages[messages.length - 1 - idx];
                          return ChatMessageBubble(
                            key: ValueKey<String>(
                              msg.id.isNotEmpty ? msg.id : 'cmsg_$idx',
                            ),
                            message: msg,
                            api: widget.api,
                            assistantLabel: engineLabel,
                            onQuote: _quoteIntoInput,
                          );
                        },
                      ),
                    ),
                  if (_showScrollToBottom)
                    Positioned(
                      right: 12,
                      bottom: 10,
                      child: Material(
                        color: MobileTheme.bgCard,
                        elevation: 3,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                          side: BorderSide(
                            color: MobileTheme.accentBorder,
                            width: 0.9,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _scrollToBottomSoon();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.arrow_downward_rounded,
                                  size: 14,
                                  color: MobileTheme.accent,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '回到最新',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: MobileTheme.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // 底部精简胶囊输入框
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: BoxDecoration(
                color: MobileTheme.bg,
                border: Border(
                  top: BorderSide(
                    color: MobileTheme.border.withValues(alpha: 0.65),
                    width: 0.6,
                  ),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputCtrl,
                      enabled: !_closed,
                      minLines: 1,
                      maxLines: 5,
                      style: TextStyle(fontSize: 14, color: MobileTheme.text),
                      decoration: InputDecoration(
                        hintText: _closed
                            ? '协作已结束'
                            : (isRunning ? '回复中…' : '发消息…'),
                        hintMaxLines: 1,
                        hintStyle: TextStyle(
                          fontSize: 13,
                          color: MobileTheme.textMuted,
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9.5,
                        ),
                        filled: true,
                        fillColor: MobileTheme.bgSubtle,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                          borderSide: BorderSide(
                            color: MobileTheme.accentBorder,
                            width: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _inputCtrl,
                    builder: (_, val, _) {
                      final canSend = !_sending &&
                          !isRunning &&
                          !_closed &&
                          val.text.trim().isNotEmpty;
                      return FilledButton(
                        onPressed: canSend ? _send : null,
                        style: FilledButton.styleFrom(
                          backgroundColor: MobileTheme.accent,
                          foregroundColor: MobileTheme.onAccent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 10,
                          ),
                          minimumSize: const Size(0, 38),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: _sending
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                '发送',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      );
                    },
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

class _CollabRoomInfoSheet extends StatefulWidget {
  const _CollabRoomInfoSheet({
    required this.hostLabel,
    required this.engineLabel,
    required this.shareUrl,
    required this.visitorFallback,
    required this.initialNick,
    required this.onSaveNick,
    this.onRemoveRoom,
  });

  final String hostLabel;
  final String engineLabel;
  final String shareUrl;
  final String visitorFallback;
  final String initialNick;
  final Future<void> Function(String nick) onSaveNick;
  final Future<void> Function()? onRemoveRoom;

  @override
  State<_CollabRoomInfoSheet> createState() => _CollabRoomInfoSheetState();
}

class _CollabRoomInfoSheetState extends State<_CollabRoomInfoSheet> {
  late final TextEditingController _nickCtrl;

  @override
  void initState() {
    super.initState();
    _nickCtrl = TextEditingController(text: widget.initialNick);
  }

  @override
  void dispose() {
    _nickCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(18, 10, 18, 20 + bottomInset),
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
              '👥 协作 Session 信息',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: MobileTheme.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '房主：${widget.hostLabel.isNotEmpty ? widget.hostLabel : '—'} · 引擎：${widget.engineLabel} · 仅共享当前单个 Session',
              style: TextStyle(fontSize: 12.5, color: MobileTheme.textMuted),
            ),
            if (widget.shareUrl.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: MobileTheme.amberBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: MobileTheme.amberBorder),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.shareUrl,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                          color: MobileTheme.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: widget.shareUrl));
                        TopToast.show(context, '已复制协作房间链接');
                      },
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('复制', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _nickCtrl,
              maxLength: 32,
              decoration: InputDecoration(
                labelText: '我的发言署名',
                hintText: widget.visitorFallback.isNotEmpty
                    ? widget.visitorFallback
                    : '你的称呼（留空默认用节点名）',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (widget.onRemoveRoom != null)
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: MobileTheme.coral,
                    ),
                    onPressed: () async {
                      Navigator.of(context).pop();
                      await widget.onRemoveRoom!();
                    },
                    child: const Text('移出此卡片'),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: () async {
                    final nav = Navigator.of(context);
                    await widget.onSaveNick(_nickCtrl.text);
                    if (nav.mounted) nav.pop();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileTheme.accent,
                    foregroundColor: MobileTheme.onAccent,
                  ),
                  child: const Text('保存署名'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 1:1 复刻 `Modals.jsx` 的「转换为协作 Session / 协作设置」半屏弹窗。
Future<CollabSessionInfo?> showSessionCollabSheet(
  BuildContext context, {
  required ManagedWorkItem item,
  required CollabSessionInfo? collabInfo,
  required SwarmApiClient api,
}) {
  return showModalBottomSheet<CollabSessionInfo?>(
    context: context,
    isScrollControlled: true,
    backgroundColor: MobileTheme.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => _SessionCollabSheet(
      item: item,
      collabInfo: collabInfo,
      api: api,
    ),
  );
}

class _SessionCollabSheet extends StatefulWidget {
  const _SessionCollabSheet({
    required this.item,
    required this.collabInfo,
    required this.api,
  });

  final ManagedWorkItem item;
  final CollabSessionInfo? collabInfo;
  final SwarmApiClient api;

  @override
  State<_SessionCollabSheet> createState() => _SessionCollabSheetState();
}

class _SessionCollabSheetState extends State<_SessionCollabSheet> {
  late CollabSessionInfo? _info;
  late final TextEditingController _hostNameCtrl;
  late final TextEditingController _allowedCtrl;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _info = widget.collabInfo;
    _hostNameCtrl = TextEditingController(text: _info?.hostName ?? '');
    _allowedCtrl = TextEditingController(
      text: (_info?.allowedNodes ?? const <String>[]).join(', '),
    );
  }

  @override
  void dispose() {
    _hostNameCtrl.dispose();
    _allowedCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit(String targetMode) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final allowed = _allowedCtrl.text
        .split(RegExp(r'[,，\s]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    try {
      final updated = await widget.api.setSessionCollabMode(
        widget.item.workId,
        mode: targetMode,
        hostName: _hostNameCtrl.text.trim(),
        allowedNodes: allowed,
      );
      if (!mounted) return;
      setState(() {
        _info = updated;
        _busy = false;
      });
      if (targetMode == 'solo') {
        TopToast.show(context, '👤 已转换回普通 Session（原协作链接已失效）');
        Navigator.of(context).pop(updated);
      } else {
        TopToast.show(
          context,
          updated?.shareUrl.isNotEmpty == true
              ? '👥 已开启协作 Session，可复制链接邀请好友'
              : '👥 已保存协作设置',
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '切换失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final isCollab = _info?.isCollab == true;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(18, 10, 18, 20 + bottomInset),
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    isCollab ? '👥 协作 Session 设置' : '👤 转换为协作 Session',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: MobileTheme.text,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(_info),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: MobileTheme.bgCard,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: MobileTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${widget.item.title} · ${isCollab ? '👥 协作 Session' : '👤 普通 Session'}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '处于协作模式时，每位参与者的发言会自动附带「发言人：」署名，且协作者仅能访问当前这单个会话。',
                    style: TextStyle(
                      fontSize: 12,
                      color: MobileTheme.textMuted,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            if (isCollab && _info?.shareUrl.isNotEmpty == true) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: MobileTheme.amberBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: MobileTheme.amberBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '🔗 协作房间链接（发给中继好友即可加入）',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.amber,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _info!.shareUrl,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                              color: MobileTheme.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: _info!.shareUrl),
                            );
                            TopToast.show(context, '已复制协作房间链接');
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: MobileTheme.accent,
                            foregroundColor: MobileTheme.onAccent,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: const Text('复制', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (isCollab && _info?.relayError.isNotEmpty == true) ...[
              const SizedBox(height: 8),
              Text(
                '⚠ ${_info!.relayError}',
                style: TextStyle(fontSize: 12, color: MobileTheme.coral),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _hostNameCtrl,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: '你的发言署名',
                hintText: '留空默认使用当前节点名',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _allowedCtrl,
              decoration: const InputDecoration(
                labelText: '允许加入的中继节点（可选）',
                hintText: '留空表示同中继好友均可加入，多个用逗号分隔',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(fontSize: 12, color: MobileTheme.coral),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                if (isCollab)
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: MobileTheme.coral,
                    ),
                    onPressed: _busy ? null : () => _submit('solo'),
                    child: const Text('转为普通 Session'),
                  )
                else
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(_info),
                    child: const Text('取消'),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: _busy ? null : () => _submit('collab'),
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileTheme.accent,
                    foregroundColor: MobileTheme.onAccent,
                  ),
                  child: Text(
                    _busy
                        ? '处理中…'
                        : (isCollab ? '保存设置' : '转换为协作 Session'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
