import 'dart:async';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/audio_recorder_service.dart';
import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../widgets/brand_avatar.dart';
import '../widgets/markdown_bubble.dart';

class _PendingAssistantImage {
  const _PendingAssistantImage({
    required this.name,
    required this.mimeType,
    required this.bytes,
  });

  final String name;
  final String mimeType;
  final Uint8List bytes;
}

/// 1:1 复刻 `MobileApp.jsx` 的「✨ 助理」全屏对话页：
/// 顶部品牌头 + 站内信红点 + 横向快捷 Chip（引擎切换 / ✨ 巡检简报 / 📂 查未托管 / 🔔 谁在等我 / 🧹 清空）+ 倒序消息流 + 原生语音/发图输入栏。
class AssistantTab extends StatefulWidget {
  const AssistantTab({
    super.key,
    required this.api,
    required this.brand,
    required this.a2aUnreadCount,
    required this.onOpenA2A,
    required this.onOpenWebFallback,
    this.onOpenStyleMirror,
    this.onRefreshBrand,
  });

  final SwarmApiClient api;
  final BrandInfo brand;
  final int a2aUnreadCount;
  final VoidCallback onOpenA2A;
  final VoidCallback onOpenWebFallback;
  final VoidCallback? onOpenStyleMirror;
  final Future<void> Function()? onRefreshBrand;

  @override
  State<AssistantTab> createState() => _AssistantTabState();
}

class _AssistantTabState extends State<AssistantTab> {
  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _inputCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  AssistantState? _state;
  String _selectedEngine = 'auto';
  bool _loading = true;
  bool _sending = false;
  bool _recordingVoice = false;
  bool _transcribingVoice = false;
  String? _error;
  Timer? _pollTimer;
  bool _fetchingState = false;
  final List<_PendingAssistantImage> _pendingImages = <_PendingAssistantImage>[];

  @override
  void initState() {
    super.initState();
    _loadState(scrollToBottom: true);
  }

  @override
  void dispose() {
    if (_recordingVoice) {
      AudioRecorderService.cancelRecording();
    }
    _pollTimer?.cancel();
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadState({bool scrollToBottom = false}) async {
    if (_fetchingState) return;
    _fetchingState = true;
    try {
      final st = await widget.api.fetchAssistantState();
      if (!mounted) return;
      final prevLen = _state?.messages.length ?? 0;
      setState(() {
        _state = st;
        if (st.engine.isNotEmpty &&
            const {'auto', 'agy', 'codex', 'opencode'}.contains(st.engine)) {
          _selectedEngine = st.engine;
        }
        _loading = false;
        _error = null;
      });
      _syncPolling(st.running);
      if (scrollToBottom || st.messages.length > prevLen || st.running) {
        _scrollToBottomSoon();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    } finally {
      _fetchingState = false;
    }
  }

  void _syncPolling(bool running) {
    if (running) {
      _pollTimer ??= Timer.periodic(
        const Duration(milliseconds: 900),
        (_) => _loadState(),
      );
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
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

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        imageQuality: 88,
        maxWidth: 2048,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final lower = file.name.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      if (!mounted) return;
      setState(() {
        _pendingImages.add(
          _PendingAssistantImage(name: file.name, mimeType: mime, bytes: bytes),
        );
      });
    } catch (e) {
      _showSnack('选取图片失败：$e', isError: true);
    }
  }

  void _showMediaPicker() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: MobileTheme.bgElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                Icons.photo_library_outlined,
                color: MobileTheme.accent,
              ),
              title: const Text('从相册选图'),
              onTap: () {
                Navigator.of(ctx).pop();
                _pickImage(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.camera_alt_outlined,
                color: MobileTheme.accent,
              ),
              title: Text('拍照直接发给${widget.brand.assistantName}'),
              onTap: () {
                Navigator.of(ctx).pop();
                _pickImage(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleVoiceRecording() async {
    if (_transcribingVoice) return;
    if (!_recordingVoice) {
      try {
        final ok = await AudioRecorderService.startRecording();
        if (!ok) {
          _showSnack('未获得麦克风权限，无法录音', isError: true);
          return;
        }
        if (mounted) setState(() => _recordingVoice = true);
      } catch (e) {
        _showSnack('启动录音失败：$e', isError: true);
      }
      return;
    }

    setState(() {
      _recordingVoice = false;
      _transcribingVoice = true;
    });
    final clip = await AudioRecorderService.stopRecording();
    if (clip == null || clip.durationMs < 400) {
      if (mounted) {
        setState(() => _transcribingVoice = false);
        _showSnack('录音时间太短，已取消');
      }
      return;
    }

    try {
      final text = await widget.api.transcribeAudio(
        bytes: clip.bytes,
        fileName: clip.fileName,
        mimeType: clip.mimeType,
      );
      if (!mounted) return;
      setState(() => _transcribingVoice = false);
      if (text.isNotEmpty) {
        final existing = _inputCtrl.text.trim();
        _inputCtrl.text = existing.isEmpty ? text : '$existing $text';
        _inputCtrl.selection = TextSelection.fromPosition(
          TextPosition(offset: _inputCtrl.text.length),
        );
        _showSnack('已识别语音并填入输入框');
        return;
      }
    } catch (_) {}

    try {
      final att = await widget.api.uploadAssistantMedia(
        bytes: clip.bytes,
        fileName: clip.fileName,
        mimeType: clip.mimeType,
      );
      final nextState = await widget.api.sendAssistantMessage(
        message: '（发送了一段原声语音）',
        attachments: <Map<String, dynamic>>[att],
      );
      if (!mounted) return;
      setState(() {
        _transcribingVoice = false;
        _state = nextState;
      });
      _syncPolling(nextState.running);
      _scrollToBottomSoon();
      _showSnack('已将原声语音直接发给${widget.brand.assistantName}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _transcribingVoice = false);
      _showSnack('发送语音失败：$e', isError: true);
    }
  }

  Future<void> _send({String? quickPrompt}) async {
    final text = (quickPrompt ?? _inputCtrl.text).trim();
    if (text.isEmpty && _pendingImages.isEmpty) return;
    if (_sending) return;
    HapticFeedback.lightImpact();

    setState(() => _sending = true);
    try {
      final attachments = <Map<String, dynamic>>[];
      if (quickPrompt == null) {
        for (final img in _pendingImages) {
          final att = await widget.api.uploadAssistantMedia(
            bytes: img.bytes,
            fileName: img.name,
            mimeType: img.mimeType,
          );
          attachments.add(att);
        }
      }

      final nextState = await widget.api.sendAssistantMessage(
        message: text,
        attachments: attachments,
      );
      if (!mounted) return;
      if (quickPrompt == null) {
        _inputCtrl.clear();
        _pendingImages.clear();
      }
      setState(() {
        _sending = false;
        _state = nextState;
      });
      _syncPolling(nextState.running);
      _scrollToBottomSoon();
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      _showSnack('发送失败：$e', isError: true);
    }
  }

  Future<void> _runBriefing() async {
    try {
      await widget.api.runBriefing();
      await _loadState(scrollToBottom: true);
      _showSnack('已发起巡检简报');
    } catch (e) {
      _showSnack('巡检失败：$e', isError: true);
    }
  }

  Future<void> _switchEngine(String eng) async {
    setState(() => _selectedEngine = eng);
    try {
      await widget.api.patchAssistantEngine(eng);
      await _loadState();
      _showSnack('已切换${widget.brand.assistantName}引擎为 $eng');
    } catch (e) {
      _showSnack('切换失败：$e', isError: true);
    }
  }

  Future<void> _cancel() async {
    try {
      await widget.api.cancelAssistant();
      await _loadState();
      _showSnack('已停止${widget.brand.assistantName}回复');
    } catch (e) {
      _showSnack('停止失败：$e', isError: true);
    }
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: Text('清空与${widget.brand.assistantName}的对话'),
        content: Text('确定清空与「${widget.brand.assistantName}」的当前对话记录吗？'),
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
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.api.clearAssistant();
      await _loadState();
      _showSnack('已清空与${widget.brand.assistantName}的对话');
    } catch (e) {
      _showSnack('清空失败：$e', isError: true);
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
    final messages = <ChatMessage>[
      ...(st?.messages ?? const <ChatMessage>[]),
      if (st?.streamingMessage != null) st!.streamingMessage!,
    ];
    final isRunning = st?.running ?? false;
    final effEng = st?.effectiveEngine ?? 'agy';
    final engLabel = effEng == 'codex'
        ? '⚡ Codex'
        : effEng == 'opencode'
            ? '🧩 OpenCode'
            : '🐝 agy';

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // 1:1 复刻 MobileApp.jsx 助理页 m-topbar
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: MobileTheme.bgElev,
                border: Border(bottom: BorderSide(color: MobileTheme.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        await widget.onRefreshBrand?.call();
                        await _loadState();
                      },
                      child: Row(
                        children: [
                          BrandAvatar(
                            brand: widget.brand,
                            api: widget.api,
                            size: 32,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.brand.assistantName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: MobileTheme.text,
                                  ),
                                ),
                                Text(
                                  isRunning
                                      ? (st?.statusDetail.isNotEmpty == true
                                          ? st!.statusDetail
                                          : '${widget.brand.name}正在思考…')
                                      : engLabel,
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
                        ],
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: widget.onOpenWebFallback,
                    style: FilledButton.styleFrom(
                      backgroundColor: MobileTheme.accent,
                      foregroundColor: MobileTheme.onAccent,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                    ),
                    child: const Text(
                      '📞 语音',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: widget.onOpenA2A,
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: widget.a2aUnreadCount > 0
                            ? MobileTheme.accentBg
                            : MobileTheme.bgCard,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: widget.a2aUnreadCount > 0
                              ? MobileTheme.accentBorder
                              : MobileTheme.border,
                        ),
                      ),
                      child: Text(
                        widget.a2aUnreadCount > 0
                            ? '✉️ ${widget.a2aUnreadCount}'
                            : '✉️',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 1:1 复刻 MobileApp.jsx 横向 m-quick-chips
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgCard,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: MobileTheme.border),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _selectedEngine,
                        isDense: true,
                        dropdownColor: MobileTheme.bgCard,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: MobileTheme.textSoft,
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'auto',
                            child: Text('自动 ($engLabel)'),
                          ),
                          const DropdownMenuItem(
                            value: 'agy',
                            child: Text('🐝 agy'),
                          ),
                          const DropdownMenuItem(
                            value: 'codex',
                            child: Text('⚡ Codex'),
                          ),
                          const DropdownMenuItem(
                            value: 'opencode',
                            child: Text('🧩 OpenCode'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) _switchEngine(v);
                        },
                      ),
                    ),
                  ),
                  _QuickChip(
                    label: '✨ 巡检简报',
                    disabled: isRunning,
                    onTap: _runBriefing,
                  ),
                  _QuickChip(
                    label: '📂 查未托管',
                    disabled: isRunning,
                    onTap: () => _send(
                      quickPrompt:
                          '看看我还有哪些未托管的 agy / Codex / OpenCode session',
                    ),
                  ),
                  _QuickChip(
                    label: '🔔 谁在等我',
                    disabled: isRunning,
                    onTap: () => _send(
                      quickPrompt: '现在哪些会话在等我回复？给我排个优先级',
                    ),
                  ),
                  if (widget.onOpenStyleMirror != null)
                    _QuickChip(
                      label: '🧠 镜像',
                      onTap: widget.onOpenStyleMirror!,
                    ),
                  _QuickChip(
                    label: '🧹 清空',
                    onTap: _confirmClear,
                  ),
                ],
              ),
            ),

            // 倒序防白屏消息列表
            Expanded(
              child: _loading
                  ? Center(
                      child:
                          CircularProgressIndicator(color: MobileTheme.accent),
                    )
                  : _error != null && messages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style:
                                      TextStyle(color: MobileTheme.coral),
                                ),
                                const SizedBox(height: 12),
                                FilledButton(
                                  onPressed: () =>
                                      _loadState(scrollToBottom: true),
                                  child: const Text('重试加载'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : messages.isEmpty
                          ? Center(
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 28),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    BrandAvatar(
                                      brand: widget.brand,
                                      api: widget.api,
                                      size: 52,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      '嗨，我是${widget.brand.assistantName}。平时可以随便找我聊天、发图或语音；想查或管后台的 agy / Codex / OpenCode 会话时，直接开口吩咐就行。',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: MobileTheme.textMuted,
                                        fontSize: 13.5,
                                        height: 1.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: _scrollCtrl,
                              reverse: true,
                              padding:
                                  const EdgeInsets.fromLTRB(10, 8, 10, 12),
                              itemCount: messages.length,
                              itemBuilder: (_, idx) => ChatMessageBubble(
                                message: messages[messages.length - 1 - idx],
                                api: widget.api,
                                assistantLabel: widget.brand.assistantName,
                              ),
                            ),
            ),

            // 底部输入栏
            Container(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
              decoration: BoxDecoration(
                color: MobileTheme.bgElev,
                border: Border(top: BorderSide(color: MobileTheme.border)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_recordingVoice || _transcribingVoice)
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _recordingVoice
                            ? MobileTheme.coralBg
                            : MobileTheme.accentBg,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: _recordingVoice
                              ? MobileTheme.coralBorder
                              : MobileTheme.accentBorder,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _recordingVoice
                                ? Icons.mic_rounded
                                : Icons.graphic_eq_rounded,
                            size: 15,
                            color: _recordingVoice
                                ? MobileTheme.coral
                                : MobileTheme.accent,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _recordingVoice
                                  ? '正在录音… 再点麦克风转文字或直传原声'
                                  : '正在处理语音…',
                              style: TextStyle(
                                fontSize: 12,
                                color: MobileTheme.text,
                              ),
                            ),
                          ),
                          if (_recordingVoice)
                            TextButton(
                              onPressed: () {
                                AudioRecorderService.cancelRecording();
                                setState(() => _recordingVoice = false);
                              },
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text('取消'),
                            ),
                        ],
                      ),
                    ),
                  if (_pendingImages.isNotEmpty)
                    SizedBox(
                      height: 58,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(bottom: 6),
                        itemCount: _pendingImages.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 6),
                        itemBuilder: (_, idx) {
                          final img = _pendingImages[idx];
                          return Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.memory(
                                  img.bytes,
                                  width: 52,
                                  height: 52,
                                  cacheWidth: 162,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                top: -3,
                                right: -3,
                                child: GestureDetector(
                                  onTap: () => setState(
                                    () => _pendingImages.removeAt(idx),
                                  ),
                                  child: Container(
                                    decoration: const BoxDecoration(
                                      color: Colors.black87,
                                      shape: BoxShape.circle,
                                    ),
                                    padding: const EdgeInsets.all(2),
                                    child: const Icon(
                                      Icons.close_rounded,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      InkWell(
                        onTap: _sending ? null : _showMediaPicker,
                        borderRadius: BorderRadius.circular(9),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: MobileTheme.bgCard,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: MobileTheme.border),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.attach_file_rounded,
                            size: 19,
                            color: MobileTheme.textSoft,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: (_sending || _transcribingVoice)
                            ? null
                            : _toggleVoiceRecording,
                        borderRadius: BorderRadius.circular(9),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: _recordingVoice
                                ? MobileTheme.coralBg
                                : MobileTheme.bgCard,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: _recordingVoice
                                  ? MobileTheme.coralBorder
                                  : MobileTheme.border,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            _recordingVoice
                                ? Icons.stop_circle_rounded
                                : Icons.mic_none_rounded,
                            size: 19,
                            color: _recordingVoice
                                ? MobileTheme.coral
                                : MobileTheme.textSoft,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _inputCtrl,
                          minLines: 1,
                          maxLines: 5,
                          style: TextStyle(
                            fontSize: 14,
                            color: MobileTheme.text,
                          ),
                          decoration: InputDecoration(
                            hintText: '闲聊、传图或直接吩咐…',
                            hintStyle: TextStyle(
                              fontSize: 13,
                              color: MobileTheme.textMuted,
                            ),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 9,
                            ),
                            filled: true,
                            fillColor: MobileTheme.bgSubtle,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide:
                                  BorderSide(color: MobileTheme.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide:
                                  BorderSide(color: MobileTheme.border),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide:
                                  BorderSide(color: MobileTheme.accent),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      if (isRunning)
                        FilledButton(
                          onPressed: _cancel,
                          style: FilledButton.styleFrom(
                            backgroundColor: MobileTheme.coral,
                            foregroundColor: Colors.white,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                          ),
                          child: const Text('⏹'),
                        )
                      else
                        FilledButton(
                          onPressed: _sending ? null : () => _send(),
                          style: FilledButton.styleFrom(
                            backgroundColor: MobileTheme.accent,
                            foregroundColor: MobileTheme.onAccent,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                          child: Text(
                            _sending ? '…' : '发送',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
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

class _QuickChip extends StatelessWidget {
  const _QuickChip({
    required this.label,
    required this.onTap,
    this.disabled = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: MobileTheme.bgCard,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: MobileTheme.border),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              color: disabled ? MobileTheme.textMuted : MobileTheme.textSoft,
            ),
          ),
        ),
      ),
    );
  }
}
