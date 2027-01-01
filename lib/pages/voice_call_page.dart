import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../core/voice_call_engine.dart';
import '../models/swarm_models.dart';
import '../models/voice_call_models.dart';
import '../widgets/brand_avatar.dart';
import '../widgets/top_toast.dart';

enum VoiceCallPhase {
  idle,
  listening,
  thinking,
  speaking,
}

class VoiceCallResult {
  const VoiceCallResult({
    required this.hadTurns,
    this.summarizing = false,
  });

  final bool hadTurns;
  final bool summarizing;
}

class _TtsQueueItem {
  _TtsQueueItem({
    required this.text,
    required this.audioFuture,
  });

  final String text;
  final Future<Uint8List?> audioFuture;
}

/// 100% 原生全屏助理语音通话页（对接 Swarmunity `/api/voice/*` 专线 + Android 原生音频引擎）：
/// - 支持「车载点按」与「智能免提（自适应底噪 VAD）」双模式；
/// - 16kHz 原生 PCM/WAV 收音（开启硬件回声消除/降噪）+ 原生队列流式播报（免疫浏览器自动播放限制）；
/// - 支持蓝牙/外放/听筒智能路由、通话期间屏幕常亮、随时一键打断、挂断自动生成一段话小结。
class VoiceCallPage extends StatefulWidget {
  const VoiceCallPage({
    super.key,
    required this.api,
    required this.brand,
    this.availableModels = const <CatalogOption>[],
    this.engine,
  });

  final SwarmApiClient api;
  final BrandInfo brand;
  final List<CatalogOption> availableModels;
  final VoiceCallEngine? engine;

  @override
  State<VoiceCallPage> createState() => _VoiceCallPageState();
}

class _VoiceCallPageState extends State<VoiceCallPage>
    with WidgetsBindingObserver {
  late final VoiceCallEngine _engine;
  StreamSubscription<VoiceCallAudioEvent>? _eventSub;
  final ScrollController _captionScrollCtrl = ScrollController();

  VoiceConfig _voiceCfg = const VoiceConfig();
  VoiceCallPhase _phase = VoiceCallPhase.idle;
  String _inputMode = 'tap'; // tap | handsfree
  bool _muted = false;
  bool _speakerOn = true;
  bool _externalHeadset = false;
  bool _keepAliveInBg = true;
  double _micLevel = 0.0;
  bool _vadSpeaking = false;

  String _lastUserLine = '';
  String _aiCaption = '';
  String _waitHint = '';
  String _errorNote = '';
  String _voiceStatusDetail = '';

  bool _voiceRunning = false;
  bool _activeTurn = false;
  int _activeTurnSeq = 0;
  int _voiceTurnsCount = 0;
  int _consumedChars = 0;
  bool _hangingUp = false;

  Timer? _statePollTimer;
  bool _pollingState = false;
  Timer? _handsfreeAutoTimer;

  // 串行流式 TTS 播报管线（并行预取 MP3，按序交给原生 MediaPlayer 播报）
  final List<_TtsQueueItem> _ttsQueue = <_TtsQueueItem>[];
  bool _ttsPlaying = false;
  int _ttsGen = 0;
  int _nextPlaybackId = 1;
  int _activePlaybackId = -1;
  Completer<String?>? _playbackCompleter;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _engine = widget.engine ?? NativeVoiceCallEngineBridge();
    _eventSub = _engine.events.listen(_handleAudioEvent);
    _initSession();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statePollTimer?.cancel();
    _handsfreeAutoTimer?.cancel();
    _stopTtsPlayback(notifyNative: true);
    _eventSub?.cancel();
    unawaited(_engine.exitSession());
    _captionScrollCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      // 开启「锁屏保活」时交由 Android 麦克风前台服务持续通话，不中断收音与播报
      if (!_keepAliveInBg && _phase == VoiceCallPhase.listening) {
        unawaited(_engine.pauseCapture());
        if (mounted) {
          setState(() {
            _phase = VoiceCallPhase.idle;
            _vadSpeaking = false;
            _micLevel = 0.0;
          });
        }
      }
    }
  }

  Future<void> _initSession() async {
    final route = await _engine.enterSession(
      speakerOn: _speakerOn,
      keepAliveInBackground: _keepAliveInBg,
    );
    if (mounted) {
      setState(() {
        _speakerOn = route.speakerOn;
        _externalHeadset = route.externalHeadset;
      });
    }
    unawaited(widget.api.warmVoiceSession());
    try {
      final cfg = await widget.api.fetchVoiceConfig();
      if (!mounted) return;
      setState(() {
        _voiceCfg = cfg;
        _inputMode = cfg.effectiveMobileInputMode;
      });
    } catch (_) {}
  }

  void _handleAudioEvent(VoiceCallAudioEvent ev) {
    if (!mounted) return;
    switch (ev.type) {
      case 'level':
        final next = (ev.level ?? 0.0).clamp(0.0, 1.0);
        setState(() {
          _micLevel = _micLevel * 0.55 + next * 0.45;
        });
        break;
      case 'vad_speech':
        final active = ev.vadActive == true;
        if (active != _vadSpeaking) {
          setState(() {
            _vadSpeaking = active;
            if (_phase == VoiceCallPhase.listening &&
                _inputMode == 'handsfree') {
              _waitHint = active
                  ? '听着呢，说完停顿 1 秒自动发…'
                  : '免提待命中，直接开口说…';
            }
          });
        }
        break;
      case 'wav_ready':
        final bytes = ev.wavBytes;
        if (bytes != null && bytes.isNotEmpty) {
          setState(() {
            _vadSpeaking = false;
            _micLevel = 0.0;
          });
          unawaited(_submitWavBytes(bytes));
        }
        break;
      case 'playback_done':
        if (ev.playbackId == _activePlaybackId &&
            _playbackCompleter != null &&
            !_playbackCompleter!.isCompleted) {
          _playbackCompleter!.complete(ev.error);
        }
        break;
      case 'capture_error':
        setState(() {
          _phase = VoiceCallPhase.idle;
          _vadSpeaking = false;
          _micLevel = 0.0;
          _errorNote = ev.error ?? '麦克风采集异常，请重试';
        });
        break;
      case 'media_button':
        unawaited(_handleMainPadTap());
        break;
      case 'hangup_requested':
        unawaited(_handleHangup());
        break;
      default:
        break;
    }
  }

  void _playCueIfEnabled(String kind) {
    if (!_voiceCfg.beepEnabled) return;
    unawaited(_engine.playCue(kind));
  }

  void _scrollCaptionsToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_captionScrollCtrl.hasClients) return;
      _captionScrollCtrl.animateTo(
        _captionScrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  void _syncStatePolling(bool running) {
    if (running) {
      _statePollTimer ??= Timer.periodic(
        const Duration(milliseconds: 220),
        (_) => unawaited(_pollVoiceState()),
      );
    } else {
      _statePollTimer?.cancel();
      _statePollTimer = null;
    }
  }

  Future<void> _pollVoiceState() async {
    if (_pollingState || !mounted || !_voiceRunning) return;
    _pollingState = true;
    try {
      final st = await widget.api.fetchVoiceState();
      if (!mounted) return;
      _applyVoiceState(st);
    } catch (_) {
    } finally {
      _pollingState = false;
    }
  }

  void _applyVoiceState(VoiceLiveState st) {
    final nextSeq = math.max(_activeTurnSeq, st.turnSeq);
    setState(() {
      _voiceRunning = st.running;
      _voiceStatusDetail = st.statusDetail;
      _voiceTurnsCount = math.max(_voiceTurnsCount, st.turnsCount);
      _activeTurnSeq = nextSeq;
      if (st.transcribedText.isNotEmpty) {
        _lastUserLine = st.transcribedText;
      }
      if (st.lastError.isNotEmpty) {
        _errorNote = st.lastError;
      }
    });
    _syncStatePolling(st.running);

    if (!_activeTurn) return;

    final streamMsg = st.streamingMessage;
    if (streamMsg != null && streamMsg.content.isNotEmpty) {
      final full = streamMsg.content;
      if (full != _aiCaption) {
        setState(() => _aiCaption = full);
        _scrollCaptionsToBottom();
      }
      final batch = extractSpeakableChunks(
        full,
        _consumedChars,
        isFinal: false,
      );
      if (batch.chunks.isNotEmpty) {
        _consumedChars = batch.nextConsumed;
        for (final seg in batch.chunks) {
          _enqueueTtsSentence(seg);
        }
      }
      return;
    }

    final lastReply = st.lastReply;
    if (!st.running &&
        lastReply != null &&
        (lastReply.turnSeq == 0 || lastReply.turnSeq == _activeTurnSeq)) {
      final full = lastReply.content;
      if (full.isNotEmpty && full != _aiCaption) {
        setState(() => _aiCaption = full);
        _scrollCaptionsToBottom();
      }
      if (!lastReply.error && full.isNotEmpty) {
        final batch = extractSpeakableChunks(
          full,
          _consumedChars,
          isFinal: true,
        );
        if (batch.chunks.isNotEmpty) {
          _consumedChars = batch.nextConsumed;
          for (final seg in batch.chunks) {
            _enqueueTtsSentence(seg);
          }
        }
      } else if (lastReply.error && full.isNotEmpty) {
        setState(() => _errorNote = full);
      }

      if (!_ttsPlaying && _ttsQueue.isEmpty) {
        _finishActiveTurnAndMaybeResumeHandsfree();
      }
    }
  }

  void _finishActiveTurnAndMaybeResumeHandsfree() {
    _activeTurn = false;
    if (!mounted) return;
    setState(() {
      _phase = VoiceCallPhase.idle;
      _waitHint = '';
    });
    if (_inputMode == 'handsfree' && !_muted) {
      _handsfreeAutoTimer?.cancel();
      _handsfreeAutoTimer = Timer(const Duration(milliseconds: 320), () {
        if (!mounted ||
            _muted ||
            _inputMode != 'handsfree' ||
            _phase != VoiceCallPhase.idle ||
            _voiceRunning) {
          return;
        }
        unawaited(_startListening());
      });
    }
  }

  void _stopTtsPlayback({bool notifyNative = true}) {
    _ttsGen++;
    _ttsPlaying = false;
    _ttsQueue.clear();
    _activePlaybackId = -1;
    final comp = _playbackCompleter;
    _playbackCompleter = null;
    if (comp != null && !comp.isCompleted) {
      comp.complete(null);
    }
    if (notifyNative) {
      unawaited(_engine.stopPlayback());
    }
  }

  void _enqueueTtsSentence(String sentenceText) {
    final clean = sentenceText.trim();
    if (clean.isEmpty) return;
    final myGen = _ttsGen;
    final cfg = _voiceCfg;

    final audioFuture = widget.api
        .synthesizeVoiceTts(
          text: clean,
          voice: cfg.voice,
          rate: cfg.rate,
          pitch: cfg.pitch,
        )
        .then<Uint8List?>((bytes) {
      if (!mounted || _ttsGen != myGen || bytes.isEmpty) return null;
      return bytes;
    }).catchError((Object err) {
      if (mounted && _ttsGen == myGen) {
        setState(() => _errorNote = '语音合成失败：$err');
      }
      return null;
    });

    _ttsQueue.add(_TtsQueueItem(text: clean, audioFuture: audioFuture));
    unawaited(_drainTtsQueue());
  }

  Future<void> _drainTtsQueue() async {
    if (_ttsPlaying) return;
    _ttsPlaying = true;
    final myGen = _ttsGen;

    try {
      while (_ttsQueue.isNotEmpty && _ttsGen == myGen && mounted) {
        final item = _ttsQueue.removeAt(0);
        final bytes = await item.audioFuture;
        if (!mounted || _ttsGen != myGen || bytes == null || bytes.isEmpty) {
          continue;
        }

        // 播报期间严格暂停麦克风采集，杜绝扬声器回声自触发
        await _engine.pauseCapture();
        if (!mounted || _ttsGen != myGen) break;

        setState(() {
          _phase = VoiceCallPhase.speaking;
          _waitHint = '';
          _vadSpeaking = false;
          _micLevel = 0.0;
        });

        final pid = _nextPlaybackId++;
        final completer = Completer<String?>();
        _activePlaybackId = pid;
        _playbackCompleter = completer;

        final started = await _engine.playAudioBytes(bytes, playbackId: pid);
        if (!started) {
          if (_playbackCompleter == completer) {
            _playbackCompleter = null;
            _activePlaybackId = -1;
          }
          continue;
        }

        // 单句最多等待 60 秒防止极端系统播放器回调丢失卡死队列
        final err = await completer.future.timeout(
          const Duration(seconds: 60),
          onTimeout: () => null,
        );
        if (_playbackCompleter == completer) {
          _playbackCompleter = null;
          _activePlaybackId = -1;
        }
        if (err != null && err.isNotEmpty && mounted && _ttsGen == myGen) {
          setState(() => _errorNote = '播报异常：$err');
        }
      }
    } finally {
      _ttsPlaying = false;
      if (_ttsQueue.isNotEmpty && _ttsGen == myGen && mounted) {
        unawaited(_drainTtsQueue());
      } else if (_ttsGen == myGen &&
          mounted &&
          !_voiceRunning &&
          _activeTurn) {
        _finishActiveTurnAndMaybeResumeHandsfree();
      }
    }
  }

  Future<void> _startListening() async {
    if (!mounted || _muted) return;
    _handsfreeAutoTimer?.cancel();

    final granted = await _engine.ensureMicrophonePermission();
    if (!mounted) return;
    if (!granted) {
      setState(() {
        _phase = VoiceCallPhase.idle;
        _errorNote = '未获得麦克风权限，请在系统设置中允许录音后重试';
      });
      return;
    }

    setState(() {
      _errorNote = '';
      _vadSpeaking = false;
      _micLevel = 0.0;
    });

    final ok = await _engine.startCapture(
      mode: _inputMode == 'handsfree' ? 'vad' : 'tap',
    );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _phase = VoiceCallPhase.idle;
        _errorNote = '无法打开手机麦克风，请确认没有被其他通话或录音占用';
      });
      return;
    }

    setState(() {
      _phase = VoiceCallPhase.listening;
      _waitHint = _inputMode == 'handsfree'
          ? '免提已开启，直接开口说话（停顿 1 秒自动发）…'
          : '正在录音… 说完再点一下下方大区发送';
    });
  }

  Future<void> _submitWavBytes(Uint8List wavBytes) async {
    if (!mounted) return;
    if (wavBytes.length < 3200) {
      setState(() {
        _phase = VoiceCallPhase.idle;
        _waitHint = '声音太短了，再说一遍吧';
      });
      return;
    }

    _stopTtsPlayback(notifyNative: true);
    _playCueIfEnabled('sent');
    _consumedChars = 0;
    _activeTurn = true;

    setState(() {
      _errorNote = '';
      _waitHint = '正在听你说…';
      _lastUserLine = '语音已发出';
      _aiCaption = '';
      _phase = VoiceCallPhase.thinking;
    });

    try {
      final st = await widget.api.sendVoiceTurnAudio(
        wavBytes,
        fileName: 'voice-${DateTime.now().millisecondsSinceEpoch}.wav',
      );
      if (!mounted) return;
      if (st.empty) {
        _activeTurn = false;
        setState(() {
          _phase = VoiceCallPhase.idle;
          _waitHint = '没听清刚才那句，再说一遍吧';
        });
        return;
      }
      _applyVoiceState(st);
    } catch (e) {
      if (!mounted) return;
      _activeTurn = false;
      setState(() {
        _phase = VoiceCallPhase.idle;
        _waitHint = '';
        _errorNote = '发送语音失败：$e';
      });
    }
  }

  Future<void> _handleInterrupt({required bool andListen}) async {
    HapticFeedback.lightImpact();
    _handsfreeAutoTimer?.cancel();
    _playCueIfEnabled('interrupt');
    _activeTurn = false;
    _stopTtsPlayback(notifyNative: true);
    await _engine.pauseCapture();
    if (_voiceRunning) {
      unawaited(
        widget.api.cancelVoiceTurn().then((st) {
          if (mounted) _applyVoiceState(st);
        }).catchError((_) {}),
      );
    }
    if (!mounted) return;
    setState(() {
      _waitHint = '';
      _vadSpeaking = false;
      _micLevel = 0.0;
      _phase = VoiceCallPhase.idle;
    });
    if (andListen && !_muted) {
      await _startListening();
    }
  }

  Future<void> _handleMainPadTap() async {
    HapticFeedback.mediumImpact();

    // 1) 播报或思考中 -> 0ms 立刻打断并开麦
    if (_phase == VoiceCallPhase.speaking ||
        _phase == VoiceCallPhase.thinking) {
      await _handleInterrupt(andListen: true);
      return;
    }

    // 2) 正在录音 -> 立刻打包发送
    if (_phase == VoiceCallPhase.listening) {
      final clip = await _engine.stopCaptureAndGetWav();
      if (!mounted) return;
      if (clip != null && clip.bytes.length >= 3200) {
        await _submitWavBytes(clip.bytes);
      } else {
        setState(() {
          _phase = VoiceCallPhase.idle;
          _waitHint = '刚才还没录到声音，点一下重说吧';
        });
      }
      return;
    }

    // 3) 待机 -> 解除静音并开麦
    if (_muted) {
      setState(() => _muted = false);
    }
    _playCueIfEnabled('start');
    await _startListening();
  }

  Future<void> _switchInputMode(String nextMode) async {
    if (nextMode == _inputMode) return;
    HapticFeedback.selectionClick();
    _handsfreeAutoTimer?.cancel();
    await _engine.pauseCapture();
    if (!mounted) return;
    setState(() {
      _inputMode = nextMode;
      _waitHint = '';
      _errorNote = '';
      _vadSpeaking = false;
      _micLevel = 0.0;
      if (_phase == VoiceCallPhase.listening) {
        _phase = VoiceCallPhase.idle;
      }
    });
    unawaited(_saveVoicePatch(<String, dynamic>{'input_mode': nextMode}));
  }

  Future<void> _toggleSpeaker() async {
    HapticFeedback.selectionClick();
    final next = !_speakerOn;
    final route = await _engine.setSpeaker(next);
    if (!mounted) return;
    setState(() {
      _speakerOn = route.speakerOn;
      _externalHeadset = route.externalHeadset;
    });
    if (route.externalHeadset) {
      TopToast.show(context, '已连接耳机/蓝牙，音频自动走耳机');
    } else {
      TopToast.show(context, route.speakerOn ? '已切换至扬声器外放' : '已切换至听筒模式');
    }
  }

  Future<void> _toggleKeepAliveInBg() async {
    HapticFeedback.selectionClick();
    final next = !_keepAliveInBg;
    final applied = await _engine.setKeepAliveInBackground(next);
    if (!mounted) return;
    setState(() => _keepAliveInBg = applied);
    TopToast.show(
      context,
      applied ? '已开启锁屏继续通话（支持蓝牙/线控按键）' : '已关闭锁屏保活（切后台时暂停收音）',
    );
  }

  Future<void> _toggleMute() async {
    HapticFeedback.selectionClick();
    final next = !_muted;
    setState(() => _muted = next);
    if (next) {
      _handsfreeAutoTimer?.cancel();
      await _engine.pauseCapture();
      if (mounted && _phase == VoiceCallPhase.listening) {
        setState(() {
          _phase = VoiceCallPhase.idle;
          _vadSpeaking = false;
          _micLevel = 0.0;
          _waitHint = '';
        });
      }
    } else if (_inputMode == 'handsfree' && _phase == VoiceCallPhase.idle) {
      await _startListening();
    }
  }

  void _replayLastReply() {
    final text = _aiCaption.trim();
    if (text.isEmpty || _phase == VoiceCallPhase.thinking) return;
    HapticFeedback.lightImpact();
    _stopTtsPlayback(notifyNative: true);
    _activeTurn = true;
    _enqueueTtsSentence(text);
  }

  Future<VoiceConfig?> _saveVoicePatch(Map<String, dynamic> patch) async {
    try {
      final updated = await widget.api.patchVoiceConfig(patch);
      if (mounted) {
        setState(() => _voiceCfg = updated);
      }
      return updated;
    } catch (e) {
      if (mounted) {
        TopToast.show(context, '保存语音设置失败：$e', isError: true);
      }
      return null;
    }
  }

  Future<void> _previewVoice(VoiceCatalogItem item) async {
    _stopTtsPlayback(notifyNative: true);
    final text = item.sample.isNotEmpty
        ? item.sample
        : '好呀，路上慢点开，电脑那边我帮你盯着呢。';
    final bytes = await widget.api.synthesizeVoiceTts(
      text: text,
      voice: item.id,
      rate: _voiceCfg.rate.isNotEmpty ? _voiceCfg.rate : item.defaultRate,
      pitch: _voiceCfg.pitch,
    );
    if (!mounted || bytes.isEmpty) return;
    final pid = _nextPlaybackId++;
    final comp = Completer<String?>();
    _activePlaybackId = pid;
    _playbackCompleter = comp;
    final ok = await _engine.playAudioBytes(bytes, playbackId: pid);
    if (ok) {
      await comp.future.timeout(
        const Duration(seconds: 25),
        onTimeout: () => null,
      );
    }
    if (_playbackCompleter == comp) {
      _playbackCompleter = null;
      _activePlaybackId = -1;
    }
  }

  Future<void> _openVoiceSettingsSheet() async {
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _VoiceSettingsSheet(
        initialConfig: _voiceCfg,
        availableModels: widget.availableModels,
        onPatch: _saveVoicePatch,
        onPreviewVoice: _previewVoice,
      ),
    );
  }

  Future<void> _handleHangup() async {
    if (_hangingUp) return;
    _hangingUp = true;
    HapticFeedback.mediumImpact();

    final hadTurns = _voiceTurnsCount > 0 || _activeTurn || _voiceRunning;
    _activeTurn = false;
    _statePollTimer?.cancel();
    _handsfreeAutoTimer?.cancel();
    _stopTtsPlayback(notifyNative: true);
    await _engine.exitSession();

    var summarizing = false;
    if (hadTurns) {
      try {
        final res = await widget.api.endVoiceCall();
        summarizing = res['summarizing'] == true;
      } catch (_) {}
    }

    if (mounted) {
      Navigator.of(context).pop(
        VoiceCallResult(hadTurns: hadTurns, summarizing: summarizing),
      );
    }
  }

  String get _statusHeadline {
    switch (_phase) {
      case VoiceCallPhase.listening:
        if (_inputMode == 'handsfree') {
          return _vadSpeaking ? '正在收音中…' : '免提监听中，直接开口说';
        }
        return '录音中，说完点下方发送';
      case VoiceCallPhase.thinking:
        return _voiceStatusDetail.isNotEmpty
            ? _voiceStatusDetail
            : '正在想怎么回你…';
      case VoiceCallPhase.speaking:
        return '${widget.brand.name}正在说…';
      case VoiceCallPhase.idle:
        if (_muted) return '麦克风已静音';
        return _inputMode == 'handsfree' ? '点下方开启免提监听' : '点下方大区开始说话';
    }
  }

  String get _mainPadTitle {
    switch (_phase) {
      case VoiceCallPhase.speaking:
        return '点一下打断并说话';
      case VoiceCallPhase.thinking:
        return '点一下打断重说';
      case VoiceCallPhase.listening:
        return '说完了 · 立刻发送';
      case VoiceCallPhase.idle:
        return _inputMode == 'handsfree' ? '点一下开启免提' : '点一下开始说话';
    }
  }

  IconData get _mainPadIcon {
    switch (_phase) {
      case VoiceCallPhase.speaking:
      case VoiceCallPhase.thinking:
        return Icons.pan_tool_rounded;
      case VoiceCallPhase.listening:
        return Icons.arrow_upward_rounded;
      case VoiceCallPhase.idle:
        return Icons.mic_rounded;
    }
  }

  Color get _phaseAccent {
    switch (_phase) {
      case VoiceCallPhase.listening:
        return _vadSpeaking || _inputMode == 'tap'
            ? MobileTheme.coral
            : MobileTheme.jade;
      case VoiceCallPhase.thinking:
        return MobileTheme.amber;
      case VoiceCallPhase.speaking:
        return MobileTheme.accent;
      case VoiceCallPhase.idle:
        return MobileTheme.accent;
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final isDark = MobileTheme.isDark;
    final activeVoice = _voiceCfg.activeVoiceItem;
    final voiceLabel = activeVoice != null
        ? '${activeVoice.name} (${_voiceCfg.rate})'
        : _voiceCfg.voice;
    final modelPart = _voiceCfg.effectiveVoiceModel.isNotEmpty
        ? ' · ${_voiceCfg.effectiveVoiceModel}'
        : '';
    final orbScale = _phase == VoiceCallPhase.listening
        ? 1.0 + _micLevel * 0.24
        : _phase == VoiceCallPhase.speaking
            ? 1.07
            : 1.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleHangup());
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: MobileTheme.bg,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        ),
        child: Scaffold(
          backgroundColor: MobileTheme.bg,
          body: SafeArea(
            child: Column(
              children: [
                // ── 顶部栏：助理信息 + 音色设置 + 挂断 ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 14, 8),
                  child: Row(
                    children: [
                      BrandAvatar(
                        api: widget.api,
                        brand: widget.brand,
                        size: 38,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${widget.brand.name} · 语音通话',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.text,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              '$voiceLabel$modelPart',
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
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: _toggleKeepAliveInBg,
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _keepAliveInBg
                                ? MobileTheme.jade.withValues(alpha: 0.14)
                                : MobileTheme.bgSubtle,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: _keepAliveInBg
                                  ? MobileTheme.jade.withValues(alpha: 0.45)
                                  : MobileTheme.border,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _keepAliveInBg
                                    ? Icons.lock_open_rounded
                                    : Icons.lock_outline_rounded,
                                size: 13.5,
                                color: _keepAliveInBg
                                    ? MobileTheme.jade
                                    : MobileTheme.textMuted,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '锁屏保活',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: _keepAliveInBg
                                      ? MobileTheme.jade
                                      : MobileTheme.textSoft,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      OutlinedButton.icon(
                        onPressed: _openVoiceSettingsSheet,
                        icon: Icon(
                          Icons.tune_rounded,
                          size: 15,
                          color: MobileTheme.textSoft,
                        ),
                        label: Text(
                          '音色',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: MobileTheme.text,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 6,
                          ),
                          side: BorderSide(color: MobileTheme.border),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // ── 双模式分段切换：车载点按 / 智能免提 ──
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(3.5),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgSubtle,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Row(
                      children: [
                        _ModeTabButton(
                          label: '车载点按',
                          icon: Icons.touch_app_rounded,
                          active: _inputMode == 'tap',
                          onTap: () => _switchInputMode('tap'),
                        ),
                        _ModeTabButton(
                          label: '智能免提',
                          icon: Icons.hearing_rounded,
                          active: _inputMode == 'handsfree',
                          onTap: () => _switchInputMode('handsfree'),
                        ),
                      ],
                    ),
                  ),
                ),

                // ── 中央舞台：动态呼吸头像球 + 状态与实时双向字幕 ──
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                    child: Column(
                      children: [
                        const SizedBox(height: 8),
                        AnimatedScale(
                          scale: orbScale,
                          duration: const Duration(milliseconds: 140),
                          curve: Curves.easeOut,
                          child: Container(
                            width: 114,
                            height: 114,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _phaseAccent.withValues(
                                alpha: _phase == VoiceCallPhase.idle
                                    ? 0.10
                                    : 0.18,
                              ),
                              border: Border.all(
                                color: _phaseAccent.withValues(
                                  alpha: _phase == VoiceCallPhase.idle
                                      ? 0.25
                                      : 0.65,
                                ),
                                width: _phase == VoiceCallPhase.idle ? 1.5 : 2.5,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: ClipOval(
                              child: BrandAvatar(
                                api: widget.api,
                                brand: widget.brand,
                                size: 92,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _statusHeadline,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.text,
                          ),
                        ),
                        if (_waitHint.isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            _waitHint,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                        ],
                        if (_errorNote.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: MobileTheme.coralBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: MobileTheme.coralBorder),
                            ),
                            child: Text(
                              _errorNote,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: MobileTheme.coral,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Expanded(
                          child: (_lastUserLine.isEmpty && _aiCaption.isEmpty)
                              ? Center(
                                  child: Text(
                                    '原生硬件降噪与独立语音专线已就绪\n通话内容不刷屏文字记录，挂断自动生成小结',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.55,
                                      color: MobileTheme.textMuted,
                                    ),
                                  ),
                                )
                              : ListView(
                                  controller: _captionScrollCtrl,
                                  padding: const EdgeInsets.only(bottom: 8),
                                  children: [
                                    if (_lastUserLine.isNotEmpty)
                                      _CaptionCard(
                                        tag: '你',
                                        text: _lastUserLine,
                                        accent: MobileTheme.textSoft,
                                        bgColor: MobileTheme.bgSubtle,
                                      ),
                                    if (_aiCaption.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      _CaptionCard(
                                        tag: widget.brand.name,
                                        text: _aiCaption,
                                        accent: MobileTheme.accent,
                                        bgColor: MobileTheme.bgCard,
                                      ),
                                    ],
                                  ],
                                ),
                        ),
                      ],
                    ),
                  ),
                ),

                // ── 底部大面积盲操区 + 5 键圆形控制台 ──
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  decoration: BoxDecoration(
                    color: MobileTheme.bgElev,
                    border: Border(
                      top: BorderSide(
                        color: MobileTheme.border.withValues(alpha: 0.6),
                        width: 0.6,
                      ),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Material(
                        color: _phase == VoiceCallPhase.listening
                            ? MobileTheme.coral
                            : MobileTheme.accent,
                        borderRadius: BorderRadius.circular(20),
                        child: InkWell(
                          onTap: _handleMainPadTap,
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 18,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      _mainPadIcon,
                                      size: 20,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      _mainPadTitle,
                                      style: const TextStyle(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _inputMode == 'handsfree'
                                      ? '原生自适应降噪 VAD · 停顿自动发，蓝牙耳机键也可控制'
                                      : '原生 16kHz 硬件降噪收音 · 支持锁屏通话与蓝牙耳机按键',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: Colors.white.withValues(alpha: 0.85),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _CallRoundButton(
                            icon: _muted
                                ? Icons.mic_off_rounded
                                : Icons.mic_none_rounded,
                            label: _muted ? '已静音' : '麦克风',
                            active: _muted,
                            onTap: _toggleMute,
                          ),
                          _CallRoundButton(
                            icon: _externalHeadset
                                ? Icons.bluetooth_audio_rounded
                                : (_speakerOn
                                    ? Icons.volume_up_rounded
                                    : Icons.hearing_rounded),
                            label: _externalHeadset
                                ? '耳机'
                                : (_speakerOn ? '外放' : '听筒'),
                            active: _speakerOn || _externalHeadset,
                            onTap: _toggleSpeaker,
                          ),
                          _CallRoundButton(
                            icon: Icons.replay_rounded,
                            label: '重播',
                            enabled: _aiCaption.trim().isNotEmpty &&
                                _phase != VoiceCallPhase.thinking,
                            onTap: _replayLastReply,
                          ),
                          _CallRoundButton(
                            icon: Icons.stop_rounded,
                            label: '闭嘴',
                            enabled: _phase == VoiceCallPhase.speaking ||
                                _phase == VoiceCallPhase.thinking,
                            onTap: () => _handleInterrupt(andListen: false),
                          ),
                          _CallRoundButton(
                            icon: Icons.call_end_rounded,
                            label: '挂断',
                            danger: true,
                            onTap: _handleHangup,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: active ? MobileTheme.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 1.5),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: active ? MobileTheme.accent : MobileTheme.textMuted,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? MobileTheme.text : MobileTheme.textSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CaptionCard extends StatelessWidget {
  const _CaptionCard({
    required this.tag,
    required this.text,
    required this.accent,
    required this.bgColor,
  });

  final String tag;
  final String text;
  final Color accent;
  final Color bgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 11),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: MobileTheme.border.withValues(alpha: 0.65),
          width: 0.7,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tag,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            text,
            style: TextStyle(
              fontSize: 14,
              height: 1.5,
              color: MobileTheme.text,
            ),
          ),
        ],
      ),
    );
  }
}

class _CallRoundButton extends StatelessWidget {
  const _CallRoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.danger = false,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool danger;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final bg = danger
        ? MobileTheme.coral
        : active
            ? MobileTheme.accentBg
            : MobileTheme.bgSubtle;
    final fg = danger
        ? Colors.white
        : !enabled
            ? MobileTheme.textMuted.withValues(alpha: 0.45)
            : active
                ? MobileTheme.accent
                : MobileTheme.text;
    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: bg,
                  shape: BoxShape.circle,
                  border: danger
                      ? null
                      : Border.all(
                          color: active
                              ? MobileTheme.accentBorder
                              : MobileTheme.border.withValues(alpha: 0.6),
                          width: 0.8,
                        ),
                ),
                child: Icon(icon, size: 20, color: fg),
              ),
              const SizedBox(height: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: danger ? MobileTheme.coral : MobileTheme.textSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 音色、语速、模型与外接 TTS/STT 接口配置半屏面板（与电脑端 `/api/voice/config` 实时同步）。
class _VoiceSettingsSheet extends StatefulWidget {
  const _VoiceSettingsSheet({
    required this.initialConfig,
    required this.availableModels,
    required this.onPatch,
    required this.onPreviewVoice,
  });

  final VoiceConfig initialConfig;
  final List<CatalogOption> availableModels;
  final Future<VoiceConfig?> Function(Map<String, dynamic> patch) onPatch;
  final Future<void> Function(VoiceCatalogItem item) onPreviewVoice;

  @override
  State<_VoiceSettingsSheet> createState() => _VoiceSettingsSheetState();
}

class _VoiceSettingsSheetState extends State<_VoiceSettingsSheet> {
  late VoiceConfig _cfg;
  String _previewingId = '';
  bool _showAdvanced = false;
  bool _savingAdv = false;

  late String _ttsProvider;
  late final TextEditingController _ttsUrlCtrl;
  late final TextEditingController _ttsKeyCtrl;
  late final TextEditingController _ttsModelCtrl;
  late final TextEditingController _ttsVoiceCtrl;
  late final TextEditingController _sttUrlCtrl;
  late final TextEditingController _sttKeyCtrl;
  late final TextEditingController _sttModelCtrl;

  @override
  void initState() {
    super.initState();
    _cfg = widget.initialConfig;
    _ttsProvider = _cfg.ttsProvider;
    _ttsUrlCtrl = TextEditingController(text: _cfg.ttsApiUrl);
    _ttsKeyCtrl = TextEditingController();
    _ttsModelCtrl = TextEditingController(text: _cfg.ttsApiModel);
    _ttsVoiceCtrl = TextEditingController(text: _cfg.ttsApiVoice);
    _sttUrlCtrl = TextEditingController(text: _cfg.sttApiUrl);
    _sttKeyCtrl = TextEditingController();
    _sttModelCtrl = TextEditingController(text: _cfg.sttModel);
  }

  @override
  void dispose() {
    _ttsUrlCtrl.dispose();
    _ttsKeyCtrl.dispose();
    _ttsModelCtrl.dispose();
    _ttsVoiceCtrl.dispose();
    _sttUrlCtrl.dispose();
    _sttKeyCtrl.dispose();
    _sttModelCtrl.dispose();
    super.dispose();
  }

  Future<void> _applyPatch(Map<String, dynamic> patch) async {
    final updated = await widget.onPatch(patch);
    if (updated != null && mounted) {
      setState(() {
        _cfg = updated;
        _ttsProvider = updated.ttsProvider;
      });
    }
  }

  Future<void> _handlePreview(VoiceCatalogItem v) async {
    if (_previewingId.isNotEmpty) return;
    setState(() => _previewingId = v.id);
    try {
      await widget.onPreviewVoice(v);
    } catch (e) {
      if (mounted) {
        TopToast.show(context, '试听失败：$e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _previewingId = '');
    }
  }

  Future<void> _saveAdvancedApi() async {
    if (_savingAdv) return;
    setState(() => _savingAdv = true);
    try {
      final sttUrl = _sttUrlCtrl.text.trim();
      final sttKey = _sttKeyCtrl.text.trim();
      final useCloudStt = sttUrl.isNotEmpty && (sttKey.isNotEmpty || _cfg.hasSttKey);
      final updated = await widget.onPatch(<String, dynamic>{
        'tts_provider': _ttsProvider,
        'tts_api_url': _ttsUrlCtrl.text.trim(),
        if (_ttsKeyCtrl.text.trim().isNotEmpty)
          'tts_api_key': _ttsKeyCtrl.text.trim(),
        'tts_api_model': _ttsModelCtrl.text.trim().isEmpty
            ? 's1'
            : _ttsModelCtrl.text.trim(),
        'tts_api_voice': _ttsVoiceCtrl.text.trim(),
        'stt_provider': useCloudStt ? 'openai_compat' : 'browser',
        'stt_api_url': sttUrl,
        if (sttKey.isNotEmpty) 'stt_api_key': sttKey,
        'stt_model': _sttModelCtrl.text.trim().isEmpty
            ? 'whisper-large-v3-turbo'
            : _sttModelCtrl.text.trim(),
      });
      if (updated != null && mounted) {
        _ttsKeyCtrl.clear();
        _sttKeyCtrl.clear();
        setState(() => _cfg = updated);
        TopToast.show(context, '已保存云端语音接口设置');
      }
    } finally {
      if (mounted) setState(() => _savingAdv = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Material(
      color: MobileTheme.bg,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.84,
        ),
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: MobileTheme.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
            child: Row(
              children: [
                Text(
                  '语音音色与设置',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.text,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: MobileTheme.textSoft,
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(16, 2, 16, 20 + bottomInset),
              children: [
                Text(
                  '自然音色（云端神经语音，双端同步）',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                if (_cfg.voices.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgCard,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      '当前音色：${_cfg.voice}',
                      style: TextStyle(
                        fontSize: 13,
                        color: MobileTheme.textSoft,
                      ),
                    ),
                  )
                else
                  ..._cfg.voices.map((v) {
                    final active = _cfg.voice == v.id &&
                        _cfg.ttsProvider != 'openai_compat';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: InkWell(
                        onTap: () => _applyPatch(<String, dynamic>{
                          'tts_provider': 'edge',
                          'voice': v.id,
                          'rate': v.defaultRate,
                        }),
                        borderRadius: BorderRadius.circular(13),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(13, 10, 8, 10),
                          decoration: BoxDecoration(
                            color: active
                                ? MobileTheme.accentBg
                                : MobileTheme.bgCard,
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(
                              color: active
                                  ? MobileTheme.accentBorder
                                  : MobileTheme.border.withValues(alpha: 0.7),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      v.name,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: active
                                            ? MobileTheme.accent
                                            : MobileTheme.text,
                                      ),
                                    ),
                                    if (v.tag.isNotEmpty)
                                      Text(
                                        v.tag,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: MobileTheme.textMuted,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () => _handlePreview(v),
                                icon: Icon(
                                  _previewingId == v.id
                                      ? Icons.graphic_eq_rounded
                                      : Icons.volume_up_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  _previewingId == v.id ? '试听中' : '试听',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),

                const SizedBox(height: 12),
                Text(
                  '语速',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: kVoiceSpeedOptions.map((sp) {
                    final active = _cfg.rate == sp.rate;
                    return ChoiceChip(
                      label: Text(sp.label),
                      selected: active,
                      onSelected: (_) =>
                          _applyPatch(<String, dynamic>{'rate': sp.rate}),
                    );
                  }).toList(),
                ),

                if (widget.availableModels.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    '语音专用模型',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgCard,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: MobileTheme.border),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: widget.availableModels
                                .any((m) => m.id == _cfg.voiceModel)
                            ? _cfg.voiceModel
                            : '',
                        items: [
                          DropdownMenuItem<String>(
                            value: '',
                            child: Text(
                              '自动选最快模型（当前：${_cfg.effectiveVoiceModel.isEmpty ? "auto" : _cfg.effectiveVoiceModel}）',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: MobileTheme.text,
                              ),
                            ),
                          ),
                          ...widget.availableModels.map(
                            (m) => DropdownMenuItem<String>(
                              value: m.id,
                              child: Text(
                                m.label.isNotEmpty ? m.label : m.id,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: MobileTheme.text,
                                ),
                              ),
                            ),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            _applyPatch(<String, dynamic>{'voice_model': v});
                          }
                        },
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '发句确认轻提示音',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.text,
                    ),
                  ),
                  subtitle: Text(
                    '开麦、已发送与打断时播放柔和提示音，方便盲操确认',
                    style: TextStyle(
                      fontSize: 12,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                  value: _cfg.beepEnabled,
                  onChanged: (v) =>
                      _applyPatch(<String, dynamic>{'beep_enabled': v}),
                ),

                const Divider(height: 20),
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _showAdvanced = !_showAdvanced),
                  icon: Icon(
                    _showAdvanced
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                  ),
                  label: Text(
                    _showAdvanced
                        ? '收起外接云端 TTS / STT 接口'
                        : '进阶：外接 Fish Audio / CosyVoice 或 Groq Whisper',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),

                if (_showAdvanced) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: const <String>[
                      'edge',
                      'fish_audio',
                      'openai_compat',
                    ].contains(_ttsProvider)
                        ? _ttsProvider
                        : 'edge',
                    decoration: const InputDecoration(labelText: 'TTS 引擎'),
                    items: const [
                      DropdownMenuItem(
                        value: 'edge',
                        child: Text('免费 Edge 神经语音（默认）'),
                      ),
                      DropdownMenuItem(
                        value: 'fish_audio',
                        child: Text('Fish Audio（超自然拟人）'),
                      ),
                      DropdownMenuItem(
                        value: 'openai_compat',
                        child: Text('OpenAI 兼容（CosyVoice / OpenAI）'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        _ttsProvider = v;
                        if (v == 'fish_audio' && _ttsUrlCtrl.text.isEmpty) {
                          _ttsUrlCtrl.text = 'https://api.fish.audio/v1/tts';
                          _ttsModelCtrl.text = 's1';
                        } else if (v == 'openai_compat' &&
                            _ttsUrlCtrl.text.isEmpty) {
                          _ttsUrlCtrl.text =
                              'https://api.siliconflow.cn/v1/audio/speech';
                        }
                      });
                    },
                  ),
                  if (_ttsProvider != 'edge') ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: _ttsUrlCtrl,
                      decoration:
                          const InputDecoration(labelText: 'TTS Endpoint URL'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _ttsKeyCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: _cfg.hasTtsKey
                            ? 'TTS API Key（已配置，留空不变）'
                            : 'TTS API Key',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _ttsModelCtrl,
                      decoration: const InputDecoration(
                        labelText: 'TTS 模型名（如 s1）',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _ttsVoiceCtrl,
                      decoration: const InputDecoration(
                        labelText: '音色 ID / reference_id',
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: _sttUrlCtrl,
                    decoration: const InputDecoration(
                      labelText: '可选云端 STT 接口 URL（OpenAI 兼容）',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _sttKeyCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: _cfg.hasSttKey
                          ? 'STT API Key（已配置，留空不变）'
                          : 'STT API Key',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _sttModelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'STT 模型名（如 whisper-large-v3-turbo）',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      FilledButton(
                        onPressed: _savingAdv ? null : _saveAdvancedApi,
                        child: Text(_savingAdv ? '保存中…' : '保存接口'),
                      ),
                      if (_cfg.hasSttKey || _cfg.hasTtsKey) ...[
                        const SizedBox(width: 10),
                        OutlinedButton(
                          onPressed: _savingAdv
                              ? null
                              : () => _applyPatch(<String, dynamic>{
                                    'tts_provider': 'edge',
                                    'tts_api_key': '__CLEAR__',
                                    'stt_provider': 'browser',
                                    'stt_api_key': '__CLEAR__',
                                  }),
                          child: const Text('恢复免费默认'),
                        ),
                      ],
                    ],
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
}
