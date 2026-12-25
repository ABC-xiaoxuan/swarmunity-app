import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class RecordedAudioClip {
  const RecordedAudioClip({
    required this.bytes,
    required this.fileName,
    required this.mimeType,
    required this.durationMs,
  });

  final Uint8List bytes;
  final String fileName;
  final String mimeType;
  final int durationMs;
}

/// 桥接原生 Android MediaRecorder，实现零依赖按住说话录音。
class AudioRecorderService {
  AudioRecorderService._();

  static const MethodChannel _channel =
      MethodChannel('com.swarmunity.swarmunity_app/audio');

  static Future<bool> ensureMicrophonePermission() async {
    final status = await Permission.microphone.status;
    if (status.isGranted) return true;
    final req = await Permission.microphone.request();
    return req.isGranted;
  }

  static Future<bool> startRecording() async {
    final ok = await ensureMicrophonePermission();
    if (!ok) return false;
    final res = await _channel.invokeMethod<bool>('startRecording');
    return res ?? false;
  }

  static Future<RecordedAudioClip?> stopRecording() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('stopRecording');
    if (raw == null) return null;
    final bytes = raw['bytes'];
    if (bytes is! Uint8List || bytes.isEmpty) return null;
    return RecordedAudioClip(
      bytes: bytes,
      fileName: (raw['fileName'] as String?) ?? 'speech.m4a',
      mimeType: (raw['mimeType'] as String?) ?? 'audio/mp4',
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<void> cancelRecording() async {
    try {
      await _channel.invokeMethod<bool>('cancelRecording');
    } catch (_) {}
  }
}
