// Swarmunity 原生语音通话模型与自然口播分句器（1:1 对齐 `VoiceCallOverlay.jsx` 与 `/api/voice/*`）。

class VoiceSpeedOption {
  const VoiceSpeedOption({required this.label, required this.rate});

  final String label;
  final String rate;
}

const List<VoiceSpeedOption> kVoiceSpeedOptions = <VoiceSpeedOption>[
  VoiceSpeedOption(label: '0.96x', rate: '-4%'),
  VoiceSpeedOption(label: '1.0x', rate: '+0%'),
  VoiceSpeedOption(label: '1.02x 推荐', rate: '+2%'),
  VoiceSpeedOption(label: '1.08x', rate: '+8%'),
  VoiceSpeedOption(label: '1.15x', rate: '+15%'),
];

class VoiceCatalogItem {
  const VoiceCatalogItem({
    required this.id,
    required this.name,
    this.tag = '',
    this.defaultRate = '+2%',
    this.sample = '',
  });

  final String id;
  final String name;
  final String tag;
  final String defaultRate;
  final String sample;

  factory VoiceCatalogItem.fromJson(Map<String, dynamic> json) {
    return VoiceCatalogItem(
      id: (json['id'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '',
      tag: (json['tag'] as String?)?.trim() ?? '',
      defaultRate: (json['default_rate'] as String?)?.trim() ?? '+2%',
      sample: (json['sample'] as String?)?.trim() ?? '',
    );
  }
}

class VoiceConfig {
  const VoiceConfig({
    this.ttsProvider = 'edge',
    this.voice = 'zh-TW-HsiaoYuNeural',
    this.rate = '+2%',
    this.pitch = '+0Hz',
    this.voiceModel = '',
    this.effectiveVoiceModel = '',
    this.inputMode = 'tap',
    this.beepEnabled = true,
    this.sttProvider = 'browser',
    this.hasSttKey = false,
    this.hasTtsKey = false,
    this.sttApiUrl = '',
    this.sttModel = 'whisper-large-v3-turbo',
    this.ttsApiUrl = '',
    this.ttsApiModel = 'tts-1',
    this.ttsApiVoice = 'alloy',
    this.voices = const <VoiceCatalogItem>[],
  });

  final String ttsProvider;
  final String voice;
  final String rate;
  final String pitch;
  final String voiceModel;
  final String effectiveVoiceModel;
  final String inputMode; // tap | handsfree
  final bool beepEnabled;
  final String sttProvider;
  final bool hasSttKey;
  final bool hasTtsKey;
  final String sttApiUrl;
  final String sttModel;
  final String ttsApiUrl;
  final String ttsApiModel;
  final String ttsApiVoice;
  final List<VoiceCatalogItem> voices;

  /// App 端将 Web 端的 `sr`（依赖 Google 浏览器服务）自动映射回稳定可用的 `tap`。
  String get effectiveMobileInputMode =>
      inputMode == 'handsfree' ? 'handsfree' : 'tap';

  VoiceCatalogItem? get activeVoiceItem {
    for (final v in voices) {
      if (v.id == voice) return v;
    }
    return null;
  }

  factory VoiceConfig.fromJson(Map<String, dynamic> json) {
    final rawVoices = json['voices'];
    final voices = <VoiceCatalogItem>[];
    if (rawVoices is List) {
      for (final item in rawVoices) {
        if (item is Map) {
          final parsed = VoiceCatalogItem.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (parsed.id.isNotEmpty) voices.add(parsed);
        }
      }
    }
    return VoiceConfig(
      ttsProvider: (json['tts_provider'] as String?)?.trim() ?? 'edge',
      voice: (json['voice'] as String?)?.trim() ?? 'zh-TW-HsiaoYuNeural',
      rate: (json['rate'] as String?)?.trim() ?? '+2%',
      pitch: (json['pitch'] as String?)?.trim() ?? '+0Hz',
      voiceModel: (json['voice_model'] as String?)?.trim() ?? '',
      effectiveVoiceModel:
          (json['effective_voice_model'] as String?)?.trim() ?? '',
      inputMode: (json['input_mode'] as String?)?.trim() ?? 'tap',
      beepEnabled: json['beep_enabled'] != false,
      sttProvider: (json['stt_provider'] as String?)?.trim() ?? 'browser',
      hasSttKey: json['has_stt_key'] == true,
      hasTtsKey: json['has_tts_key'] == true,
      sttApiUrl: (json['stt_api_url'] as String?)?.trim() ?? '',
      sttModel:
          (json['stt_model'] as String?)?.trim() ?? 'whisper-large-v3-turbo',
      ttsApiUrl: (json['tts_api_url'] as String?)?.trim() ?? '',
      ttsApiModel: (json['tts_api_model'] as String?)?.trim() ?? 'tts-1',
      ttsApiVoice: (json['tts_api_voice'] as String?)?.trim() ?? 'alloy',
      voices: voices,
    );
  }
}

class VoiceReplyMessage {
  const VoiceReplyMessage({
    required this.content,
    this.turnSeq = 0,
    this.error = false,
  });

  final String content;
  final int turnSeq;
  final bool error;

  factory VoiceReplyMessage.fromJson(Map<String, dynamic> json) {
    return VoiceReplyMessage(
      content: (json['content'] as String?) ?? '',
      turnSeq: (json['turn_seq'] as num?)?.toInt() ?? 0,
      error: json['error'] == true,
    );
  }
}

class VoiceLiveState {
  const VoiceLiveState({
    this.running = false,
    this.statusDetail = '',
    this.lastError = '',
    this.streamingMessage,
    this.lastReply,
    this.turnsCount = 0,
    this.turnSeq = 0,
    this.summarizing = false,
    this.empty = false,
    this.transcribedText = '',
  });

  final bool running;
  final String statusDetail;
  final String lastError;
  final VoiceReplyMessage? streamingMessage;
  final VoiceReplyMessage? lastReply;
  final int turnsCount;
  final int turnSeq;
  final bool summarizing;
  final bool empty;
  final String transcribedText;

  factory VoiceLiveState.fromJson(Map<String, dynamic> json) {
    final rawStream = json['streaming_message'];
    final rawLast = json['last_reply'];
    return VoiceLiveState(
      running: json['running'] == true,
      statusDetail: (json['status_detail'] as String?)?.trim() ?? '',
      lastError: (json['last_error'] as String?)?.trim() ?? '',
      streamingMessage: rawStream is Map
          ? VoiceReplyMessage.fromJson(
              rawStream.map((k, v) => MapEntry(k.toString(), v)),
            )
          : null,
      lastReply: rawLast is Map
          ? VoiceReplyMessage.fromJson(
              rawLast.map((k, v) => MapEntry(k.toString(), v)),
            )
          : null,
      turnsCount: (json['turns_count'] as num?)?.toInt() ?? 0,
      turnSeq: (json['turn_seq'] as num?)?.toInt() ?? 0,
      summarizing: json['summarizing'] == true,
      empty: json['empty'] == true,
      transcribedText: (json['transcribed_text'] as String?)?.trim() ?? '',
    );
  }
}

class SpeakableChunkBatch {
  const SpeakableChunkBatch({
    required this.chunks,
    required this.nextConsumed,
  });

  final List<String> chunks;
  final int nextConsumed;
}

final RegExp _nonWordStripRe = RegExp(
  r'[\s\p{P}\p{S}]',
  unicode: true,
);

/// 从流式输出的助理回复中增量提取自然口播句子（1:1 复刻 `VoiceCallOverlay.jsx`）：
/// - 代码块自动折叠为「具体代码我发在屏幕上了。」避免念出一堆符号；
/// - 短句合并（可见字符 >= 16 才切句）保证语音韵律自然，不切得零碎生硬；
/// - 长句超过 56 字符在逗号/分号处优雅断句，降低首音延迟。
SpeakableChunkBatch extractSpeakableChunks(
  String fullText,
  int consumed, {
  required bool isFinal,
}) {
  if (consumed >= fullText.length) {
    return SpeakableChunkBatch(chunks: const <String>[], nextConsumed: consumed);
  }

  var pos = consumed;
  final chunks = <String>[];

  while (pos < fullText.length) {
    final rest = fullText.substring(pos);
    if (rest.startsWith('```')) {
      final endFence = rest.indexOf('```', 3);
      if (endFence == -1) {
        if (!isFinal) break;
        pos = fullText.length;
        chunks.add('具体代码我发在屏幕上了。');
        break;
      }
      pos += endFence + 3;
      chunks.add('具体代码我发在屏幕上了。');
      continue;
    }

    var splitAt = -1;
    for (var i = 0; i < rest.length; i++) {
      final ch = rest[i];
      if (ch == '\n' ||
          ch == '。' ||
          ch == '！' ||
          ch == '？' ||
          ch == '!' ||
          ch == '?') {
        if ((ch == '!' || ch == '?') &&
            i + 1 < rest.length &&
            (rest[i + 1] == '!' || rest[i + 1] == '?')) {
          continue;
        }
        final cand = rest.substring(0, i + 1).trim();
        final visibleLen = cand.replaceAll(_nonWordStripRe, '').length;
        if (visibleLen >= 16 || isFinal) {
          splitAt = i + 1;
          break;
        }
      }
      if (i >= 56 && (ch == '，' || ch == ',' || ch == '；' || ch == ';')) {
        splitAt = i + 1;
        break;
      }
    }

    if (splitAt > 0) {
      final seg = rest.substring(0, splitAt).trim();
      pos += splitAt;
      if (seg.replaceAll(_nonWordStripRe, '').isNotEmpty) {
        chunks.add(seg);
      }
      continue;
    }

    if (isFinal) {
      final tail = rest.trim();
      pos = fullText.length;
      if (tail.replaceAll(_nonWordStripRe, '').isNotEmpty) {
        chunks.add(tail);
      }
    }
    break;
  }

  return SpeakableChunkBatch(chunks: chunks, nextConsumed: pos);
}
