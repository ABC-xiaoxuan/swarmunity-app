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
import '../models/collab_models.dart';
import '../models/swarm_models.dart';
import '../models/v170_models.dart';
import '../widgets/ask_question_card.dart';
import '../widgets/codex_goal_bar.dart';
import '../widgets/markdown_bubble.dart';
import '../widgets/model_picker_sheet.dart';
import '../widgets/prediction_bar.dart';
import '../widgets/status_pulse_badge.dart';
import '../widgets/top_toast.dart';
import 'collab_room_page.dart';
import 'file_viewer_page.dart';

class _PendingUploadImage {
  const _PendingUploadImage({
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

/// 1:1 复刻 `MobileApp.jsx` 的全屏会话详情页：
/// 48px 精简顶栏 + 可折叠备忘条 + 权限审批条 + 倒序防白屏消息流 +
/// AI 预测回复条 + 排队/草稿条 + 内联选项面板(⚙) + 双栏会话管理抽屉(⋯)。
class SessionDetailPage extends StatefulWidget {
  const SessionDetailPage({
    super.key,
    required this.workId,
    required this.initialItem,
    required this.api,
    required this.snapshotStream,
    required this.getLatestSnapshot,
    this.storage,
    this.onDraftChanged,
    this.initialSharedPayload,
    this.initialPrediction,
    this.enablePredictions = true,
    this.onPredictionsUpdated,
    this.initialCollabInfo,
    this.onCollabUpdated,
    this.onOpenSessionById,
  });

  final String workId;
  final ManagedWorkItem? initialItem;
  final SwarmApiClient api;
  final Stream<DashboardSnapshot> snapshotStream;
  final DashboardSnapshot? Function() getLatestSnapshot;
  final NodeStorage? storage;
  final void Function(String workId, String draftText)? onDraftChanged;
  final SharedPayload? initialSharedPayload;
  final SessionPrediction? initialPrediction;
  final bool enablePredictions;
  final void Function(Map<String, SessionPrediction> predictions)?
      onPredictionsUpdated;
  final CollabSessionInfo? initialCollabInfo;
  final ValueChanged<CollabSessionInfo?>? onCollabUpdated;
  final void Function(String workId)? onOpenSessionById;

  @override
  State<SessionDetailPage> createState() => _SessionDetailPageState();
}

class _SessionDetailPageState extends State<SessionDetailPage> {
  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _inputCtrl = TextEditingController();
  final TextEditingController _searchCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  StreamSubscription<DashboardSnapshot>? _snapSub;
  ManagedWorkItem? _item;
  CollabSessionInfo? _collabInfo;
  List<ChatMessage> _messages = <ChatMessage>[];
  SessionPrediction? _prediction;
  bool _loading = true;
  bool _loadingOlder = false;
  bool _hasMore = false;
  bool _sending = false;
  bool _resolvingPerm = false;
  bool _showScrollToBottom = false;
  bool _recapOpen = false;
  bool _showOptPopover = false;
  bool _searchOpen = false;
  String _searchQuery = '';
  bool _predictionDismissed = false;
  bool _refreshingPred = false;
  String? _pickedPredictionText;
  String? _dismissedAskMsgId;
  bool _recordingVoice = false;
  bool _transcribingVoice = false;
  String? _loadError;
  int _lastKnownMsgCount = -1;
  bool _wasRunning = false;
  final List<_PendingUploadImage> _pendingImages = <_PendingUploadImage>[];
  final ValueNotifier<ChatMessage?> _streamingNotifier =
      ValueNotifier<ChatMessage?>(null);
  Timer? _draftDebounce;
  bool _restoringDraft = false;
  bool _draftDirty = false;
  final Set<String> _steeringIdeaIds = <String>{};
  bool _forking = false;
  double? _uploadProgress;
  String _uploadFileName = '';
  bool _cancelUploadRequested = false;

  String get _draftKey => 'work_${widget.workId}';

  @override
  void initState() {
    super.initState();
    _item = widget.initialItem ??
        widget.getLatestSnapshot()?.findItem(widget.workId);
    _collabInfo = widget.initialCollabInfo;
    _streamingNotifier.value = _item?.worker?.streamingMessage;
    _prediction = widget.enablePredictions ? widget.initialPrediction : null;
    _lastKnownMsgCount = _item?.messageCount ?? -1;
    _wasRunning = _item?.isRunning ?? false;

    _scrollCtrl.addListener(_onScrollChanged);
    _inputCtrl.addListener(_onDraftTextChanged);
    _snapSub = widget.snapshotStream.listen(_onSnapshotUpdate);
    _restoreDraftAndShare();
    _fetchMessages(limit: 80, scrollToBottom: true);
    if (widget.enablePredictions) {
      _loadPrediction();
    }
  }

  @override
  void dispose() {
    _draftDebounce?.cancel();
    if (_draftDirty) {
      final finalText = _inputCtrl.text;
      unawaited(widget.storage?.saveDraft(widget.api.node.id, _draftKey, finalText));
      widget.onDraftChanged?.call(widget.workId, finalText);
    }
    if (_recordingVoice) {
      AudioRecorderService.cancelRecording();
    }
    _snapSub?.cancel();
    _streamingNotifier.dispose();
    _inputCtrl.removeListener(_onDraftTextChanged);
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onDraftTextChanged() {
    if (_restoringDraft) return;
    _draftDirty = true;
    final text = _inputCtrl.text;
    widget.onDraftChanged?.call(widget.workId, text);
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
    widget.onDraftChanged?.call(widget.workId, '');
  }

  Future<void> _restoreDraftAndShare() async {
    final saved = await widget.storage?.getDraft(widget.api.node.id, _draftKey) ?? '';
    final shared = widget.initialSharedPayload;
    if (!mounted) return;

    if (saved.trim().isNotEmpty && _inputCtrl.text.isEmpty) {
      _restoringDraft = true;
      _inputCtrl.text = saved;
      _inputCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _inputCtrl.text.length),
      );
      _restoringDraft = false;
    }

    if (shared != null && shared.hasContent) {
      await _applySharedPayload(shared);
    }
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
                _PendingUploadImage(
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
      _showSnack('已带入分享内容，可直接补充指令后发送');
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

  Future<void> _loadPrediction() async {
    final map = await widget.api.fetchPredictions();
    if (!mounted) return;
    if (map.isNotEmpty) {
      widget.onPredictionsUpdated?.call(map);
    }
    final p = map[widget.workId];
    if (p != null) {
      setState(() {
        _prediction = p;
        if (p.isActionable) _predictionDismissed = false;
      });
    }
  }

  Future<void> _refreshPrediction() async {
    if (_refreshingPred) return;
    setState(() {
      _refreshingPred = true;
      _predictionDismissed = false;
    });
    try {
      final map = await widget.api.refreshPrediction(widget.workId);
      if (mounted && map.isNotEmpty) {
        widget.onPredictionsUpdated?.call(map);
        final p = map[widget.workId];
        if (p != null) {
          setState(() => _prediction = p);
        }
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await _loadPrediction();
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _refreshingPred = false);
    }
  }

  void _reportPredictionFeedback({
    required String outcome,
    String? chosenText,
    String? actualUserText,
  }) {
    final cur = _prediction;
    if (cur != null) {
      setState(() {
        _prediction = cur.copyWith(
          status: outcome == 'dismissed' ? 'dismissed' : 'used',
        );
        _predictionDismissed = true;
      });
    }
    widget.api
        .submitStyleFeedback(
          widget.workId,
          outcome: outcome,
          chosenText: chosenText,
          actualUserText: actualUserText,
          title: _item?.title,
          project: _item?.project,
        )
        .then((map) {
          if (mounted && map.isNotEmpty) {
            widget.onPredictionsUpdated?.call(map);
          }
        })
        .catchError((_) {});
  }

  void _onScrollChanged() {
    if (!_scrollCtrl.hasClients) return;
    final shouldShow = _scrollCtrl.position.pixels > 240;
    if (shouldShow != _showScrollToBottom) {
      setState(() => _showScrollToBottom = shouldShow);
    }
  }

  /// 精准增量比对：拆分「页面元信息变更」与「纯流式吐字变更」，
  /// 纯流式吐字走 `_streamingNotifier` 局部刷新单气泡，彻底跳过整页 `setState`。
  bool _hasHeaderOrMetaChanged(ManagedWorkItem? prev, ManagedWorkItem next) {
    if (prev == null) return true;
    if (prev.title != next.title ||
        prev.state != next.state ||
        prev.displayState != next.displayState ||
        prev.messageCount != next.messageCount ||
        prev.model != next.model ||
        prev.mode != next.mode ||
        prev.reasoningEffort != next.reasoningEffort ||
        prev.autoApprove != next.autoApprove ||
        prev.recapOneLine != next.recapOneLine ||
        prev.recapParagraph != next.recapParagraph ||
        prev.currentStatusNote != next.currentStatusNote ||
        prev.suggestedNext != next.suggestedNext ||
        prev.ideas.length != next.ideas.length ||
        prev.isHibernated != next.isHibernated) {
      return true;
    }
    for (var i = 0; i < prev.ideas.length; i++) {
      if (prev.ideas[i].id != next.ideas[i].id ||
          prev.ideas[i].status != next.ideas[i].status ||
          prev.ideas[i].text != next.ideas[i].text) {
        return true;
      }
    }
    final pw = prev.worker;
    final nw = next.worker;
    if ((pw == null) != (nw == null)) return true;
    if (pw != null && nw != null) {
      if (pw.status != nw.status ||
          pw.statusDetail != nw.statusDetail ||
          pw.lastError != nw.lastError ||
          pw.model != nw.model ||
          pw.mode != nw.mode ||
          pw.autoApprove != nw.autoApprove ||
          pw.usedTokens != nw.usedTokens ||
          pw.contextSize != nw.contextSize ||
          pw.pendingPermission?.permId != nw.pendingPermission?.permId) {
        return true;
      }
    }
    return false;
  }

  bool _hasStreamingChanged(ManagedWorkItem? prev, ManagedWorkItem next) {
    final ps = prev?.worker?.streamingMessage;
    final ns = next.worker?.streamingMessage;
    if ((ps == null) != (ns == null)) return true;
    if (ps == null || ns == null) return false;
    return ps.id != ns.id ||
        ps.text.length != ns.text.length ||
        ps.thinking.length != ns.thinking.length ||
        ps.tools.length != ns.tools.length ||
        ps.progressLogs.length != ns.progressLogs.length ||
        ps.text != ns.text;
  }

  void _onSnapshotUpdate(DashboardSnapshot snap) {
    final nextItem = snap.findItem(widget.workId);
    if (nextItem == null || !mounted) return;

    final prevCount = _lastKnownMsgCount;
    final prevRunning = _wasRunning;
    final metaChanged = _hasHeaderOrMetaChanged(_item, nextItem);
    final streamChanged = _hasStreamingChanged(_item, nextItem);
    _lastKnownMsgCount = nextItem.messageCount;
    _wasRunning = nextItem.isRunning;

    if (streamChanged) {
      _streamingNotifier.value = nextItem.worker?.streamingMessage;
    }

    if (metaChanged ||
        (_messages.isEmpty && streamChanged) ||
        (_searchOpen && _searchQuery.trim().isNotEmpty && streamChanged)) {
      setState(() {
        _item = nextItem;
      });
    } else if (streamChanged) {
      // 纯流式吐字帧：不触发整页 setState，由 ValueListenableBuilder 仅重绘末尾 1 个流式气泡
      _item = nextItem;
    }

    if ((prevCount >= 0 && nextItem.messageCount != prevCount) ||
        (prevRunning && !nextItem.isRunning)) {
      _fetchMessages(
        limit: _hasMore ? 80 : 0,
        scrollToBottom: !_showScrollToBottom,
      );
      if (prevRunning && !nextItem.isRunning) {
        _predictionDismissed = false;
        _loadPrediction();
        Future<void>.delayed(const Duration(milliseconds: 1400), () {
          if (mounted) _loadPrediction();
        });
      }
    } else if (streamChanged &&
        nextItem.worker?.streamingMessage != null &&
        !_showScrollToBottom) {
      _scrollToBottomSoon();
    }
  }

  Future<void> _fetchMessages({
    required int limit,
    bool scrollToBottom = false,
  }) async {
    try {
      final page = await widget.api.fetchMessages(widget.workId, limit: limit);
      if (!mounted) return;
      setState(() {
        _messages = page.messages;
        _hasMore = page.hasMore;
        _loading = false;
        _loadingOlder = false;
        _loadError = null;
      });
      if (scrollToBottom) {
        _scrollToBottomSoon();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingOlder = false;
        _loadError = '$e';
      });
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

  List<ChatMessage> _displayMessages() {
    final streamMsg = _item?.worker?.streamingMessage;
    List<ChatMessage> base;
    if (streamMsg == null) {
      base = _messages;
    } else {
      final merged = List<ChatMessage>.from(_messages);
      final idx = merged.indexWhere((m) => m.streaming || m.id == streamMsg.id);
      if (idx >= 0) {
        merged[idx] = streamMsg;
      } else {
        merged.add(streamMsg);
      }
      base = merged;
    }

    final q = _searchQuery.trim().toLowerCase();
    if (!_searchOpen || q.isEmpty) return base;
    return base.where((m) {
      if (m.text.toLowerCase().contains(q)) return true;
      if (m.thinking.toLowerCase().contains(q)) return true;
      if (m.tools.any((t) => t.title.toLowerCase().contains(q))) return true;
      return false;
    }).toList();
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
          _PendingUploadImage(name: file.name, mimeType: mime, bytes: bytes),
        );
      });
    } catch (e) {
      _showSnack('选取图片失败：$e', isError: true);
    }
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
          _PendingUploadImage(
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

  void _showMediaSourcePicker() {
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
              title: const Text('拍照直接发送'),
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

  Future<void> _toggleVoiceRecording() async {
    if (_transcribingVoice) return;
    if (!_recordingVoice) {
      try {
        final started = await AudioRecorderService.startRecording();
        if (!started) {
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
    try {
      final clip = await AudioRecorderService.stopRecording();
      if (clip == null || clip.durationMs < 400) {
        if (mounted) {
          setState(() => _transcribingVoice = false);
          _showSnack('录音时间太短，已取消');
        }
        return;
      }
      final text = await widget.api.transcribeAudio(
        bytes: clip.bytes,
        fileName: clip.fileName,
        mimeType: clip.mimeType,
      );
      if (!mounted) return;
      setState(() => _transcribingVoice = false);
      if (text.isEmpty) {
        _showSnack('未识别出清晰语音文字');
        return;
      }
      final existing = _inputCtrl.text.trim();
      _inputCtrl.text = existing.isEmpty ? text : '$existing $text';
      _inputCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _inputCtrl.text.length),
      );
      _showSnack('已识别语音并填入输入框');
    } catch (e) {
      if (!mounted) return;
      setState(() => _transcribingVoice = false);
      _showSnack('语音转文字失败：$e', isError: true);
    }
  }

  /// 1:1 匹配 MobileApp.jsx：运行中点发送自动进入「⏳ 排队」队列，空闲时直接发送，并自动回传预测反馈。
  Future<void> _handleSendOrQueue({
    String? overridePrompt,
    String? ideaId,
    bool forceDirectSend = false,
    String? forcedFeedbackOutcome,
  }) async {
    final text = (overridePrompt ?? _inputCtrl.text).trim();
    if (text.isEmpty && _pendingImages.isEmpty) return;
    if (_sending) return;

    final isRun = _item?.isRunning ?? false;
    final hadReadyPred = !_predictionDismissed &&
        (_prediction?.isReplyReady == true);
    final pickedPred = _pickedPredictionText;

    setState(() => _sending = true);
    try {
      if (isRun && !forceDirectSend && overridePrompt == null) {
        await widget.api.addSessionIdea(
          widget.workId,
          text: text,
          status: 'ready',
        );
        if (!mounted) return;
        _inputCtrl.clear();
        _clearDraftImmediately();
        _pickedPredictionText = null;
        setState(() => _sending = false);
        _showSnack('已加入排队，当前轮次跑完自动发出');
        return;
      }

      if (forcedFeedbackOutcome != null) {
        _reportPredictionFeedback(
          outcome: forcedFeedbackOutcome,
          chosenText: text,
          actualUserText: text,
        );
      } else if (pickedPred != null && pickedPred.isNotEmpty) {
        final same = text == pickedPred.trim();
        _reportPredictionFeedback(
          outcome: same ? 'accepted_direct' : 'accepted_edited',
          chosenText: pickedPred,
          actualUserText: text,
        );
      } else if (hadReadyPred && text.isNotEmpty) {
        _reportPredictionFeedback(
          outcome: 'ignored_overridden',
          actualUserText: text,
        );
      }
      _pickedPredictionText = null;

      final uploadedImages = <Map<String, dynamic>>[];
      final uploadedFiles = <Map<String, dynamic>>[];
      final tempPathsToClean = <String>[];
      _cancelUploadRequested = false;
      if (overridePrompt == null && _pendingImages.isNotEmpty) {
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
          final meta = await widget.api.uploadFileSmart(
            bytes: bytes,
            fileName: asset.name,
            mimeType: asset.mimeType,
            forAssistant: false,
            onProgress: (p) {
              if (mounted) setState(() => _uploadProgress = p);
            },
            isCancelled: () => _cancelUploadRequested,
          );
          if (asset.tempFilePath != null) {
            tempPathsToClean.add(asset.tempFilePath!);
          }
          if (asset.isImage) {
            uploadedImages.add(<String, dynamic>{
              'url': meta['url'] ?? '',
              'mime_type': meta['mime_type'] ?? asset.mimeType,
              'name': meta['name'] ?? asset.name,
            });
          } else {
            uploadedFiles.add(<String, dynamic>{
              'id': meta['id'] ?? '',
              'kind': meta['kind'] ?? 'file',
              'url': meta['url'] ?? '',
              'mime_type': meta['mime_type'] ?? asset.mimeType,
              'name': meta['name'] ?? asset.name,
              'size': meta['size'] ?? bytes.length,
            });
          }
        }
      }

      await widget.api.sendManagedMessage(
        widget.workId,
        prompt: text,
        images: uploadedImages,
        files: uploadedFiles,
        ideaId: ideaId,
      );
      for (final tp in tempPathsToClean) {
        unawaited(SystemBridgeService.deleteTempFile(tp));
      }
      if (!mounted) return;
      if (overridePrompt == null) {
        _inputCtrl.clear();
        _clearDraftImmediately();
        _pendingImages.clear();
      }
      setState(() {
        _sending = false;
        _uploadProgress = null;
        _uploadFileName = '';
        _predictionDismissed = true;
      });
      await _fetchMessages(limit: _hasMore ? 80 : 0, scrollToBottom: true);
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

  Future<void> _saveCurrentAsDraft() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty) return;
    try {
      await widget.api.addSessionIdea(
        widget.workId,
        text: text,
        status: 'draft',
      );
      _inputCtrl.clear();
      _clearDraftImmediately();
      _showSnack('已存为草稿');
    } catch (e) {
      _showSnack('存草稿失败：$e', isError: true);
    }
  }

  Future<void> _cancelRunning() async {
    try {
      await widget.api.cancelSession(widget.workId);
      _showSnack('已发送打断指令');
    } catch (e) {
      _showSnack('打断失败：$e', isError: true);
    }
  }

  Future<void> _resolvePermission(String permId, String optionId) async {
    if (_resolvingPerm) return;
    setState(() => _resolvingPerm = true);
    try {
      await widget.api.resolvePermission(
        widget.workId,
        permId: permId,
        optionId: optionId,
      );
      _showSnack('已提交权限审批');
    } catch (e) {
      _showSnack('审批提交失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _resolvingPerm = false);
    }
  }

  Future<void> _wakeOrHibernate() async {
    final it = _item;
    if (it == null) return;
    try {
      if (it.isHibernated) {
        await widget.api.wakeSession(widget.workId);
        _showSnack('已唤醒回活跃区');
      } else {
        await widget.api.hibernateSession(widget.workId);
        _showSnack('已休眠（放一放）');
      }
    } catch (e) {
      _showSnack('操作失败：$e', isError: true);
    }
  }

  Future<void> _steerQueuedIdea(IdeaItem idea) async {
    if (_steeringIdeaIds.contains(idea.id)) return;
    HapticFeedback.mediumImpact();
    setState(() => _steeringIdeaIds.add(idea.id));
    try {
      await widget.api.steerManagedSession(
        workId: widget.workId,
        ideaId: idea.id,
        prompt: idea.text,
      );
      _showSnack('⚡ 已插话发送至当前运行轮次');
    } catch (e) {
      _showSnack('插话失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _steeringIdeaIds.remove(idea.id));
    }
  }

  Future<void> _forkCurrentSession() async {
    final it = _item;
    if (it == null || _forking || it.isManual) return;
    final sessionId =
        it.worker?.sessionId.isNotEmpty == true ? it.worker!.sessionId : it.workId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('分叉新会话？'),
        content: Text(
          '将基于当前「${it.title}」的历史上下文分叉出一个独立新会话（${it.engineDisplayLabel(widget.getLatestSnapshot())}），原会话保持不变。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('立即分叉'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _forking = true);
    try {
      final newWorkId = await widget.api.forkManagedSession(
        sessionId: sessionId,
        engine: it.sourceType,
        cwd: it.cwd,
        title: '${it.title} (分支)',
        project: it.project,
        mode: it.mode,
        autoApprove: it.autoApprove,
      );
      if (!mounted) return;
      setState(() => _forking = false);
      if (newWorkId.isNotEmpty) {
        _showSnack('已分叉新会话，正在跳转…');
        if (widget.onOpenSessionById != null) {
          Navigator.of(context).pop();
          widget.onOpenSessionById!(newWorkId);
        }
      } else {
        _showSnack('已创建分叉会话，返回工作台可查看');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _forking = false);
      _showSnack('分叉失败：$e', isError: true);
    }
  }

  Future<void> _openHandoffSheet({String? preferredEngine}) async {
    final it = _item;
    if (it == null || it.isManual) return;
    final newWorkId = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _SessionHandoffSheet(
        api: widget.api,
        item: it,
        snapshot: widget.getLatestSnapshot(),
        initialTargetEngine: preferredEngine,
      ),
    );
    if (!mounted) return;
    if (newWorkId != null && newWorkId.isNotEmpty) {
      if (widget.onOpenSessionById != null) {
        Navigator.of(context).pop();
        widget.onOpenSessionById!(newWorkId);
      } else {
        _showSnack('交接完成，可在工作台打开新会话');
      }
    }
  }

  Future<void> _confirmRollbackMessage(ChatMessage msg) async {
    final it = _item;
    if (it == null || it.isManual || it.isRunning) {
      _showSnack('请先等待本轮运行结束再执行回滚', isError: true);
      return;
    }
    final mode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('回滚对话到此处'),
        content: Text(
          msg.isUser
              ? '你可以选择「撤回本条并回填输入框」重新修改发送，或「保留本条、删除后续回复」。'
              : '将截断该条消息之后的对话历史，以便重新向 AI 提问。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          if (msg.isUser)
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop('before'),
              child: const Text('撤回并回填'),
            ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: MobileTheme.amber),
            onPressed: () => Navigator.of(ctx).pop('after'),
            child: const Text('保留本条、删后续'),
          ),
        ],
      ),
    );
    if (mode == null) return;
    try {
      final res = await widget.api.rollbackManagedSession(
        workId: widget.workId,
        messageId: msg.id,
        turnId: msg.turnId,
        mode: mode,
        inPlace: true,
      );
      if (!mounted) return;
      if (mode == 'before' && msg.text.trim().isNotEmpty) {
        _inputCtrl.text = msg.text;
        _inputCtrl.selection = TextSelection.fromPosition(
          TextPosition(offset: _inputCtrl.text.length),
        );
      }
      final newWid = (res['new_work_id'] as String?)?.trim() ?? '';
      if (newWid.isNotEmpty &&
          newWid != widget.workId &&
          widget.onOpenSessionById != null) {
        _showSnack('已回滚并切换到新会话');
        Navigator.of(context).pop();
        widget.onOpenSessionById!(newWid);
        return;
      }
      _showSnack(mode == 'before' ? '已撤回并回填到输入框' : '已回滚并清理后续记录');
      await _fetchMessages(limit: _hasMore ? 80 : 0);
    } catch (e) {
      _showSnack('回滚失败：$e', isError: true);
    }
  }

  void _openMoreSheet({int initialTab = 0}) {
    final it = _item;
    if (it == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bgElev,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _SessionMoreSheet(
        api: widget.api,
        item: it,
        collabInfo: _collabInfo,
        initialTab: initialTab,
        onOpenHandoff: it.isManual ? null : () => _openHandoffSheet(),
        onForkSession: it.isManual ? null : _forkCurrentSession,
        onOpenCodexGoal: it.sourceType.toLowerCase() == 'codex'
            ? () => CodexGoalBar.openEditorSheet(
                  context,
                  workId: widget.workId,
                  api: widget.api,
                  currentGoal: _item?.worker?.goal,
                )
            : null,
        onOpenCollabSettings: () async {
          final updated = await showSessionCollabSheet(
            context,
            item: it,
            collabInfo: _collabInfo,
            api: widget.api,
          );
          if (!mounted) return;
          if (updated != null) {
            setState(() => _collabInfo = updated.isCollab ? updated : null);
            widget.onCollabUpdated?.call(updated);
            await _fetchMessages(limit: _hasMore ? 80 : 0);
          }
        },
        onPatchMemory: ({
          String? title,
          String? project,
          String? priority,
          String? recapOneLine,
          String? currentStatusNote,
          String? suggestedNext,
        }) async {
          await widget.api.patchSessionMemory(
            widget.workId,
            title: title,
            project: project,
            priority: priority,
            recapOneLine: recapOneLine,
            currentStatusNote: currentStatusNote,
            suggestedNext: suggestedNext,
          );
          _showSnack('已保存');
        },
        onToggleWake: _wakeOrHibernate,
        onRemoveManaged: () async {
          await widget.api.deleteSession(widget.workId);
          if (mounted) Navigator.of(context).pop();
        },
        onAddIdea: (txt) => widget.api.addSessionIdea(widget.workId, text: txt),
        onDeleteIdea: (id) => widget.api.deleteSessionIdea(widget.workId, id),
        onPopDraft: (idea) {
          _inputCtrl.text = idea.text;
          widget.api.deleteSessionIdea(widget.workId, idea.id).catchError((_) {});
        },
      ),
    );
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, msg, isError: isError);
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final item = _item;
    final messages = _displayMessages();
    final pendingPerm = item?.worker?.pendingPermission;
    final isRunning = item?.isRunning ?? false;
    final displayState = item?.displayState ?? 'hibernated';
    final statusText = (isRunning
            ? (item?.worker?.statusDetail.isNotEmpty == true
                ? item!.worker!.statusDetail
                : '运行中…')
            : (item?.stateLabel ?? ''))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final allIdeas = item?.ideas ?? const <IdeaItem>[];
    final queuedIdeas = allIdeas.where((i) => i.status == 'ready').toList();
    final draftIdeas = allIdeas.where((i) => i.status == 'draft').toList();

    final snap = widget.getLatestSnapshot();
    final models = (item?.worker?.availableModels.isNotEmpty == true)
        ? item!.worker!.availableModels
        : (snap?.modelsForEngine(item?.sourceType ?? 'agy') ??
            const <CatalogOption>[]);
    final modes = (item?.worker?.availableModes.isNotEmpty == true)
        ? item!.worker!.availableModes
        : (snap?.modesForEngine(item?.sourceType ?? 'agy') ??
            const <CatalogOption>[]);

    final showPrediction = !isRunning &&
        !_predictionDismissed &&
        _prediction != null &&
        (_prediction!.isReplyReady || _prediction!.isParkReady);

    void handleBackIntercept() {
      if (_searchOpen) {
        setState(() {
          _searchOpen = false;
          _searchQuery = '';
          _searchCtrl.clear();
        });
        FocusManager.instance.primaryFocus?.unfocus();
        return;
      }
      if (_recordingVoice) {
        unawaited(AudioRecorderService.cancelRecording());
        setState(() => _recordingVoice = false);
        _showSnack('已取消当前录音');
        return;
      }
      Navigator.of(context).pop();
    }

    return PopScope(
      canPop: !_searchOpen && !_recordingVoice,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          handleBackIntercept();
        }
      },
      child: Scaffold(
      backgroundColor: MobileTheme.bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            // Apple 风格精简单行顶栏
            Container(
              height: 56,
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
                    onPressed: handleBackIntercept,
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: item == null
                          ? null
                          : () => _openMoreSheet(initialTab: 0),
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
                                StatusPulseDot(
                                  color: MobileTheme.stateDotColor(displayState),
                                  size: 7.5,
                                  animate: isRunning,
                                  halo: MobileTheme.isHighlightedState(
                                    displayState,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    item?.title ?? '会话详情',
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
                            const SizedBox(height: 1.5),
                            Row(
                              children: [
                                SessionStatusPill(
                                  state: displayState,
                                  label: item?.stateLabel ??
                                      (isRunning ? '运行中' : '已休眠'),
                                  compact: true,
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    isRunning &&
                                            statusText.isNotEmpty &&
                                            statusText != '运行中…' &&
                                            statusText != '运行中'
                                        ? '${item?.engineDisplayLabel(snap) ?? 'agy'} · $statusText'
                                        : (item?.engineDisplayLabel(snap) ??
                                            'agy'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: isRunning
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: isRunning
                                          ? MobileTheme.indigo
                                          : MobileTheme.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (item != null && !item.isManual && item.isHibernated)
                    FilledButton(
                      onPressed: _wakeOrHibernate,
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      child: const Text(
                        '⚡ 唤醒',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  else if (isRunning)
                    FilledButton(
                      onPressed: _cancelRunning,
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.coral,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: const Text('⏹', style: TextStyle(fontSize: 12)),
                    ),
                  IconButton(
                    tooltip: '搜索本会话消息',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      _searchOpen ? Icons.search_off_rounded : Icons.search_rounded,
                      size: 20,
                      color: _searchOpen
                          ? MobileTheme.accent
                          : MobileTheme.textSoft,
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _searchOpen = !_searchOpen;
                        if (!_searchOpen) {
                          _searchCtrl.clear();
                          _searchQuery = '';
                        }
                      });
                    },
                  ),
                  IconButton(
                    tooltip: '更多操作与记忆',
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 22,
                      color: MobileTheme.textSoft,
                    ),
                    onPressed:
                        item == null ? null : () => _openMoreSheet(initialTab: 0),
                  ),
                ],
              ),
            ),

            // 会话内消息实时搜索条
            if (_searchOpen)
              Container(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                decoration: BoxDecoration(
                  color: MobileTheme.bg,
                  border: Border(
                    bottom: BorderSide(
                      color: MobileTheme.border.withValues(alpha: 0.7),
                      width: 0.6,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 36,
                        child: TextField(
                          controller: _searchCtrl,
                          autofocus: true,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: MobileTheme.text,
                          ),
                          decoration: InputDecoration(
                            hintText: '搜索本会话消息、思考或工具…',
                            hintStyle: TextStyle(
                              fontSize: 12.5,
                              color: MobileTheme.textMuted,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              size: 17,
                              color: MobileTheme.textMuted,
                            ),
                            suffixIcon: _searchQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 15,
                                    ),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _searchQuery = '');
                                    },
                                  )
                                : null,
                            filled: true,
                            fillColor: MobileTheme.bgCard,
                            isDense: true,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 7),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(11),
                              borderSide: BorderSide.none,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(11),
                              borderSide: BorderSide.none,
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(11),
                              borderSide: BorderSide(
                                color: MobileTheme.accentBorder,
                                width: 1,
                              ),
                            ),
                          ),
                          onChanged: (v) => setState(() => _searchQuery = v),
                        ),
                      ),
                    ),
                    if (_searchQuery.trim().isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: messages.isEmpty
                              ? MobileTheme.coralBg
                              : MobileTheme.accentBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          messages.isEmpty ? '0 命中' : '${messages.length} 条',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: messages.isEmpty
                                ? MobileTheme.coral
                                : MobileTheme.accent,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

            // 运行中顶部 2px Apple 蓝极细流动进度条（不占高度，一眼确认仍在执行）
            if (isRunning)
              SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  backgroundColor: MobileTheme.indigoBg,
                  color: MobileTheme.indigo,
                ),
              ),

            // 1:1 复刻 m-error-handoff-bar（附带一键换引擎接力按钮）
            if (item != null && item.isError)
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
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '✗ ${item.worker?.lastError ?? item.worker?.statusDetail ?? '当前会话异常或额度受限'}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.coral,
                        ),
                      ),
                    ),
                    if (!item.isManual) ...[
                      const SizedBox(width: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => _openHandoffSheet(
                          preferredEngine: snap?.pickAlternativeEngine(
                            item.sourceType,
                          ),
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4.5),
                          decoration: BoxDecoration(
                            color: MobileTheme.coral,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            '换引擎接力',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

            // Codex 目标进度条（Goal Mode）
            if (item != null &&
                item.sourceType.toLowerCase() == 'codex' &&
                item.worker?.goal != null)
              CodexGoalBar(
                workId: widget.workId,
                api: widget.api,
                goal: item.worker!.goal,
              ),

            // 1:1 复刻 m-recap-strip（可折叠单行备忘条）
            if (item != null && item.recapOneLine.isNotEmpty)
              InkWell(
                onTap: () => setState(() => _recapOpen = !_recapOpen),
                child: Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: MobileTheme.bgSubtle,
                    border:
                        Border(bottom: BorderSide(color: MobileTheme.border)),
                  ),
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
                              '备忘',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              item.recapOneLine,
                              maxLines: _recapOpen ? 4 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: MobileTheme.textSoft,
                              ),
                            ),
                          ),
                          Icon(
                            _recapOpen
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: MobileTheme.textMuted,
                          ),
                        ],
                      ),
                      if (_recapOpen && item.recapParagraph.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          item.recapParagraph,
                          style: TextStyle(
                            fontSize: 12,
                            color: MobileTheme.textMuted,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

            // 1:1 复刻 m-perm-bar
            if (pendingPerm != null) _buildPermissionBanner(pendingPerm),

            // 核心倒序防白屏消息流
            Expanded(
              child: Stack(
                children: [
                  if (_loading)
                    Center(
                      child:
                          CircularProgressIndicator(color: MobileTheme.accent),
                    )
                  else if (_loadError != null && messages.isEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _loadError!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: MobileTheme.coral),
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: () => _fetchMessages(
                                limit: 80,
                                scrollToBottom: true,
                              ),
                              child: const Text('重试加载'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (messages.isEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _searchOpen && _searchQuery.trim().isNotEmpty
                                  ? Icons.search_off_rounded
                                  : Icons.chat_bubble_outline_rounded,
                              size: 40,
                              color: MobileTheme.textMuted,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              _searchOpen && _searchQuery.trim().isNotEmpty
                                  ? '当前已加载消息中未找到「${_searchQuery.trim()}」'
                                  : (item?.isHibernated == true)
                                      ? '该会话处于休眠状态，暂未缓存历史消息'
                                      : '空白会话，在下方直接发消息开始聊',
                              textAlign: TextAlign.center,
                              style:
                                  TextStyle(color: MobileTheme.textMuted),
                            ),
                            if (_searchOpen &&
                                _searchQuery.trim().isNotEmpty &&
                                _hasMore) ...[
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: _loadingOlder
                                    ? null
                                    : () {
                                        setState(() => _loadingOlder = true);
                                        _fetchMessages(
                                          limit: 0,
                                          scrollToBottom: false,
                                        );
                                      },
                                child: Text(
                                  _loadingOlder ? '加载中…' : '加载全部更早历史以扩大搜索',
                                ),
                              ),
                            ],
                            if (item?.isHibernated == true &&
                                item?.isManual == false) ...[
                              const SizedBox(height: 14),
                              FilledButton(
                                onPressed: () async {
                                  await _wakeOrHibernate();
                                  await _fetchMessages(
                                    limit: 80,
                                    scrollToBottom: true,
                                  );
                                },
                                style: FilledButton.styleFrom(
                                  backgroundColor: MobileTheme.accent,
                                  foregroundColor: MobileTheme.onAccent,
                                ),
                                child: const Text('⚡ 唤醒并加载历史消息'),
                              ),
                            ],
                          ],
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
                      itemCount: (_searchOpen && _searchQuery.trim().isNotEmpty)
                          ? messages.length + (_hasMore ? 1 : 0)
                          : _messages.length + 1 + (_hasMore ? 1 : 0),
                      itemBuilder: (_, idx) {
                        final searching =
                            _searchOpen && _searchQuery.trim().isNotEmpty;
                        if (searching) {
                          if (_hasMore && idx == messages.length) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Center(
                                child: OutlinedButton(
                                  onPressed: _loadingOlder
                                      ? null
                                      : () {
                                          setState(() => _loadingOlder = true);
                                          _fetchMessages(
                                            limit: 0,
                                            scrollToBottom: false,
                                          );
                                        },
                                  child: Text(
                                    _loadingOlder ? '加载中…' : '加载更早的消息',
                                  ),
                                ),
                              ),
                            );
                          }
                          final msg = messages[messages.length - 1 - idx];
                          return ChatMessageBubble(
                            key: ValueKey<String>(msg.id),
                            message: msg,
                            api: widget.api,
                            assistantLabel: item?.engineLabel ?? 'Agent',
                            baseDir: item?.cwd,
                            workId: widget.workId,
                            onQuote: _quoteIntoInput,
                          );
                        }

                        // 非搜索态：idx == 0 为隔离的流式气泡监听槽，吐字仅重建此单节点
                        if (idx == 0) {
                          return ValueListenableBuilder<ChatMessage?>(
                            valueListenable: _streamingNotifier,
                            builder: (_, streamMsg, _) {
                              if (streamMsg == null) {
                                return const SizedBox.shrink();
                              }
                              return ChatMessageBubble(
                                key: ValueKey<String>(
                                  'stream_${streamMsg.id}',
                                ),
                                message: streamMsg,
                                api: widget.api,
                                assistantLabel: item?.engineLabel ?? 'Agent',
                                baseDir: item?.cwd,
                                workId: widget.workId,
                                onQuote: _quoteIntoInput,
                              );
                            },
                          );
                        }

                        final histIdx = idx - 1;
                        if (_hasMore && histIdx == _messages.length) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Center(
                              child: OutlinedButton(
                                onPressed: _loadingOlder
                                    ? null
                                    : () {
                                        setState(() => _loadingOlder = true);
                                        _fetchMessages(
                                          limit: 0,
                                          scrollToBottom: false,
                                        );
                                      },
                                child: Text(_loadingOlder ? '加载中…' : '加载更早的消息'),
                              ),
                            ),
                          );
                        }
                        final msg = _messages[_messages.length - 1 - histIdx];
                        if (msg.streaming && _streamingNotifier.value != null) {
                          return const SizedBox.shrink();
                        }
                        return ChatMessageBubble(
                          key: ValueKey<String>(msg.id),
                          message: msg,
                          api: widget.api,
                          assistantLabel:
                              item?.engineDisplayLabel(snap) ?? 'Agent',
                          baseDir: item?.cwd,
                          workId: widget.workId,
                          onQuote: _quoteIntoInput,
                          onRollback: (item != null &&
                                  !item.isManual &&
                                  !isRunning &&
                                  !msg.isModeSwitch)
                              ? _confirmRollbackMessage
                              : null,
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
                        shadowColor: Colors.black.withValues(alpha: 0.14),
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

            // 交互式提问卡片（检测会话末尾未回答的 ask_question）
            Builder(
              builder: (_) {
                final pendingAsk =
                    extractPendingAskQuestions(_messages, isRunning);
                if (pendingAsk == null ||
                    pendingAsk.messageId == _dismissedAskMsgId) {
                  return const SizedBox.shrink();
                }
                return AskQuestionCard(
                  keyId: pendingAsk.messageId,
                  questions: pendingAsk.questions,
                  onSubmit: (sub) async {
                    setState(() => _dismissedAskMsgId = pendingAsk.messageId);
                    await _handleSendOrQueue(
                      overridePrompt: sub.text,
                      forceDirectSend: true,
                    );
                  },
                  onDismiss: () async {
                    setState(() => _dismissedAskMsgId = pendingAsk.messageId);
                  },
                );
              },
            ),

            // 1:1 复刻底部 Composer 区域（PredictionBar + 排队条 + 草稿条 + 选项浮层 + 输入行）
            _buildComposerArea(
              item: item,
              isRunning: isRunning,
              showPrediction: showPrediction,
              queuedIdeas: queuedIdeas,
              draftIdeas: draftIdeas,
              models: models,
              modes: modes,
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildPermissionBanner(PendingPermission perm) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
      decoration: BoxDecoration(
        color: MobileTheme.amberBg,
        border: Border(bottom: BorderSide(color: MobileTheme.amberBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '🔐 等待批准：${perm.toolTitle}',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: MobileTheme.amber,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: perm.options.map((opt) {
              final reject = opt.isReject;
              return FilledButton(
                onPressed: _resolvingPerm
                    ? null
                    : () => _resolvePermission(perm.permId, opt.optionId),
                style: FilledButton.styleFrom(
                  backgroundColor:
                      reject ? MobileTheme.coralBg : MobileTheme.amber,
                  foregroundColor:
                      reject ? MobileTheme.coral : MobileTheme.onAccent,
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(
                  opt.displayLabel,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildComposerArea({
    required ManagedWorkItem? item,
    required bool isRunning,
    required bool showPrediction,
    required List<IdeaItem> queuedIdeas,
    required List<IdeaItem> draftIdeas,
    required List<CatalogOption> models,
    required List<CatalogOption> modes,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      decoration: BoxDecoration(
        color: MobileTheme.bgElev,
        border: Border(top: BorderSide(color: MobileTheme.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1:1 复刻完整 PredictionBar（含加载态、展开/收起、多条切换、含笔记、置信度与反馈回传）
          if (widget.enablePredictions && (showPrediction || _refreshingPred))
            PredictionBar(
              prediction: _predictionDismissed ? null : _prediction,
              predicting: _refreshingPred,
              onFill: (txt) {
                _pickedPredictionText = txt;
                _inputCtrl.text = txt;
                _inputCtrl.selection = TextSelection.fromPosition(
                  TextPosition(offset: txt.length),
                );
              },
              onSendDirect: (txt) => _handleSendOrQueue(
                overridePrompt: txt,
                forceDirectSend: true,
                forcedFeedbackOutcome: 'accepted_direct',
              ),
              onParkSession: _wakeOrHibernate,
              onDismiss: () => _reportPredictionFeedback(outcome: 'dismissed'),
              onRefresh: _refreshPrediction,
            ),

          // 1:1 复刻 queue-strip compact
          if (queuedIdeas.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: MobileTheme.bgCard,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: MobileTheme.indigoBorder),
              ),
              child: Column(
                children: queuedIdeas.map((q) {
                  return Row(
                    children: [
                      Text(
                        isRunning ? '⏳ 跑完发 ' : '⏳ 待发 ',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.indigo,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          q.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: MobileTheme.text,
                          ),
                        ),
                      ),
                      if (isRunning && item?.isWaitingApproval != true)
                        TextButton(
                          onPressed: _steeringIdeaIds.contains(q.id)
                              ? null
                              : () => _steerQueuedIdea(q),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            foregroundColor: MobileTheme.amber,
                          ),
                          child: Text(
                            _steeringIdeaIds.contains(q.id) ? '…' : '⚡ 插话',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (!isRunning)
                        TextButton(
                          onPressed: () => _handleSendOrQueue(
                            overridePrompt: q.text,
                            ideaId: q.id,
                            forceDirectSend: true,
                          ),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          ),
                          child: const Text('发', style: TextStyle(fontSize: 12)),
                        ),
                      TextButton(
                        onPressed: () => widget.api
                            .patchSessionIdeaStatus(
                              widget.workId,
                              q.id,
                              status: 'draft',
                            )
                            .catchError((_) {}),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        child: const Text('撤回', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),

          // 1:1 复刻 m-idea-strip（仅监听输入框局部刷新，打字不重绘消息列表）
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _inputCtrl,
            builder: (ctx, val, _) {
              final hasText = val.text.trim().isNotEmpty;
              if (draftIdeas.isEmpty && !hasText) {
                return const SizedBox.shrink();
              }
              return SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(bottom: 5),
                  children: [
                    if (hasText)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InkWell(
                          onTap: _saveCurrentAsDraft,
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9),
                            decoration: BoxDecoration(
                              color: MobileTheme.amberBg,
                              borderRadius: BorderRadius.circular(999),
                              border:
                                  Border.all(color: MobileTheme.amberBorder),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '+ 存草稿',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: MobileTheme.amber,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ...draftIdeas.map((idea) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Container(
                          padding: const EdgeInsets.only(left: 8, right: 4),
                          decoration: BoxDecoration(
                            color: MobileTheme.bgCard,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: MobileTheme.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                onTap: () {
                                  _inputCtrl.text = idea.text;
                                  widget.api
                                      .deleteSessionIdea(widget.workId, idea.id)
                                      .catchError((_) {});
                                },
                                child: Text(
                                  '💡 ${idea.text.length > 18 ? '${idea.text.substring(0, 18)}…' : idea.text}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: MobileTheme.textSoft,
                                  ),
                                ),
                              ),
                              if (isRunning)
                                InkWell(
                                  onTap: () => widget.api
                                      .patchSessionIdeaStatus(
                                        widget.workId,
                                        idea.id,
                                        status: 'ready',
                                      )
                                      .catchError((_) {}),
                                  child: const Padding(
                                    padding:
                                        EdgeInsets.symmetric(horizontal: 4),
                                    child: Text(
                                      '⏳',
                                      style: TextStyle(fontSize: 11),
                                    ),
                                  ),
                                ),
                              InkWell(
                                onTap: () => widget.api
                                    .deleteSessionIdea(widget.workId, idea.id)
                                    .catchError((_) {}),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 13,
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              );
            },
          ),

          // 升级版 Apple 风格行内选项面板（点 ⚙ 展开可搜索模型 / 运行模式 / 思考强度 / 自动放行）
          if (_showOptPopover && item != null)
            Builder(
              builder: (_) {
                final activeModelId =
                    (item.worker?.model ?? item.model ?? '').trim();
                final activeModelObj =
                    models.where((m) => m.id == activeModelId).firstOrNull;
                final activeModeId = (item.worker?.mode ?? item.mode).trim();
                final activeEffort = item.reasoningEffort.trim();
                final efforts = activeModelObj != null &&
                        activeModelObj.efforts.isNotEmpty
                    ? activeModelObj.efforts
                    : (item.sourceType.toLowerCase() == 'codex'
                        ? const <String>['low', 'medium', 'high', 'xhigh']
                        : const <String>[]);

                String effortLabel(String ef) => switch (ef.toLowerCase()) {
                      'low' => '低',
                      'medium' => '中',
                      'high' => '高',
                      'xhigh' => '极高',
                      _ => ef,
                    };

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  decoration: BoxDecoration(
                    color: MobileTheme.bgCard,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: MobileTheme.borderStrong),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (models.isNotEmpty)
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () async {
                            final picked = await showSearchableModelPicker(
                              context: context,
                              engineLabel: item.engineLabel,
                              models: models,
                              selectedId: activeModelId,
                              includeDefaultOption: false,
                            );
                            if (picked != null && picked.isNotEmpty) {
                              HapticFeedback.selectionClick();
                              widget.api
                                  .patchSessionMemory(
                                    widget.workId,
                                    model: picked,
                                  )
                                  .then((_) => _showSnack('已切换模型为 $picked'))
                                  .catchError(
                                    (e) => _showSnack('切换失败：$e', isError: true),
                                  );
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 48,
                                  child: Text(
                                    '模型',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: MobileTheme.textSoft,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    activeModelObj?.label ??
                                        (activeModelId.isNotEmpty
                                            ? activeModelId
                                            : '默认模型'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: MobileTheme.accent,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.unfold_more_rounded,
                                  size: 16,
                                  color: MobileTheme.textMuted,
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (modes.isNotEmpty) ...[
                        Divider(height: 10, color: MobileTheme.border),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 48,
                              child: Text(
                                '模式',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: MobileTheme.textSoft,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: modes.map((m) {
                                  final sel = m.id == activeModeId;
                                  final short = m.label.contains(' (')
                                      ? m.label
                                          .substring(0, m.label.indexOf(' ('))
                                          .trim()
                                      : m.label;
                                  return GestureDetector(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      widget.api
                                          .patchSessionMemory(
                                            widget.workId,
                                            mode: m.id,
                                          )
                                          .catchError((_) {});
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 4.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: sel
                                            ? MobileTheme.accent
                                            : MobileTheme.bgSubtle,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        short,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: sel
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: sel
                                              ? MobileTheme.onAccent
                                              : MobileTheme.textSoft,
                                        ),
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (efforts.isNotEmpty) ...[
                        Divider(height: 12, color: MobileTheme.border),
                        Row(
                          children: [
                            SizedBox(
                              width: 48,
                              child: Text(
                                '力度',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: MobileTheme.textSoft,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Row(
                                children: efforts.map((ef) {
                                  final sel = activeEffort.toLowerCase() ==
                                      ef.toLowerCase();
                                  return Expanded(
                                    child: Padding(
                                      padding: EdgeInsets.only(
                                        right: ef == efforts.last ? 0 : 5,
                                      ),
                                      child: GestureDetector(
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          widget.api
                                              .patchSessionMemory(
                                                widget.workId,
                                                reasoningEffort: ef,
                                              )
                                              .then(
                                                (_) => _showSnack(
                                                  '已切换思考力度为 ${effortLabel(ef)}',
                                                ),
                                              )
                                              .catchError((_) {});
                                        },
                                        child: Container(
                                          alignment: Alignment.center,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: sel
                                                ? MobileTheme.accent
                                                : MobileTheme.bgSubtle,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            effortLabel(ef),
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: sel
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                              color: sel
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
                            ),
                          ],
                        ),
                      ],
                      Divider(height: 10, color: MobileTheme.border),
                      Row(
                        children: [
                          Checkbox(
                            value: item.worker?.autoApprove ?? item.autoApprove,
                            activeColor: MobileTheme.accent,
                            visualDensity: VisualDensity.compact,
                            onChanged: (v) {
                              if (v != null) {
                                HapticFeedback.selectionClick();
                                widget.api
                                    .patchSessionMemory(
                                      widget.workId,
                                      autoApprove: v,
                                    )
                                    .catchError((_) {});
                              }
                            },
                          ),
                          Text(
                            '自动放行权限',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: MobileTheme.textSoft,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),

          if (_recordingVoice || _transcribingVoice)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                    _recordingVoice ? Icons.mic_rounded : Icons.auto_awesome,
                    size: 15,
                    color: _recordingVoice
                        ? MobileTheme.coral
                        : MobileTheme.accent,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _recordingVoice
                          ? '正在录音… 再点麦克风结束并转文字'
                          : '正在识别语音…',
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
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                          constraints: const BoxConstraints(maxWidth: 160),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: MobileTheme.bgCard,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: MobileTheme.border),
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
                            setState(() => _pendingImages.removeAt(idx));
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

          // 1:1 复刻 m-composer-row：📎 + 🎤 + textarea + ⚙ + 发送/排队
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _MiniIconBtn(
                icon: Icons.attach_file_rounded,
                onTap: _sending ? null : _showMediaSourcePicker,
              ),
              const SizedBox(width: 4),
              _MiniIconBtn(
                icon: _recordingVoice
                    ? Icons.stop_circle_rounded
                    : Icons.mic_none_rounded,
                color: _recordingVoice ? MobileTheme.coral : MobileTheme.textSoft,
                onTap: (_sending || _transcribingVoice)
                    ? null
                    : _toggleVoiceRecording,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _inputCtrl,
                  minLines: 1,
                  maxLines: 5,
                  style: TextStyle(fontSize: 14, color: MobileTheme.text),
                  decoration: InputDecoration(
                    hintText: isRunning ? '输入排队发…' : '发消息…',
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
              const SizedBox(width: 5),
              _MiniIconBtn(
                icon: Icons.settings_outlined,
                active: _showOptPopover,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _showOptPopover = !_showOptPopover);
                },
              ),
              const SizedBox(width: 5),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _inputCtrl,
                builder: (ctx, val, _) {
                  final canSend =
                      val.text.trim().isNotEmpty || _pendingImages.isNotEmpty;
                  return FilledButton(
                    onPressed: (_sending || !canSend)
                        ? null
                        : () {
                            HapticFeedback.lightImpact();
                            _handleSendOrQueue();
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: MobileTheme.accent,
                      foregroundColor: MobileTheme.onAccent,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                    child: Text(
                      _sending ? '…' : (isRunning ? '⏳ 排队' : '发送'),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniIconBtn extends StatelessWidget {
  const _MiniIconBtn({
    required this.icon,
    this.color,
    this.active = false,
    this.onTap,
  });

  final IconData icon;
  final Color? color;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: active ? MobileTheme.accentBg : MobileTheme.bgCard,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: active ? MobileTheme.accentBorder : MobileTheme.border,
          ),
        ),
        alignment: Alignment.center,
        child: Icon(
          icon,
          size: 19,
          color: active ? MobileTheme.accent : (color ?? MobileTheme.textSoft),
        ),
      ),
    );
  }
}

/// 1:1 复刻 `MobileApp.jsx` 的 `⋯` 双栏底部抽屉（操作与信息 / 记忆 & 草稿箱）。
class _SessionMoreSheet extends StatefulWidget {
  const _SessionMoreSheet({
    required this.api,
    required this.item,
    this.collabInfo,
    required this.initialTab,
    this.onOpenHandoff,
    this.onForkSession,
    this.onOpenCodexGoal,
    this.onOpenCollabSettings,
    required this.onPatchMemory,
    required this.onToggleWake,
    required this.onRemoveManaged,
    required this.onAddIdea,
    required this.onDeleteIdea,
    required this.onPopDraft,
  });

  final SwarmApiClient api;
  final ManagedWorkItem item;
  final CollabSessionInfo? collabInfo;
  final int initialTab;
  final VoidCallback? onOpenHandoff;
  final VoidCallback? onForkSession;
  final VoidCallback? onOpenCodexGoal;
  final Future<void> Function()? onOpenCollabSettings;
  final Future<void> Function({
    String? title,
    String? project,
    String? priority,
    String? recapOneLine,
    String? currentStatusNote,
    String? suggestedNext,
  }) onPatchMemory;
  final Future<void> Function() onToggleWake;
  final Future<void> Function() onRemoveManaged;
  final Future<void> Function(String text) onAddIdea;
  final Future<void> Function(String ideaId) onDeleteIdea;
  final void Function(IdeaItem idea) onPopDraft;

  @override
  State<_SessionMoreSheet> createState() => _SessionMoreSheetState();
}

class _SessionMoreSheetState extends State<_SessionMoreSheet> {
  late int _tab;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _projectCtrl;
  late final TextEditingController _recapCtrl;
  late final TextEditingController _noteCtrl;
  late final TextEditingController _nextCtrl;
  final TextEditingController _ideaCtrl = TextEditingController();
  late String _priority;
  late List<IdeaItem> _ideas;
  bool _confirmRemove = false;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _titleCtrl = TextEditingController(text: widget.item.title);
    _projectCtrl = TextEditingController(text: widget.item.project);
    _recapCtrl = TextEditingController(text: widget.item.recapOneLine);
    _noteCtrl = TextEditingController(text: widget.item.currentStatusNote);
    _nextCtrl = TextEditingController(text: widget.item.suggestedNext);
    _priority = widget.item.priority;
    _ideas = List<IdeaItem>.from(widget.item.ideas);
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _projectCtrl.dispose();
    _recapCtrl.dispose();
    _noteCtrl.dispose();
    _nextCtrl.dispose();
    _ideaCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final used = widget.item.worker?.usedTokens ?? 0;
    final ctx = widget.item.worker?.contextSize ?? 0;
    final ratio = ctx > 0 ? (used / ctx).clamp(0.0, 1.0) : 0.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, bottomInset + 18),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text(
                    '会话管理',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment<int>(
                    value: 0,
                    label: Text('⚙️ 操作与信息'),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    label: Text('🧠 记忆 & 草稿箱'),
                  ),
                ],
                selected: <int>{_tab},
                onSelectionChanged: (sel) => setState(() => _tab = sel.first),
              ),
              const SizedBox(height: 12),
              if (_tab == 0) ...[
                if (ctx > 0) ...[
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgCard,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: MobileTheme.border),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Text(
                              '上下文占用',
                              style: TextStyle(
                                fontSize: 12,
                                color: MobileTheme.textSoft,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              '${(used / 1000).toStringAsFixed(1)}k / ${(ctx / 1000).toStringAsFixed(0)}k (${(ratio * 100).round()}%)',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: MobileTheme.accent,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: ratio,
                          minHeight: 5,
                          backgroundColor: MobileTheme.bgSubtle,
                          color: ratio > 0.85
                              ? MobileTheme.coral
                              : MobileTheme.accent,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.item.cwd.isNotEmpty) ...[
                  Material(
                    color: MobileTheme.bgCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                      side: BorderSide(color: MobileTheme.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        final nav = Navigator.of(context);
                        nav.pop();
                        nav.push(
                          MaterialPageRoute<void>(
                            builder: (_) => FileViewerPage(
                              api: widget.api,
                              targetPath: widget.item.cwd,
                              titleHint: widget.item.project.isNotEmpty
                                  ? widget.item.project
                                  : null,
                            ),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.folder_open_rounded,
                              size: 19,
                              color: MobileTheme.accent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '浏览当前工作目录',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: MobileTheme.text,
                                    ),
                                  ),
                                  Text(
                                    widget.item.cwd,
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
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: MobileTheme.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.onOpenHandoff != null ||
                    widget.onForkSession != null ||
                    widget.onOpenCodexGoal != null) ...[
                  Row(
                    children: [
                      if (widget.onOpenHandoff != null)
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              widget.onOpenHandoff!();
                            },
                            icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                            label: const Text('换引擎/接力'),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                            ),
                          ),
                        ),
                      if (widget.onOpenHandoff != null &&
                          widget.onForkSession != null)
                        const SizedBox(width: 8),
                      if (widget.onForkSession != null)
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              widget.onForkSession!();
                            },
                            icon: const Icon(Icons.call_split_rounded, size: 17),
                            label: const Text('分叉新会话'),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (widget.onOpenCodexGoal != null) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onOpenCodexGoal!();
                        },
                        icon: const Icon(Icons.flag_rounded, size: 17),
                        label: Text(
                          widget.item.worker?.goal != null
                              ? '编辑 Codex 目标进度'
                              : '设定 Codex 目标进度（Goal）',
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                ],
                if (widget.onOpenCollabSettings != null) ...[
                  Material(
                    color: widget.collabInfo?.isCollab == true
                        ? MobileTheme.amberBg
                        : MobileTheme.bgCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                      side: BorderSide(
                        color: widget.collabInfo?.isCollab == true
                            ? MobileTheme.amberBorder
                            : MobileTheme.border,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onOpenCollabSettings!();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.groups_rounded,
                              size: 19,
                              color: widget.collabInfo?.isCollab == true
                                  ? MobileTheme.amber
                                  : MobileTheme.accent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.collabInfo?.isCollab == true
                                        ? '👥 协作设置（当前：协作 Session）'
                                        : '👥 转换为协作 Session',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: MobileTheme.text,
                                    ),
                                  ),
                                  Text(
                                    widget.collabInfo?.isCollab == true
                                        ? '查看/复制邀请链接、管理署名与允许节点'
                                        : '生成共享房间链接，邀请中继好友一起对话',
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
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: MobileTheme.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(labelText: '标题'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _projectCtrl,
                        decoration: const InputDecoration(labelText: '项目'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 110,
                      child: DropdownButtonFormField<String>(
                        initialValue: _priority,
                        dropdownColor: MobileTheme.bgCard,
                        decoration: const InputDecoration(labelText: '优先级'),
                        items: const [
                          DropdownMenuItem(value: 'high', child: Text('高')),
                          DropdownMenuItem(value: 'normal', child: Text('普通')),
                          DropdownMenuItem(value: 'low', child: Text('低')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _priority = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () async {
                    await widget.onPatchMemory(
                      title: _titleCtrl.text.trim(),
                      project: _projectCtrl.text.trim(),
                      priority: _priority,
                    );
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileTheme.accent,
                    foregroundColor: MobileTheme.onAccent,
                  ),
                  child: const Text('保存元数据'),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () async {
                        Navigator.of(context).pop();
                        await widget.onToggleWake();
                      },
                      child: Text(
                        widget.item.isHibernated ? '⚡ 唤醒回活跃区' : '💤 休眠（放一放）',
                      ),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: MobileTheme.coral,
                        side: BorderSide(color: MobileTheme.coralBorder),
                      ),
                      onPressed: () async {
                        if (!_confirmRemove) {
                          setState(() => _confirmRemove = true);
                          return;
                        }
                        Navigator.of(context).pop();
                        await widget.onRemoveManaged();
                      },
                      child: Text(_confirmRemove ? '再点确认移出列表' : '🗑 移出列表'),
                    ),
                  ],
                ),
              ] else ...[
                TextField(
                  controller: _recapCtrl,
                  decoration: const InputDecoration(labelText: '一句话备忘'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _noteCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: '当前现状备注'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nextCtrl,
                  decoration: const InputDecoration(labelText: '下一步计划'),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () async {
                    await widget.onPatchMemory(
                      recapOneLine: _recapCtrl.text.trim(),
                      currentStatusNote: _noteCtrl.text.trim(),
                      suggestedNext: _nextCtrl.text.trim(),
                    );
                    if (context.mounted) Navigator.of(context).pop();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileTheme.accent,
                    foregroundColor: MobileTheme.onAccent,
                  ),
                  child: const Text('保存会话记忆'),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ideaCtrl,
                        decoration: const InputDecoration(
                          hintText: '新增草稿或想法…',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        final t = _ideaCtrl.text.trim();
                        if (t.isEmpty) return;
                        await widget.onAddIdea(t);
                        _ideaCtrl.clear();
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      child: const Text('添加'),
                    ),
                  ],
                ),
                if (_ideas.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  ..._ideas.map((idea) {
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(idea.text, style: const TextStyle(fontSize: 13)),
                      subtitle: Text(
                        idea.statusLabel,
                        style: TextStyle(
                          fontSize: 11,
                          color: MobileTheme.accent,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(
                              Icons.edit_note_rounded,
                              size: 18,
                              color: MobileTheme.accent,
                            ),
                            onPressed: () {
                              Navigator.of(context).pop();
                              widget.onPopDraft(idea);
                            },
                          ),
                          IconButton(
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: MobileTheme.coral,
                            ),
                            onPressed: () async {
                              await widget.onDeleteIdea(idea.id);
                              if (!mounted) return;
                              setState(() {
                                _ideas.removeWhere((x) => x.id == idea.id);
                              });
                            },
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 原生会话接力（同引擎 / 跨引擎 Handoff）抽屉，支持后台任务轮询与一键跳转新会话。
class _SessionHandoffSheet extends StatefulWidget {
  const _SessionHandoffSheet({
    required this.api,
    required this.item,
    this.snapshot,
    this.initialTargetEngine,
  });

  final SwarmApiClient api;
  final ManagedWorkItem item;
  final DashboardSnapshot? snapshot;
  final String? initialTargetEngine;

  @override
  State<_SessionHandoffSheet> createState() => _SessionHandoffSheetState();
}

class _SessionHandoffSheetState extends State<_SessionHandoffSheet> {
  late String _targetEngine;
  String _targetModel = '';
  bool _hibernateOld = true;
  bool _directFallback = false;
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _focusCtrl = TextEditingController();
  bool _submitting = false;
  HandoffJobState? _job;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    final engines = _availableEngines();
    final preferred = widget.initialTargetEngine?.trim().toLowerCase() ?? '';
    if (preferred.isNotEmpty && engines.contains(preferred)) {
      _targetEngine = preferred;
    } else if (engines.contains(widget.item.sourceType.toLowerCase())) {
      _targetEngine = widget.item.sourceType.toLowerCase();
    } else {
      _targetEngine = engines.isNotEmpty ? engines.first : widget.item.sourceType;
    }
    _titleCtrl.text = '${widget.item.title} · 续';
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _titleCtrl.dispose();
    _focusCtrl.dispose();
    super.dispose();
  }

  List<String> _availableEngines() {
    final list = widget.snapshot?.workSessionEngines() ??
        const <EngineRegistryEntry>[];
    if (list.isNotEmpty) {
      return list.map((e) => e.id).toList(growable: false);
    }
    return const <String>['agy', 'codex', 'opencode', 'kiro'];
  }

  String _engineLabel(String id) =>
      widget.snapshot?.engineDisplayName(id) ??
      EngineRegistryEntry.fallbackName(id);

  Future<void> _startHandoff() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      final job = await widget.api.startManagedHandoff(
        workId: widget.item.workId,
        targetEngine: _targetEngine,
        targetModel: _targetModel,
        newTitle: _titleCtrl.text.trim(),
        nextFocus: _focusCtrl.text.trim(),
        hibernateOld: _hibernateOld,
        directFallback: _directFallback,
      );
      if (!mounted) return;
      setState(() => _job = job);
      if (job.isDone && job.newWorkId.isNotEmpty) {
        TopToast.show(context, '交接已完成，正在进入新会话');
        Navigator.of(context).pop(job.newWorkId);
        return;
      }
      if (job.isRunning && job.jobId.isNotEmpty) {
        _pollTimer?.cancel();
        _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
          unawaited(_pollJob(job.jobId));
        });
      } else {
        setState(() => _submitting = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      TopToast.show(context, '启动交接失败：$e', isError: true);
    }
  }

  Future<void> _pollJob(String jobId) async {
    try {
      final next = await widget.api.fetchHandoffJob(jobId);
      if (!mounted) return;
      setState(() => _job = next);
      if (!next.isRunning) {
        _pollTimer?.cancel();
        setState(() => _submitting = false);
        if (next.isDone && next.newWorkId.isNotEmpty) {
          TopToast.show(context, '交接完成！');
        } else if (next.isFailed) {
          TopToast.show(
            context,
            '交接失败：${next.error.isNotEmpty ? next.error : next.message}',
            isError: true,
          );
        }
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final engines = _availableEngines();
    final models = widget.snapshot?.modelsForEngine(_targetEngine) ??
        const <CatalogOption>[];
    final job = _job;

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
                '会话接力（同引擎 / 跨引擎）',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '将当前上下文整理为标准交接文档并启动新会话继续工作，不丢失历史记忆。',
                style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
              ),
              const SizedBox(height: 12),
              Text(
                '目标引擎',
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
                children: engines.map((eng) {
                  final sel = _targetEngine == eng;
                  return ChoiceChip(
                    label: Text(
                      eng == widget.item.sourceType.toLowerCase()
                          ? '${_engineLabel(eng)} (原引擎)'
                          : _engineLabel(eng),
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: sel,
                    onSelected: _submitting
                        ? null
                        : (_) => setState(() {
                              _targetEngine = eng;
                              _targetModel = '';
                            }),
                  );
                }).toList(growable: false),
              ),
              if (models.isNotEmpty) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue:
                      models.any((m) => m.id == _targetModel) ? _targetModel : '',
                  decoration: const InputDecoration(
                    labelText: '目标模型（可选）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem<String>(
                      value: '',
                      child: Text('跟随目标引擎默认模型'),
                    ),
                    ...models.map(
                      (m) => DropdownMenuItem<String>(
                        value: m.id,
                        child: Text(
                          m.label,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: _submitting
                      ? null
                      : (v) => setState(() => _targetModel = v ?? ''),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _titleCtrl,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: '新会话标题',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _focusCtrl,
                enabled: !_submitting,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '交接给下一棒的重点（可选）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              Material(
                color: Colors.transparent,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('交接后自动休眠旧会话',
                          style: TextStyle(fontSize: 13)),
                      value: _hibernateOld,
                      onChanged: _submitting
                          ? null
                          : (v) => setState(() => _hibernateOld = v),
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('旧会话报错时直接从本地历史摘要接力',
                          style: TextStyle(fontSize: 13)),
                      value: _directFallback,
                      onChanged: _submitting
                          ? null
                          : (v) => setState(() => _directFallback = v),
                    ),
                  ],
                ),
              ),
              if (job != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: job.isFailed
                        ? MobileTheme.coralBg
                        : job.isDone
                            ? MobileTheme.jadeBg
                            : MobileTheme.accentBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      if (job.isRunning) ...[
                        SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: MobileTheme.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          job.isDone
                              ? '交接完成：${job.newTitle.isNotEmpty ? job.newTitle : '已创建接力会话'}'
                              : job.isFailed
                                  ? '交接失败：${job.error.isNotEmpty ? job.error : job.message}'
                                  : '交接进行中${job.message.isNotEmpty ? ' · ${job.message}' : '…'}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: job.isFailed
                                ? MobileTheme.coral
                                : job.isDone
                                    ? MobileTheme.jade
                                    : MobileTheme.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (job != null && job.isDone && job.newWorkId.isNotEmpty)
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(job.newWorkId),
                  icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                  label: const Text('立即进入新会话'),
                )
              else
                FilledButton(
                  onPressed: _submitting ? null : _startHandoff,
                  child: Text(_submitting ? '正在生成交接文档并启动新会话…' : '开始接力'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
