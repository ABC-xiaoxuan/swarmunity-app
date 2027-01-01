import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/core/voice_call_engine.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/models/voice_call_models.dart';
import 'package:swarmunity_app/pages/a2a_inbox_page.dart';
import 'package:swarmunity_app/pages/assistant_tab.dart';
import 'package:swarmunity_app/pages/voice_call_page.dart';
import 'package:swarmunity_app/widgets/ask_question_card.dart';

class _FakeV150Api extends SwarmApiClient {
  _FakeV150Api()
      : super(
          node: NodeConfig(
            id: 'v150-node',
            name: 'V150 Node',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2027, 1, 1),
          ),
          authService: RelayAuthService(),
        );

  AssistantState assistantState = AssistantState.fromJson(<String, dynamic>{
    'running': true,
    'engine': 'agy',
    'message_count': 2,
    'last_message_id': 'm2',
    'messages': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'm1',
        'role': 'user',
        'text': '帮我规划方案',
        'time': '12:00',
      },
      <String, dynamic>{
        'id': 'm2',
        'role': 'assistant',
        'text': '请先选择部署方式',
        'time': '12:01',
      },
    ],
    'pending_question': <String, dynamic>{
      'message_id': 'pq1',
      'questions': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'q1',
          'question': '希望采用哪种方案？',
          'header': '部署方案',
          'is_multi_select': false,
          'options': <Map<String, dynamic>>[
            <String, dynamic>{
              'label': '(Recommended) 云端 Plus',
              'description': '免配置直连',
            },
            <String, dynamic>{
              'label': '本地直连',
              'description': '仅限局域网',
            },
          ],
        },
      ],
    },
    'queued_messages': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'q1',
        'content': '顺便把日志压缩一下',
        'at': '12:02',
      },
    ],
  });

  String? lastAnsweredId;
  Map<String, List<String>>? lastAnsweredMap;
  String? lastSteeredQueueId;
  String? lastRemovedQueueId;
  int slimCalls = 0;

  A2AStateOverview a2aOverview = A2AStateOverview(
    configured: true,
    selfNode: 'my-node',
    unreadCount: 1,
    slim: true,
    threads: <A2AThreadItem>[
      const A2AThreadItem(
        threadId: 'th-1',
        peerAddress: 'peer-a@smu',
        peerAlias: '小王节点',
        unreadCount: 1,
        messageCount: 1,
        lastAt: '2027-01-01T12:00:00Z',
        lastPreview: '请查收设计图',
      ),
    ],
    contacts: <A2AContactItem>[
      const A2AContactItem(
        key: 'peer-a@smu',
        address: 'peer-a@smu',
        alias: '小王节点',
        assistantName: '小王助理',
        pendingCard: true,
        pendingCardName: '小王的新名片',
        pendingCardBio: '负责前端与移动客户端',
      ),
    ],
  );

  A2AThreadItem threadDetail = const A2AThreadItem(
    threadId: 'th-1',
    peerAddress: 'peer-a@smu',
    peerAlias: '小王节点',
    unreadCount: 0,
    messageCount: 1,
    lastAt: '2027-01-01T12:00:00Z',
    lastPreview: '请查收设计图',
    messages: <A2AMessageItem>[
      A2AMessageItem(
        id: 'msg-1',
        direction: 'in',
        summary: '设计图已更新',
        body: '请确认附件里的最新版界面',
        time: '2027-01-01T12:00:00Z',
        read: false,
        attachments: <A2AAttachmentItem>[
          A2AAttachmentItem(
            id: 'att-1',
            name: 'design_v2.pdf',
            mime: 'application/pdf',
            size: 204800,
            url: '/api/a2a/attachments/att-1',
          ),
        ],
      ),
    ],
  );

  String? lastAcceptedCardKey;
  String? lastInstructPeer;
  String? lastHandoffMsgId;

  @override
  Future<AssistantState?> fetchAssistantStateConditional({
    bool streamOnly = false,
    bool force = false,
  }) async {
    return assistantState;
  }

  @override
  Future<AssistantState> fetchAssistantState() async => assistantState;

  @override
  Future<AssistantState> answerAssistantQuestion({
    required String text,
    Map<String, List<String>> answers = const <String, List<String>>{},
    String? messageId,
    bool cancel = false,
  }) async {
    lastAnsweredId = messageId;
    lastAnsweredMap = answers;
    assistantState = AssistantState(
      running: assistantState.running,
      engine: assistantState.engine,
      messages: assistantState.messages,
      queuedMessages: assistantState.queuedMessages,
    );
    return assistantState;
  }

  @override
  Future<AssistantState> steerAssistantQueuedMessage(String queueId) async {
    lastSteeredQueueId = queueId;
    assistantState = AssistantState(
      running: false,
      engine: assistantState.engine,
      messages: assistantState.messages,
      pendingQuestion: assistantState.pendingQuestion,
      queuedMessages: const <AssistantQueuedMessage>[],
    );
    return assistantState;
  }

  @override
  Future<AssistantState> removeAssistantQueuedMessage(String queueId) async {
    lastRemovedQueueId = queueId;
    assistantState = AssistantState(
      running: assistantState.running,
      engine: assistantState.engine,
      messages: assistantState.messages,
      pendingQuestion: assistantState.pendingQuestion,
      queuedMessages: const <AssistantQueuedMessage>[],
    );
    return assistantState;
  }

  @override
  Future<AssistantState> slimAssistantContext() async {
    slimCalls++;
    return assistantState;
  }

  @override
  Future<A2AStateOverview> fetchA2AState({bool slim = false}) async {
    return a2aOverview;
  }

  @override
  Future<A2AThreadItem> fetchA2AThread(String threadId, {int limit = 200}) async {
    return threadDetail;
  }

  @override
  Future<void> markA2AThreadRead(String threadId) async {}

  @override
  Future<void> acceptA2AContactCard(String contactKey) async {
    lastAcceptedCardKey = contactKey;
    a2aOverview = a2aOverview.copyWith(
      contacts: <A2AContactItem>[
        const A2AContactItem(
          key: 'peer-a@smu',
          address: 'peer-a@smu',
          alias: '小王的新名片',
          assistantName: '小王助理',
          pendingCard: false,
        ),
      ],
    );
  }

  @override
  Future<void> instructA2AMail({
    required String to,
    required String instruction,
    String kind = 'request',
    String? threadId,
    String? replyTo,
    bool expectReply = true,
    List<String> attachments = const <String>[],
  }) async {
    lastInstructPeer = to;
  }

  @override
  Future<void> handoffA2AMessage({
    required String msgId,
    String instruction = '',
  }) async {
    lastHandoffMsgId = msgId;
  }

  @override
  Future<void> warmVoiceSession() async {}

  @override
  Future<VoiceConfig> fetchVoiceConfig() async => const VoiceConfig();

  @override
  Future<Map<String, dynamic>> endVoiceCall() async =>
      <String, dynamic>{'ok': true};
}

class _FakeMediaVoiceEngine implements VoiceCallEngine {
  final StreamController<VoiceCallAudioEvent> ctrl =
      StreamController<VoiceCallAudioEvent>.broadcast();

  bool keepAlive = true;
  bool capturing = false;
  int setKeepAliveCalls = 0;

  @override
  Stream<VoiceCallAudioEvent> get events => ctrl.stream;

  @override
  Future<bool> ensureMicrophonePermission() async => true;

  @override
  Future<VoiceAudioRouteState> enterSession({
    bool speakerOn = true,
    bool keepAliveInBackground = true,
  }) async {
    keepAlive = keepAliveInBackground;
    return VoiceAudioRouteState(speakerOn: speakerOn, externalHeadset: false);
  }

  @override
  Future<bool> setKeepAliveInBackground(bool enabled) async {
    setKeepAliveCalls++;
    keepAlive = enabled;
    return enabled;
  }

  @override
  Future<VoiceAudioRouteState> setSpeaker(bool speakerOn) async =>
      VoiceAudioRouteState(speakerOn: speakerOn, externalHeadset: false);

  @override
  Future<bool> startCapture({required String mode}) async {
    capturing = true;
    return true;
  }

  @override
  Future<CapturedWavClip?> stopCaptureAndGetWav() async {
    capturing = false;
    return CapturedWavClip(bytes: Uint8List(4096), durationMs: 800);
  }

  @override
  Future<void> pauseCapture() async {
    capturing = false;
  }

  @override
  Future<bool> playAudioBytes(Uint8List bytes, {required int playbackId}) async =>
      true;

  @override
  Future<void> stopPlayback() async {}

  @override
  Future<void> playCue(String kind) async {}

  @override
  Future<void> exitSession() async {
    capturing = false;
  }

  Future<void> dispose() => ctrl.close();
}

void main() {

  group('v1.15.0 AskQuestionCard 解析与组件交互', () {
    test('parseAskQuestionsText 解析单选与多选题目', () {
      const sample = '''
1. 你希望用哪种部署模式？
- [1] (Recommended) Swarmunity Plus：云端免登
- [2] 局域网直连：低延迟

2. 需要启用哪些模块？（可多选）
- [1] 语音通话
- [2] 站内信
''';
      final qs = parseAskQuestionsText(sample);
      expect(qs.length, 2);
      expect(qs[0].isMultiSelect, isFalse);
      expect(qs[0].options.length, 2);
      expect(qs[0].options[0].label, contains('Swarmunity Plus'));
      expect(qs[1].isMultiSelect, isTrue);
      expect(qs[1].options.length, 2);
    });

    test('extractPendingAskQuestions 忽略已有用户后续回复或运行中的问答', () {
      const pendingMsg = ChatMessage(
        id: '1',
        role: 'assistant',
        text: '请选择',
        askQuestions: <AskQuestionItem>[
          AskQuestionItem(
            id: 'q1',
            question: '选哪个？',
            options: <AskQuestionOption>[
              AskQuestionOption(label: 'A'),
              AskQuestionOption(label: 'B'),
            ],
          ),
        ],
      );
      const userReply = ChatMessage(
        id: '2',
        role: 'user',
        text: 'A',
      );
      expect(
        extractPendingAskQuestions(<ChatMessage>[pendingMsg, userReply], false),
        isNull,
      );
      expect(
        extractPendingAskQuestions(<ChatMessage>[pendingMsg], true),
        isNull,
      );
      final extracted =
          extractPendingAskQuestions(<ChatMessage>[pendingMsg], false);
      expect(extracted, isNotNull);
      expect(extracted!.questions.length, 1);
    });

    testWidgets('AskQuestionCard 支持选择选项、填写补充并提交结构化答案', (tester) async {
      AskQuestionSubmission? submitted;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AskQuestionCard(
              keyId: 'card-1',
              questions: const <AskQuestionItem>[
                AskQuestionItem(
                  id: 'q1',
                  question: '选择发布渠道',
                  header: '发布渠道',
                  options: <AskQuestionOption>[
                    AskQuestionOption(
                      label: '(Recommended) 自有 OTA',
                      description: '手机直接检查更新',
                    ),
                    AskQuestionOption(label: '仅本地打包'),
                  ],
                ),
              ],
              onSubmit: (sub) async {
                submitted = sub;
              },
            ),
          ),
        ),
      );

      expect(find.text('推荐'), findsOneWidget);
      await tester.tap(find.text('自有 OTA'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '顺便同步 GitHub');
      await tester.pump();
      await tester.tap(find.text('确认提交'));
      await tester.pumpAndSettle();

      expect(submitted, isNotNull);
      expect(submitted!.answers['q1']?.first, contains('自有 OTA'));
      expect(submitted!.text, contains('自有 OTA'));
      expect(submitted!.text, contains('顺便同步 GitHub'));
    });
  });

  group('v1.15.0 AssistantState.mergeStreamOnly 与助理交互', () {
    test('mergeStreamOnly 仅更新流式字段并保留原有历史消息', () {
      const base = AssistantState(
        running: true,
        messageCount: 1,
        lastMessageId: 'm1',
        messages: <ChatMessage>[
          ChatMessage(id: 'm1', role: 'user', text: '你好'),
        ],
      );
      const streamDelta = AssistantState(
        running: true,
        messageCount: 1,
        lastMessageId: 'm1',
        streamingMessage: ChatMessage(
          id: 'stream',
          role: 'assistant',
          text: '正在回答…',
          streaming: true,
        ),
        queuedMessages: <AssistantQueuedMessage>[
          AssistantQueuedMessage(id: 'q1', content: '下一条消息'),
        ],
      );
      final merged = base.mergeStreamOnly(streamDelta);
      expect(merged.messages.length, 1);
      expect(merged.messages.first.text, '你好');
      expect(merged.streamingMessage?.text, '正在回答…');
      expect(merged.queuedMessages.length, 1);
    });

    testWidgets('AssistantTab 渲染待回答卡片、排队插话条并触发压缩', (tester) async {
      final api = _FakeV150Api();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AssistantTab(
              api: api,
              brand: const BrandInfo(name: '清禾'),
              a2aUnreadCount: 0,
              onOpenA2A: () {},
              onOpenWebFallback: () {},
              onOpenStyleMirror: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 待回答卡片与排队消息条同时可见
      expect(find.text('部署方案'), findsOneWidget);
      expect(find.textContaining('顺便把日志压缩一下'), findsOneWidget);

      // 点击「插话」触发 steerAssistantQueuedMessage
      await tester.tap(find.textContaining('插话'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(api.lastSteeredQueueId, 'q1');

      // 点击快捷芯片「🗜 压缩」触发 slimAssistantContext
      final slimChip = find.text('🗜 压缩');
      await tester.ensureVisible(slimChip);
      await tester.tap(slimChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(api.slimCalls, 1);
    });
  });

  group('v1.15.0 A2A 站内信联系人、附件与助理协作', () {
    testWidgets('支持切换联系人接受名片、详情查看附件与转交助理返回 assistant',
        (tester) async {
      final api = _FakeV150Api();
      String? poppedResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    poppedResult = await Navigator.of(context).push<String>(
                      MaterialPageRoute<String>(
                        builder: (_) => A2AInboxPage(
                          api: api,
                        ),
                      ),
                    );
                  },
                  child: const Text('打开信箱'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开信箱'));
      await tester.pumpAndSettle();

      // 切换到「联系人」并接受待确认名片
      await tester.tap(find.text('联系人 (1)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('小王的新名片'), findsOneWidget);
      await tester.tap(find.text('接受'));
      await tester.pumpAndSettle();
      expect(api.lastAcceptedCardKey, 'peer-a@smu');

      // 切回「收件箱」进入会话详情，验证附件展示并点击「转交助理」
      await tester.tap(find.text('收件箱 (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('小王节点'));
      await tester.pumpAndSettle();

      expect(find.text('design_v2.pdf'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.auto_awesome_rounded));
      await tester.pumpAndSettle();

      expect(api.lastHandoffMsgId, 'msg-1');
      expect(poppedResult, 'assistant');
    });
  });

  group('v1.15.0 语音通话锁屏保活与蓝牙线控事件', () {
    testWidgets('支持切换锁屏保活与响应蓝牙耳机 media_button 事件开麦',
        (tester) async {
      final api = _FakeV150Api();
      final engine = _FakeMediaVoiceEngine();
      addTearDown(engine.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: VoiceCallPage(
            api: api,
            brand: const BrandInfo(name: '清禾'),
            engine: engine,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(engine.keepAlive, isTrue);
      expect(find.text('锁屏保活'), findsOneWidget);

      // 点击「锁屏保活」关闭
      await tester.tap(find.text('锁屏保活'));
      await tester.pumpAndSettle();
      expect(engine.setKeepAliveCalls, 1);
      expect(engine.keepAlive, isFalse);

      // 模拟蓝牙耳机单按播/停键 -> 触发开始收音
      engine.ctrl.add(
        const VoiceCallAudioEvent(type: 'media_button', action: 'toggle'),
      );
      await tester.pumpAndSettle();
      expect(engine.capturing, isTrue);
    });
  });
}
