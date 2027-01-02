import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/audio_recorder_service.dart';
import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/swarm_api_client.dart';
import '../core/system_bridge_service.dart';
import '../models/swarm_models.dart';
import '../models/v170_models.dart';
import '../widgets/apple_badge.dart';
import '../widgets/ask_question_card.dart';
import '../widgets/brand_avatar.dart';
import '../widgets/markdown_bubble.dart';
import '../widgets/top_toast.dart';
import 'voice_call_page.dart';

class _PendingAssistantImage {
  const _PendingAssistantImage({
    required this.name,
    required this.mimeType,
    this.bytes,
    this.tempFilePath,
    this.size = 0,
  });

  final String name;
  final String mimeType;
  final Uint8List? bytes;
  final String? tempFilePath;
  final int size;

  bool get isImage => mimeType.toLowerCase().startsWith('image/');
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
    this.onOpenVoiceCall,
    this.storage,
    this.incomingShareNotifier,
    this.isActive = true,
    this.snapshot,
    this.onOpenRoutines,
    this.onOpenKnowledgeMemory,
    this.activeRoutinesCount,
    this.routinesPausedAll = false,
    this.onOpenStyleMirror,
    this.onRefreshBrand,
  });

  final SwarmApiClient api;
  final BrandInfo brand;
  final int a2aUnreadCount;
  final VoidCallback onOpenA2A;
  final VoidCallback onOpenWebFallback;
  final Future<VoiceCallResult?> Function()? onOpenVoiceCall;
  final NodeStorage? storage;
  final ValueNotifier<SharedPayload?>? incomingShareNotifier;
  final bool isActive;
  final DashboardSnapshot? snapshot;
  final VoidCallback? onOpenRoutines;
  final VoidCallback? onOpenKnowledgeMemory;
  final int? activeRoutinesCount;
  final bool routinesPausedAll;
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
  bool _showScrollToBottom = false;
  String? _error;
  Timer? _pollTimer;
  int _pollIntervalMs = 0;
  bool _fetchingState = false;
  final List<_PendingAssistantImage> _pendingImages = <_PendingAssistantImage>[];
  Timer? _draftDebounce;
  bool _restoringDraft = false;
  bool _slimming = false;
  final Set<String> _steeringQueueIds = <String>{};
  String? _dismissedAskMsgId;
  bool _draftDirty = false;
  List<WatcherItem> _watchers = const <WatcherItem>[];
  final Set<String> _cancellingWatcherIds = <String>{};
  DateTime? _lastWatchersFetchAt;
  double? _uploadProgress;
  String _uploadFileName = '';
  bool _cancelUploadRequested = false;

  static const String _draftKey = 'assistant_main';

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScrollChanged);
    _inputCtrl.addListener(_onDraftTextChanged);
    widget.incomingShareNotifier?.addListener(_onIncomingShareChanged);
    _restoreDraft();
    _onIncomingShareChanged();
    _loadState(scrollToBottom: true);
    unawaited(_loadWatchers(force: true));
  }

  Future<void> _loadWatchers({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _lastWatchersFetchAt != null &&
        now.difference(_lastWatchersFetchAt!) < const Duration(seconds: 8)) {
      return;
    }
    _lastWatchersFetchAt = now;
    try {
      final list = await widget.api.fetchWatchers(includeDone: false);
      if (!mounted) return;
      setState(() => _watchers = list);
    } catch (_) {}
  }

  Future<void> _cancelWatcher(WatcherItem w) async {
    if (_cancellingWatcherIds.contains(w.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _cancellingWatcherIds.add(w.id));
    try {
      await widget.api.cancelWatcher(w.id);
      if (!mounted) return;
      setState(() {
        _watchers = _watchers.where((x) => x.id != w.id).toList();
        _cancellingWatcherIds.remove(w.id);
      });
      _showSnack('已取消盯盘监听「${w.displaySource}」');
    } catch (e) {
      if (!mounted) return;
      setState(() => _cancellingWatcherIds.remove(w.id));
      _showSnack('取消监听失败：$e', isError: true);
    }
  }

  Future<void> _openCreateWatcherSheet() async {
    final sessions = (widget.snapshot?.items ?? const <ManagedWorkItem>[])
        .where((i) => !i.isManual && !i.isHibernated)
        .toList();
    if (sessions.isEmpty) {
      _showSnack('当前没有活跃中的工作会话可盯盘');
      return;
    }
    var sourceId = sessions.first.workId;
    var mode = 'assistant'; // assistant | notify | forward
    var targetId = sessions.length > 1 ? sessions[1].workId : '';
    final promptCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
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
                      '新建任务完成监听（盯盘）',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: MobileTheme.text,
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: sourceId,
                      decoration: const InputDecoration(
                        labelText: '监听哪个活跃会话',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: sessions
                          .map(
                            (s) => DropdownMenuItem<String>(
                              value: s.workId,
                              child: Text(
                                '${s.title} (${s.stateLabel})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (v) {
                        if (v != null) setModalState(() => sourceId = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('跑完唤醒助理',
                              style: TextStyle(fontSize: 12)),
                          selected: mode == 'assistant',
                          onSelected: (_) =>
                              setModalState(() => mode = 'assistant'),
                        ),
                        ChoiceChip(
                          label: const Text('仅完成提醒',
                              style: TextStyle(fontSize: 12)),
                          selected: mode == 'notify',
                          onSelected: (_) =>
                              setModalState(() => mode = 'notify'),
                        ),
                        if (sessions.length > 1)
                          ChoiceChip(
                            label: const Text('跑完转交其他会话',
                                style: TextStyle(fontSize: 12)),
                            selected: mode == 'forward',
                            onSelected: (_) =>
                                setModalState(() => mode = 'forward'),
                          ),
                      ],
                    ),
                    if (mode == 'forward' && sessions.length > 1) ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: sessions.any((s) => s.workId == targetId)
                            ? targetId
                            : sessions
                                .firstWhere((s) => s.workId != sourceId,
                                    orElse: () => sessions.first)
                                .workId,
                        decoration: const InputDecoration(
                          labelText: '触发后转交的目标会话',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: sessions
                            .where((s) => s.workId != sourceId)
                            .map(
                              (s) => DropdownMenuItem<String>(
                                value: s.workId,
                                child: Text(
                                  s.title,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: (v) {
                          if (v != null) setModalState(() => targetId = v);
                        },
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: mode == 'notify' ? noteCtrl : promptCtrl,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: mode == 'notify'
                            ? '备注（可选）'
                            : '完成后要执行的指令（可选，转交会话时必填）',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () async {
                        if (mode == 'forward' &&
                            promptCtrl.text.trim().isEmpty) {
                          TopToast.show(ctx, '转交其他会话时请填写触发指令',
                              isError: true);
                          return;
                        }
                        try {
                          await widget.api.createWatcher(
                            sourceWorkId: sourceId,
                            targetWorkId: mode == 'forward' ? targetId : '',
                            notifyAssistant: mode == 'assistant',
                            prompt: promptCtrl.text.trim(),
                            note: noteCtrl.text.trim(),
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop(true);
                        } catch (e) {
                          if (ctx.mounted) {
                            TopToast.show(ctx, '创建失败：$e', isError: true);
                          }
                        }
                      },
                      child: const Text('开始盯盘'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    promptCtrl.dispose();
    noteCtrl.dispose();
    if (created == true && mounted) {
      _showSnack('已添加任务完成监听');
      await _loadWatchers(force: true);
    }
  }

  void _onDraftTextChanged() {
    if (_restoringDraft) return;
    _draftDirty = true;
    final text = _inputCtrl.text;
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 350), () {
      _draftDirty = false;
      unawaited(widget.storage?.saveDraft(widget.api.node.id, _draftKey, text));
    });
  }

  void _clearDraftImmediately() {
    _draftDebounce?.cancel();
    _draftDirty = false;
    unawaited(widget.storage?.saveDraft(widget.api.node.id, _draftKey, ''));
  }

  Future<void> _restoreDraft() async {
    final saved = await widget.storage?.getDraft(widget.api.node.id, _draftKey) ?? '';
    if (!mounted || saved.trim().isEmpty || _inputCtrl.text.isNotEmpty) return;
    _restoringDraft = true;
    _inputCtrl.text = saved;
    _inputCtrl.selection = TextSelection.fromPosition(
      TextPosition(offset: _inputCtrl.text.length),
    );
    _restoringDraft = false;
  }

  void _onIncomingShareChanged() {
    final notifier = widget.incomingShareNotifier;
    final shared = notifier?.value;
    if (shared == null || !shared.hasContent) return;
    notifier!.value = null;
    unawaited(_applySharedPayload(shared));
  }

  Future<void> _applySharedPayload(SharedPayload shared) async {
    final incomingText = shared.combinedText;
    if (incomingText.isNotEmpty) {
      final cur = _inputCtrl.text.trim();
      _inputCtrl.text = cur.isEmpty ? incomingText : '$cur\n\n$incomingText';
      _inputCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _inputCtrl.text.length),
      );
    }
    if (shared.hasImage) {
      try {
        final file = File(shared.imagePath);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty && mounted) {
            setState(() {
              _pendingImages.add(
                _PendingAssistantImage(
                  name: shared.imageName.isNotEmpty
                      ? shared.imageName
                      : 'shared_image.jpg',
                  mimeType: shared.mimeType.isNotEmpty
                      ? shared.mimeType
                      : 'image/jpeg',
                  bytes: bytes,
                ),
              );
            });
          }
        }
      } catch (_) {}
    }
    if (mounted) {
      _showSnack('已带入分享内容，可直接补充问题后发给${widget.brand.assistantName}');
    }
  }

  void _onScrollChanged() {
    if (!_scrollCtrl.hasClients) return;
    final show = _scrollCtrl.offset > 240;
    if (show != _showScrollToBottom && mounted) {
      setState(() => _showScrollToBottom = show);
    }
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
    _showSnack('已引用到输入框');
  }

  Future<void> _showEnginePickerSheet(String currentResolvedLabel) async {
    HapticFeedback.selectionClick();
    final dynEngines =
        widget.snapshot?.assistantEngines() ?? const <EngineRegistryEntry>[];
    final options = <(String, String, String)>[
      ('auto', '自动 ($currentResolvedLabel)', '跟随节点默认推荐引擎'),
      if (dynEngines.isNotEmpty)
        for (final e in dynEngines)
          (
            e.id,
            '${switch (e.id) {
              'agy' => '🐝 ',
              'codex' => '⚡ ',
              'opencode' => '🧩 ',
              'claude' => '💻 ',
              'gemini' => '✨ ',
              'qwen' => '🌐 ',
              _ => '🔌 ',
            }}${e.name}',
            e.descZh.isNotEmpty ? e.descZh : '${e.name} 对话引擎',
          )
      else ...const [
        ('agy', '🐝 agy', 'Antigravity 托管助理引擎'),
        ('codex', '⚡ Codex', 'OpenAI Codex 引擎'),
        ('opencode', '🧩 OpenCode', 'OpenCode 多模型引擎'),
      ],
    ];
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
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
                '选择${widget.brand.assistantName}对话引擎',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: MobileTheme.bgCard,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(15),
                  side: BorderSide(
                    color: MobileTheme.border.withValues(alpha: 0.7),
                    width: 0.8,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < options.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 0.6,
                          indent: 14,
                          color: MobileTheme.border,
                        ),
                      ListTile(
                        dense: true,
                        title: Text(
                          options[i].$2,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: MobileTheme.text,
                          ),
                        ),
                        subtitle: Text(
                          options[i].$3,
                          style: TextStyle(
                            fontSize: 12,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                        trailing: _selectedEngine == options[i].$1
                            ? Icon(
                                Icons.check_circle_rounded,
                                size: 20,
                                color: MobileTheme.accent,
                              )
                            : null,
                        onTap: () => Navigator.of(ctx).pop(options[i].$1),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && picked != _selectedEngine) {
      await _switchEngine(picked);
    }
  }

  @override
  void dispose() {
    _draftDebounce?.cancel();
    if (_draftDirty) {
      unawaited(
        widget.storage?.saveDraft(widget.api.node.id, _draftKey, _inputCtrl.text),
      );
    }
    widget.incomingShareNotifier?.removeListener(_onIncomingShareChanged);
    if (_recordingVoice) {
      AudioRecorderService.cancelRecording();
    }
    _pollTimer?.cancel();
    _inputCtrl.removeListener(_onDraftTextChanged);
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadState({
    bool scrollToBottom = false,
    bool forceFull = false,
  }) async {
    if (_fetchingState) return;
    _fetchingState = true;
    try {
      final prev = _state;
      final useStreamOnly = !forceFull &&
          prev != null &&
          prev.running &&
          prev.messages.isNotEmpty;

      var next = await widget.api.fetchAssistantStateConditional(
        streamOnly: useStreamOnly,
        force: forceFull,
      );
      if (!mounted) return;
      if (next == null) {
        return;
      }

      if (useStreamOnly) {
        final msgsChanged = next.messageCount != prev.messageCount ||
            (next.lastMessageId.isNotEmpty &&
                next.lastMessageId != prev.lastMessageId) ||
            !next.running;
        if (msgsChanged) {
          final full = await widget.api.fetchAssistantStateConditional(
            streamOnly: false,
            force: true,
          );
          if (!mounted) return;
          next = full ?? prev.mergeStreamOnly(next);
        } else {
          next = prev.mergeStreamOnly(next);
        }
      }

      final prevLen = prev?.messages.length ?? 0;
      setState(() {
        _state = next;
        if (next!.engine.isNotEmpty) {
          _selectedEngine = next.engine;
        }
        _loading = false;
        _error = null;
      });
      if (widget.isActive) {
        unawaited(_loadWatchers(force: false));
      }
      _syncPolling(next.running);
      if (scrollToBottom || next.messages.length > prevLen || next.running) {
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

  @override
  void didUpdateWidget(covariant AssistantTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) {
      final running = _state?.running ?? false;
      _syncPolling(running);
      if (widget.isActive) {
        _loadState();
      }
    }
  }

  void _syncPolling(bool running) {
    if (!running) {
      _pollTimer?.cancel();
      _pollTimer = null;
      _pollIntervalMs = 0;
      return;
    }
    // 当前标签可见时 900ms 流畅刷新，切到其他标签时自动降频至 4500ms 省电省流量
    final targetMs = widget.isActive ? 900 : 4500;
    if (_pollTimer != null && _pollIntervalMs == targetMs) return;
    _pollTimer?.cancel();
    _pollIntervalMs = targetMs;
    _pollTimer = Timer.periodic(
      Duration(milliseconds: targetMs),
      (_) => _loadState(),
    );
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
            ListTile(
              leading: Icon(
                Icons.insert_drive_file_outlined,
                color: MobileTheme.accent,
              ),
              title: const Text('选择手机文件（PDF / 文档 / 代码 / 压缩包）'),
              subtitle: Text(
                '单文件上限 50 MB，超 2 MB 自动走分片上传',
                style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                _pickAnyDocument();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAnyDocument() async {
    try {
      final doc = await SystemBridgeService.pickDocumentFile();
      if (doc == null || !mounted) return;
      Uint8List? previewBytes;
      if (doc.isImage && doc.size <= 4 * 1024 * 1024) {
        try {
          previewBytes = await File(doc.path).readAsBytes();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _pendingImages.add(
          _PendingAssistantImage(
            name: doc.name,
            mimeType: doc.mimeType,
            bytes: previewBytes,
            tempFilePath: doc.path,
            size: doc.size,
          ),
        );
      });
    } catch (e) {
      _showSnack('选取文件失败：$e', isError: true);
    }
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
      final tempPathsToClean = <String>[];
      _cancelUploadRequested = false;
      if (quickPrompt == null && _pendingImages.isNotEmpty) {
        for (final asset in _pendingImages) {
          if (_cancelUploadRequested) {
            throw const SwarmApiException('已取消上传');
          }
          final bytes = asset.bytes ??
              (asset.tempFilePath != null
                  ? await File(asset.tempFilePath!).readAsBytes()
                  : Uint8List(0));
          if (bytes.isEmpty) continue;
          if (mounted) {
            setState(() {
              _uploadFileName = asset.name;
              _uploadProgress = 0.05;
            });
          }
          final att = await widget.api.uploadFileSmart(
            bytes: bytes,
            fileName: asset.name,
            mimeType: asset.mimeType,
            forAssistant: true,
            onProgress: (p) {
              if (mounted) setState(() => _uploadProgress = p);
            },
            isCancelled: () => _cancelUploadRequested,
          );
          if (asset.tempFilePath != null) {
            tempPathsToClean.add(asset.tempFilePath!);
          }
          attachments.add(att);
        }
      }

      final nextState = await widget.api.sendAssistantMessage(
        message: text,
        attachments: attachments,
      );
      for (final tp in tempPathsToClean) {
        unawaited(SystemBridgeService.deleteTempFile(tp));
      }
      if (!mounted) return;
      if (quickPrompt == null) {
        _inputCtrl.clear();
        _clearDraftImmediately();
        _pendingImages.clear();
      }
      setState(() {
        _sending = false;
        _uploadProgress = null;
        _uploadFileName = '';
        _state = nextState;
      });
      _syncPolling(nextState.running);
      _scrollToBottomSoon();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _uploadProgress = null;
        _uploadFileName = '';
      });
      _showSnack('发送失败：$e', isError: true);
    }
  }

  Future<void> _openNativeVoiceCall() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final VoiceCallResult? res;
    if (widget.onOpenVoiceCall != null) {
      res = await widget.onOpenVoiceCall!();
    } else {
      res = await Navigator.of(context).push<VoiceCallResult>(
        MaterialPageRoute<VoiceCallResult>(
          builder: (_) => VoiceCallPage(
            api: widget.api,
            brand: widget.brand,
          ),
        ),
      );
    }
    if (!mounted || res == null || !res.hadTurns) return;
    if (res.summarizing) {
      _showSnack('通话已结束，正在生成一段话小结…');
    }
    unawaited(_loadState(scrollToBottom: true));
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (mounted) unawaited(_loadState(scrollToBottom: false));
    });
  }

  Future<void> _slimContext() async {
    if (_slimming) return;
    HapticFeedback.selectionClick();
    setState(() => _slimming = true);
    try {
      final next = await widget.api.slimAssistantContext();
      if (!mounted) return;
      setState(() {
        _state = next;
        _slimming = false;
      });
      _showSnack('已安排上下文压缩，下一轮起将使用精简摘要续聊');
    } catch (e) {
      if (mounted) setState(() => _slimming = false);
      _showSnack('压缩失败：$e', isError: true);
    }
  }

  Future<void> _submitPendingAsk(
    PendingAskQuestion pending,
    AskQuestionSubmission sub,
  ) async {
    try {
      final next = await widget.api.answerAssistantQuestion(
        text: sub.text,
        answers: sub.answers,
        messageId: pending.messageId,
      );
      if (!mounted) return;
      setState(() {
        _state = next;
        _dismissedAskMsgId = null;
      });
      _syncPolling(next.running);
      _scrollToBottomSoon();
    } catch (e) {
      _showSnack('提交选择失败：$e', isError: true);
    }
  }

  Future<void> _dismissPendingAsk(PendingAskQuestion pending) async {
    setState(() => _dismissedAskMsgId = pending.messageId);
    try {
      final next = await widget.api.answerAssistantQuestion(
        text: '',
        messageId: pending.messageId,
        cancel: true,
      );
      if (mounted) setState(() => _state = next);
    } catch (_) {}
  }

  Future<void> _steerQueuedMessage(String queueId) async {
    if (_steeringQueueIds.contains(queueId)) return;
    HapticFeedback.lightImpact();
    setState(() => _steeringQueueIds.add(queueId));
    try {
      final next = await widget.api.steerAssistantQueuedMessage(queueId);
      if (!mounted) return;
      setState(() => _state = next);
      _syncPolling(next.running);
      _showSnack('已把该条消息插话进当前轮次');
    } catch (e) {
      _showSnack('插话失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _steeringQueueIds.remove(queueId));
    }
  }

  Future<void> _removeQueuedMessage(String queueId) async {
    try {
      final next = await widget.api.removeAssistantQueuedMessage(queueId);
      if (mounted) setState(() => _state = next);
    } catch (e) {
      _showSnack('移出排队失败：$e', isError: true);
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
    TopToast.show(context, msg, isError: isError);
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
            // Apple 风格精简顶栏
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              color: MobileTheme.bg,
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
                            size: 34,
                          ),
                          const SizedBox(width: 10),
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
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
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
                  FilledButton.icon(
                    onPressed: _openNativeVoiceCall,
                    icon: const Icon(Icons.call_rounded, size: 14),
                    label: const Text(
                      '语音',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: MobileTheme.accent,
                      foregroundColor: MobileTheme.onAccent,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                    ),
                  ),
                  const SizedBox(width: 7),
                  AppleMailboxButton(
                    unreadCount: widget.a2aUnreadCount,
                    cutoutColor: MobileTheme.bg,
                    onTap: widget.onOpenA2A,
                  ),
                ],
              ),
            ),

            // Apple 风格横向快捷胶囊栏（引擎切换改用 Apple 轻选单）
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                children: [
                  _QuickChip(
                    label: _selectedEngine == 'auto'
                        ? '自动 ($engLabel) ▾'
                        : '${switch (_selectedEngine) {
                            'agy' => '🐝 ',
                            'codex' => '⚡ ',
                            'opencode' => '🧩 ',
                            'claude' => '💻 ',
                            'gemini' => '✨ ',
                            'qwen' => '🌐 ',
                            _ => '🔌 ',
                          }}${widget.snapshot?.engineDisplayName(_selectedEngine) ?? EngineRegistryEntry.fallbackName(_selectedEngine)} ▾',
                    highlighted: true,
                    onTap: () => _showEnginePickerSheet(engLabel),
                  ),
                  if (widget.onOpenRoutines != null)
                    _QuickChip(
                      label: widget.routinesPausedAll
                          ? '⏰ 定时(暂停)'
                          : (widget.activeRoutinesCount != null &&
                                  widget.activeRoutinesCount! > 0
                              ? '⏰ 定时 (${widget.activeRoutinesCount})'
                              : '⏰ 定时'),
                      onTap: widget.onOpenRoutines!,
                    ),
                  if (widget.onOpenKnowledgeMemory != null)
                    _QuickChip(
                      label: '📚 记忆库',
                      onTap: widget.onOpenKnowledgeMemory!,
                    ),
                  _QuickChip(
                    label: '👁️ +盯盘',
                    onTap: _openCreateWatcherSheet,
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
                    label: _slimming
                        ? '压缩中…'
                        : (st?.slimPending == true ? '🗜 已预约压缩' : '🗜 压缩'),
                    disabled: _slimming || isRunning,
                    onTap: _slimContext,
                  ),
                  _QuickChip(
                    label: '🧹 清空',
                    onTap: _confirmClear,
                  ),
                ],
              ),
            ),

            // 活跃任务完成监听条（WatchersStrip）
            if (_watchers.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 2, 12, 4),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: MobileTheme.indigoBg,
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: MobileTheme.indigoBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < _watchers.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 8,
                          color: MobileTheme.indigoBorder.withValues(alpha: 0.5),
                        ),
                      Row(
                        children: [
                          Icon(
                            Icons.visibility_rounded,
                            size: 14,
                            color: MobileTheme.indigo,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '盯盘中：${_watchers[i].displaySource} · ${_watchers[i].actionSummary}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: MobileTheme.text,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: _cancellingWatcherIds.contains(_watchers[i].id)
                                ? null
                                : () => _cancelWatcher(_watchers[i]),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              child: Text(
                                _cancellingWatcherIds.contains(_watchers[i].id)
                                    ? '…'
                                    : '取消',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: MobileTheme.coral,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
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
                          : Stack(
                              children: [
                                GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTap: () => FocusManager.instance.primaryFocus
                                      ?.unfocus(),
                                  child: ListView.builder(
                                    controller: _scrollCtrl,
                                    reverse: true,
                                    addAutomaticKeepAlives: false,
                                    keyboardDismissBehavior:
                                        ScrollViewKeyboardDismissBehavior.onDrag,
                                    scrollCacheExtent:
                                        const ScrollCacheExtent.pixels(600),
                                    padding:
                                        const EdgeInsets.fromLTRB(12, 8, 12, 12),
                                    itemCount: messages.length,
                                    itemBuilder: (_, idx) {
                                      final m =
                                          messages[messages.length - 1 - idx];
                                      return ChatMessageBubble(
                                        key: ValueKey<String>(m.id),
                                        message: m,
                                        api: widget.api,
                                        assistantLabel:
                                            widget.brand.assistantName,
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
                                      shadowColor:
                                          Colors.black.withValues(alpha: 0.14),
                                      shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(999),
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

            // 交互式提问卡片（与桌面端 AskQuestionCard 1:1 对齐；
            // 注意：后端主动挂起 ask_question 时 running 仍为 true，需照常展示 st.pendingQuestion）
            Builder(
              builder: (_) {
                final pendingAsk = st?.pendingQuestion ??
                    extractPendingAskQuestions(messages, isRunning);
                if (pendingAsk == null ||
                    pendingAsk.messageId == _dismissedAskMsgId) {
                  return const SizedBox.shrink();
                }
                return AskQuestionCard(
                  keyId: pendingAsk.messageId,
                  questions: pendingAsk.questions,
                  onSubmit: (sub) => _submitPendingAsk(pendingAsk, sub),
                  onDismiss: () => _dismissPendingAsk(pendingAsk),
                );
              },
            ),

            // 排队消息条（支持「⚡ 插话」与「✕ 移出」）
            if (st != null && st.queuedMessages.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(10, 2, 10, 4),
                padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                decoration: BoxDecoration(
                  color: MobileTheme.accentBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: MobileTheme.accentBorder),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '排队中（${st.queuedMessages.length} 条，当前回复完自动顺延）',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.accent,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (var i = 0; i < st.queuedMessages.length; i++) ...[
                      if (i > 0) const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${i + 1}. ${st.queuedMessages[i].content.isNotEmpty ? st.queuedMessages[i].content : "[${st.queuedMessages[i].attachmentCount} 附件]"}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: MobileTheme.text,
                              ),
                            ),
                          ),
                          if (isRunning)
                            TextButton.icon(
                              onPressed: _steeringQueueIds
                                      .contains(st.queuedMessages[i].id)
                                  ? null
                                  : () => _steerQueuedMessage(
                                        st.queuedMessages[i].id,
                                      ),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                              ),
                              icon: Icon(
                                Icons.bolt_rounded,
                                size: 14,
                                color: MobileTheme.accent,
                              ),
                              label: Text(
                                _steeringQueueIds
                                        .contains(st.queuedMessages[i].id)
                                    ? '插话中'
                                    : '插话',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: MobileTheme.accent,
                                ),
                              ),
                            ),
                          InkWell(
                            onTap: () =>
                                _removeQueuedMessage(st.queuedMessages[i].id),
                            borderRadius: BorderRadius.circular(999),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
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
                  if (_uploadProgress != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: MobileTheme.accentBg,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: MobileTheme.accentBorder),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '上传中（${(_uploadProgress! * 100).round()}%）：$_uploadFileName',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: MobileTheme.accent,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                LinearProgressIndicator(
                                  value: _uploadProgress,
                                  minHeight: 3.5,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () =>
                                setState(() => _cancelUploadRequested = true),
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
                          final asset = _pendingImages[idx];
                          return Stack(
                            children: [
                              if (asset.isImage && asset.bytes != null)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    asset.bytes!,
                                    width: 52,
                                    height: 52,
                                    cacheWidth: 162,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              else
                                Container(
                                  height: 52,
                                  constraints:
                                      const BoxConstraints(maxWidth: 160),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: MobileTheme.bgCard,
                                    borderRadius: BorderRadius.circular(9),
                                    border:
                                        Border.all(color: MobileTheme.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.insert_drive_file_outlined,
                                        size: 17,
                                        color: MobileTheme.accent,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          asset.name,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: MobileTheme.text,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              Positioned(
                                top: -3,
                                right: -3,
                                child: GestureDetector(
                                  onTap: () {
                                    final removed = _pendingImages[idx];
                                    setState(
                                      () => _pendingImages.removeAt(idx),
                                    );
                                    if (removed.tempFilePath != null) {
                                      unawaited(
                                        SystemBridgeService.deleteTempFile(
                                          removed.tempFilePath!,
                                        ),
                                      );
                                    }
                                  },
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
                            hintText: isRunning ? '处理中，发送将加入排队…' : '发消息…',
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
                      const SizedBox(width: 6),
                      if (isRunning) ...[
                        FilledButton(
                          onPressed: _cancel,
                          style: FilledButton.styleFrom(
                            backgroundColor: MobileTheme.coral,
                            foregroundColor: Colors.white,
                            visualDensity: VisualDensity.compact,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 10,
                            ),
                          ),
                          child: const Text('⏹'),
                        ),
                        const SizedBox(width: 4),
                      ],
                      FilledButton(
                        onPressed: _sending ? null : () => _send(),
                        style: FilledButton.styleFrom(
                          backgroundColor: MobileTheme.accent,
                          foregroundColor: MobileTheme.onAccent,
                          visualDensity: VisualDensity.compact,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 10,
                          ),
                        ),
                        child: Text(
                          _sending
                              ? '…'
                              : (isRunning ? '排队' : '发送'),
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
    this.highlighted = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool disabled;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 4),
          decoration: BoxDecoration(
            color: highlighted ? MobileTheme.accentBg : MobileTheme.bgCard,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: highlighted
                  ? MobileTheme.accentBorder
                  : MobileTheme.border.withValues(alpha: 0.7),
              width: 0.8,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
              color: disabled
                  ? MobileTheme.textMuted
                  : (highlighted ? MobileTheme.accent : MobileTheme.textSoft),
            ),
          ),
        ),
      ),
    );
  }
}
