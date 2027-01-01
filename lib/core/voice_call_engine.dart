import 'dart:async';

import 'package:flutter/services.dart';

import 'audio_recorder_service.dart';

/// 原生语音通话事件（来自 Android `NativeVoiceCallEngine` EventChannel）。
class VoiceCallAudioEvent {
  const VoiceCallAudioEvent({
    required this.type,
    this.level,
    this.vadActive,
    this.wavBytes,
    this.durationMs,
    this.reason,
    this.playbackId,
    this.error,
    this.action,
  });

  /// `level` | `vad_speech` | `wav_ready` | `playback_done` | `capture_error` | `media_button` | `hangup_requested`
  final String type;
  final double? level;
  final bool? vadActive;
  final Uint8List? wavBytes;
  final int? durationMs;
  final String? reason;
  final int? playbackId;
  final String? error;
  final String? action;

  factory VoiceCallAudioEvent.fromMap(Map<dynamic, dynamic> raw) {
    final type = (raw['type'] as String?) ?? '';
    final wav = raw['wav'];
    return VoiceCallAudioEvent(
      type: type,
      level: (raw['level'] as num?)?.toDouble(),
      vadActive: raw['active'] as bool?,
      wavBytes: wav is Uint8List ? wav : null,
      durationMs: (raw['durationMs'] as num?)?.toInt(),
      reason: raw['reason'] as String?,
      playbackId: (raw['playbackId'] as num?)?.toInt(),
      error: (raw['error'] ?? raw['message']) as String?,
      action: raw['action'] as String?,
    );
  }
}

class VoiceAudioRouteState {
  const VoiceAudioRouteState({
    required this.speakerOn,
    required this.externalHeadset,
  });

  final bool speakerOn;
  final bool externalHeadset;
}

class CapturedWavClip {
  const CapturedWavClip({
    required this.bytes,
    required this.durationMs,
  });

  final Uint8List bytes;
  final int durationMs;
}

/// 抽象语音引擎接口，便于在组件测试中注入内存桩而不依赖真实麦克风/播放器。
abstract class VoiceCallEngine {
  Stream<VoiceCallAudioEvent> get events;

  Future<bool> ensureMicrophonePermission();

  Future<VoiceAudioRouteState> enterSession({
    bool speakerOn = true,
    bool keepAliveInBackground = true,
  });

  Future<bool> setKeepAliveInBackground(bool enabled);

  Future<VoiceAudioRouteState> setSpeaker(bool speakerOn);

  Future<bool> startCapture({required String mode});

  Future<CapturedWavClip?> stopCaptureAndGetWav();

  Future<void> pauseCapture();

  Future<bool> playAudioBytes(Uint8List bytes, {required int playbackId});

  Future<void> stopPlayback();

  Future<void> playCue(String kind);

  Future<void> exitSession();
}

/// 桥接 Android `NativeVoiceCallEngine`（16kHz PCM/WAV + AEC/NS/AGC + VAD + MediaPlayer）。
class NativeVoiceCallEngineBridge implements VoiceCallEngine {
  NativeVoiceCallEngineBridge();

  static const MethodChannel _method =
      MethodChannel('com.swarmunity.swarmunity_app/voice_call');
  static const EventChannel _event =
      EventChannel('com.swarmunity.swarmunity_app/voice_call_events');

  Stream<VoiceCallAudioEvent>? _eventStream;

  @override
  Stream<VoiceCallAudioEvent> get events {
    return _eventStream ??= _event
        .receiveBroadcastStream()
        .where((e) => e is Map)
        .map((e) => VoiceCallAudioEvent.fromMap(e as Map<dynamic, dynamic>));
  }

  @override
  Future<bool> ensureMicrophonePermission() {
    return AudioRecorderService.ensureMicrophonePermission();
  }

  @override
  Future<VoiceAudioRouteState> enterSession({
    bool speakerOn = true,
    bool keepAliveInBackground = true,
  }) async {
    try {
      final raw = await _method.invokeMapMethod<String, dynamic>(
        'enterSession',
        <String, dynamic>{
          'speakerOn': speakerOn,
          'keepAliveInBackground': keepAliveInBackground,
        },
      );
      return VoiceAudioRouteState(
        speakerOn: (raw?['speakerOn'] as bool?) ?? speakerOn,
        externalHeadset: (raw?['externalHeadset'] as bool?) ?? false,
      );
    } catch (_) {
      return VoiceAudioRouteState(speakerOn: speakerOn, externalHeadset: false);
    }
  }

  @override
  Future<bool> setKeepAliveInBackground(bool enabled) async {
    try {
      final ok = await _method.invokeMethod<bool>(
        'setKeepAliveInBackground',
        <String, dynamic>{'enabled': enabled},
      );
      return ok ?? enabled;
    } catch (_) {
      return enabled;
    }
  }

  @override
  Future<VoiceAudioRouteState> setSpeaker(bool speakerOn) async {
    try {
      final raw = await _method.invokeMapMethod<String, dynamic>(
        'setSpeaker',
        <String, dynamic>{'speakerOn': speakerOn},
      );
      return VoiceAudioRouteState(
        speakerOn: (raw?['speakerOn'] as bool?) ?? speakerOn,
        externalHeadset: (raw?['externalHeadset'] as bool?) ?? false,
      );
    } catch (_) {
      return VoiceAudioRouteState(speakerOn: speakerOn, externalHeadset: false);
    }
  }

  @override
  Future<bool> startCapture({required String mode}) async {
    final res = await _method.invokeMethod<bool>(
      'startCapture',
      <String, dynamic>{'mode': mode},
    );
    return res ?? false;
  }

  @override
  Future<CapturedWavClip?> stopCaptureAndGetWav() async {
    final raw = await _method.invokeMapMethod<String, dynamic>(
      'stopCaptureAndGetWav',
    );
    if (raw == null) return null;
    final wav = raw['wav'];
    if (wav is! Uint8List || wav.isEmpty) return null;
    return CapturedWavClip(
      bytes: wav,
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<void> pauseCapture() async {
    try {
      await _method.invokeMethod<bool>('pauseCapture');
    } catch (_) {}
  }

  @override
  Future<bool> playAudioBytes(Uint8List bytes, {required int playbackId}) async {
    final res = await _method.invokeMethod<bool>(
      'playAudioBytes',
      <String, dynamic>{
        'bytes': bytes,
        'playbackId': playbackId,
      },
    );
    return res ?? false;
  }

  @override
  Future<void> stopPlayback() async {
    try {
      await _method.invokeMethod<bool>('stopPlayback');
    } catch (_) {}
  }

  @override
  Future<void> playCue(String kind) async {
    try {
      await _method.invokeMethod<bool>(
        'playCue',
        <String, dynamic>{'kind': kind},
      );
    } catch (_) {}
  }

  @override
  Future<void> exitSession() async {
    try {
      await _method.invokeMethod<bool>('exitSession');
    } catch (_) {}
  }
}
