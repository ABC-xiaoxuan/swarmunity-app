import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/core/voice_call_engine.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/models/voice_call_models.dart';
import 'package:swarmunity_app/pages/voice_call_page.dart';

class _FakeVoiceCallEngine implements VoiceCallEngine {
  final StreamController<VoiceCallAudioEvent> ctrl =
      StreamController<VoiceCallAudioEvent>.broadcast();

  bool entered = false;
  bool exited = false;
  bool speakerOn = true;
  bool keepAliveInBackground = true;
  bool capturing = false;
  String? lastCaptureMode;
  int stopPlaybackCalls = 0;
  final List<String> cues = <String>[];
  final List<int> playedIds = <int>[];

  @override
  Stream<VoiceCallAudioEvent> get events => ctrl.stream;

  @override
  Future<bool> ensureMicrophonePermission() async => true;

  @override
  Future<VoiceAudioRouteState> enterSession({
    bool speakerOn = true,
    bool keepAliveInBackground = true,
  }) async {
    entered = true;
    this.speakerOn = speakerOn;
    this.keepAliveInBackground = keepAliveInBackground;
    return VoiceAudioRouteState(speakerOn: speakerOn, externalHeadset: false);
  }

  @override
  Future<bool> setKeepAliveInBackground(bool enabled) async {
    keepAliveInBackground = enabled;
    return enabled;
  }

  @override
  Future<VoiceAudioRouteState> setSpeaker(bool speakerOn) async {
    this.speakerOn = speakerOn;
    return VoiceAudioRouteState(speakerOn: speakerOn, externalHeadset: false);
  }

  @override
  Future<bool> startCapture({required String mode}) async {
    capturing = true;
    lastCaptureMode = mode;
    return true;
  }

  @override
  Future<CapturedWavClip?> stopCaptureAndGetWav() async {
    capturing = false;
    return CapturedWavClip(
      bytes: Uint8List(4096),
      durationMs: 1200,
    );
  }

  @override
  Future<void> pauseCapture() async {
    capturing = false;
  }

  @override
  Future<bool> playAudioBytes(Uint8List bytes, {required int playbackId}) async {
    playedIds.add(playbackId);
    // 短暂异步后回调播报完成
    Future<void>.delayed(const Duration(milliseconds: 30), () {
      if (!ctrl.isClosed) {
        ctrl.add(VoiceCallAudioEvent(
          type: 'playback_done',
          playbackId: playbackId,
        ));
      }
    });
    return true;
  }

  @override
  Future<void> stopPlayback() async {
    stopPlaybackCalls++;
  }

  @override
  Future<void> playCue(String kind) async {
    cues.add(kind);
  }

  @override
  Future<void> exitSession() async {
    exited = true;
    capturing = false;
  }

  Future<void> dispose() => ctrl.close();
}

class _FakeVoiceApi extends SwarmApiClient {
  _FakeVoiceApi()
      : super(
          node: NodeConfig(
            id: 'voice-node',
            name: 'Voice Node',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2027, 1, 1),
          ),
          authService: RelayAuthService(),
        );

  bool warmed = false;
  int turnAudioCalls = 0;
  int ttsCalls = 0;
  int cancelCalls = 0;
  int endCalls = 0;
  Map<String, dynamic>? lastPatch;
  VoiceConfig config = VoiceConfig.fromJson(const <String, dynamic>{
    'tts_provider': 'edge',
    'voice': 'zh-TW-HsiaoYuNeural',
    'rate': '+2%',
    'pitch': '+0Hz',
    'input_mode': 'tap',
    'beep_enabled': true,
    'effective_voice_model': 'gemini-fast',
    'voices': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'zh-TW-HsiaoYuNeural',
        'name': '晓雨',
        'tag': '温暖自然女声',
        'default_rate': '+2%',
        'sample': '你好呀，我是清禾。',
      },
      <String, dynamic>{
        'id': 'zh-CN-YunxiNeural',
        'name': '云希',
        'tag': '清朗男声',
        'default_rate': '+0%',
      },
    ],
  });

  @override
  Future<void> warmVoiceSession() async {
    warmed = true;
  }

  @override
  Future<VoiceConfig> fetchVoiceConfig() async => config;

  @override
  Future<VoiceConfig> patchVoiceConfig(Map<String, dynamic> patch) async {
    lastPatch = patch;
    config = VoiceConfig(
      ttsProvider: (patch['tts_provider'] as String?) ?? config.ttsProvider,
      voice: (patch['voice'] as String?) ?? config.voice,
      rate: (patch['rate'] as String?) ?? config.rate,
      pitch: (patch['pitch'] as String?) ?? config.pitch,
      voiceModel: (patch['voice_model'] as String?) ?? config.voiceModel,
      effectiveVoiceModel: config.effectiveVoiceModel,
      inputMode: (patch['input_mode'] as String?) ?? config.inputMode,
      beepEnabled: (patch['beep_enabled'] as bool?) ?? config.beepEnabled,
      voices: config.voices,
    );
    return config;
  }

  @override
  Future<VoiceLiveState> sendVoiceTurnAudio(
    Uint8List wavBytes, {
    String fileName = 'speech.wav',
  }) async {
    turnAudioCalls++;
    return const VoiceLiveState(
      running: false,
      turnsCount: 1,
      turnSeq: 1,
      transcribedText: '帮我看下电脑构建好了没',
      lastReply: VoiceReplyMessage(
        content: '已经编好啦，全部测试都通过了，可以直接发版。',
        turnSeq: 1,
      ),
    );
  }

  @override
  Future<Uint8List> synthesizeVoiceTts({
    required String text,
    String? voice,
    String? rate,
    String? pitch,
    bool allowRetryAuth = true,
  }) async {
    ttsCalls++;
    return Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6]);
  }

  @override
  Future<VoiceLiveState> cancelVoiceTurn() async {
    cancelCalls++;
    return const VoiceLiveState(running: false, turnsCount: 1, turnSeq: 1);
  }

  @override
  Future<Map<String, dynamic>> endVoiceCall() async {
    endCalls++;
    return const <String, dynamic>{'ok': true, 'summarizing': true};
  }
}

void main() {
  test('extractSpeakableChunks splits natural sentences and folds code blocks', () {
    // 1. 短句暂不生硬切分，等累积到足够长度或 isFinal 再切
    final shortStep = extractSpeakableChunks('好的。', 0, isFinal: false);
    expect(shortStep.chunks, isEmpty);
    expect(shortStep.nextConsumed, 0);

    // 2. 完整长句立即切出，保留末尾未完半句
    final streamText = '电脑上的自动化测试已经全部运行通过了，没有任何报错。接下来我帮你打包';
    final step1 = extractSpeakableChunks(streamText, 0, isFinal: false);
    expect(step1.chunks, equals(<String>['电脑上的自动化测试已经全部运行通过了，没有任何报错。']));
    expect(streamText.substring(step1.nextConsumed), equals('接下来我帮你打包'));

    // 3. 结束帧补出尾句
    final step2 = extractSpeakableChunks(streamText, step1.nextConsumed, isFinal: true);
    expect(step2.chunks, equals(<String>['接下来我帮你打包']));

    // 4. 代码块自动折叠为自然口播提示
    final codeReply = '```dart\nvoid main() {}\n```已经改完了，你可以直接试试看。';
    final codeBatch = extractSpeakableChunks(codeReply, 0, isFinal: true);
    expect(codeBatch.chunks.first, equals('具体代码我发在屏幕上了。'));
    expect(codeBatch.chunks.last, equals('已经改完了，你可以直接试试看。'));
  });

  test('VoiceConfig maps browser sr mode safely back to tap on mobile', () {
    final cfg = VoiceConfig.fromJson(const <String, dynamic>{
      'input_mode': 'sr',
      'voice': 'zh-TW-HsiaoYuNeural',
      'beep_enabled': false,
    });
    expect(cfg.effectiveMobileInputMode, equals('tap'));
    expect(cfg.beepEnabled, isFalse);

    final hf = VoiceConfig.fromJson(const <String, dynamic>{
      'input_mode': 'handsfree',
    });
    expect(hf.effectiveMobileInputMode, equals('handsfree'));
  });

  testWidgets('VoiceCallPage supports tap-to-talk, streaming TTS, settings, speaker toggle and hangup at 390x844',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeVoiceApi();
    final engine = _FakeVoiceCallEngine();
    addTearDown(engine.dispose);
    await MobileTheme.setMode(AppThemeMode.appleLight);

    VoiceCallResult? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  result = await Navigator.of(ctx).push<VoiceCallResult>(
                    MaterialPageRoute<VoiceCallResult>(
                      builder: (_) => VoiceCallPage(
                        api: api,
                        brand: const BrandInfo(name: '清禾'),
                        availableModels: const <CatalogOption>[
                          CatalogOption(id: 'gemini-fast', label: 'Gemini Fast'),
                        ],
                        engine: engine,
                      ),
                    ),
                  );
                },
                child: const Text('START_CALL'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('START_CALL'));
    await tester.pumpAndSettle();

    expect(engine.entered, isTrue);
    expect(api.warmed, isTrue);
    expect(find.text('清禾 · 语音通话'), findsOneWidget);

    // 1. 切换外放 -> 听筒
    await tester.tap(find.text('外放'));
    await tester.pumpAndSettle();
    expect(engine.speakerOn, isFalse);
    expect(find.text('听筒'), findsOneWidget);

    // 2. 点大区开麦 -> 再点立刻发送 WAV -> 自动流式播报回复
    await tester.tap(find.text('点一下开始说话'));
    await tester.pumpAndSettle();
    expect(engine.capturing, isTrue);
    expect(engine.lastCaptureMode, equals('tap'));
    expect(find.text('说完了 · 立刻发送'), findsOneWidget);

    await tester.tap(find.text('说完了 · 立刻发送'));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpAndSettle();

    expect(api.turnAudioCalls, equals(1));
    expect(api.ttsCalls, greaterThanOrEqualTo(1));
    expect(engine.playedIds, isNotEmpty);
    expect(find.text('帮我看下电脑构建好了没'), findsOneWidget);
    expect(find.text('已经编好啦，全部测试都通过了，可以直接发版。'), findsOneWidget);

    // 3. 打开音色设置面板并切换音色与语速
    await tester.tap(find.text('音色'));
    await tester.pumpAndSettle();
    expect(find.text('语音音色与设置'), findsOneWidget);
    await tester.tap(find.text('云希'));
    await tester.pumpAndSettle();
    expect(api.lastPatch?['voice'], equals('zh-CN-YunxiNeural'));

    // 关闭设置面板
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // 4. 挂断通话：释放原生资源并调用 /api/voice/end 返回 summarizing=true
    await tester.tap(find.text('挂断'));
    await tester.pumpAndSettle();

    expect(engine.exited, isTrue);
    expect(api.endCalls, equals(1));
    expect(result?.hadTurns, isTrue);
    expect(result?.summarizing, isTrue);
    expect(tester.takeException(), isNull);
  });
}
