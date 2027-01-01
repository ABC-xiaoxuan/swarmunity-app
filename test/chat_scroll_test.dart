import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/assistant_tab.dart';
import 'package:swarmunity_app/pages/session_detail_page.dart';
import 'package:swarmunity_app/widgets/markdown_bubble.dart';

class _MockScrollApi extends SwarmApiClient {
  _MockScrollApi(this._messages)
      : super(
          node: NodeConfig(
            id: 'n1',
            name: 'test',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime.utc(2026, 12, 25),
          ),
          authService: RelayAuthService(),
        );

  final List<ChatMessage> _messages;

  @override
  Future<SessionMessagesPageData> fetchMessages(
    String workId, {
    int limit = 80,
  }) async {
    return SessionMessagesPageData(
      messages: _messages,
      totalMessages: _messages.length,
      hasMore: false,
    );
  }

  @override
  Future<AssistantState> fetchAssistantState() async {
    return AssistantState(
      messages: _messages,
      running: false,
      effectiveEngine: 'agy',
    );
  }

  @override
  Future<AssistantState?> fetchAssistantStateConditional({
    bool streamOnly = false,
    bool force = false,
  }) =>
      fetchAssistantState();
}

List<ChatMessage> _buildHeavyConversation() {
  final longBlock = List<String>.filled(40, '这是一段很长的历史对话内容，用于模拟超长首条消息。').join('\n\n');
  final msgs = <ChatMessage>[
    ChatMessage(id: 'm-0', role: 'user', text: longBlock),
    ChatMessage(
      id: 'm-1',
      role: 'assistant',
      text: '$longBlock\n\n```dart\nvoid main() => print("ok");\n```',
      tools: List<ToolCallInfo>.generate(
        20,
        (i) => ToolCallInfo(title: 'tool_$i'),
      ),
    ),
  ];
  for (var i = 2; i < 29; i++) {
    msgs.add(
      ChatMessage(
        id: 'm-$i',
        role: i.isEven ? 'user' : 'assistant',
        text: '中间历史消息 #$i 内容预览',
      ),
    );
  }
  msgs.add(
    const ChatMessage(
      id: 'm-latest',
      role: 'assistant',
      text: '最新一条回复：请直接看到我，绝不能空白！',
    ),
  );
  return msgs;
}

void main() {
  testWidgets('SessionDetailPage 打开超长历史会话后直接展示最新消息且不越界空白',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final msgs = _buildHeavyConversation();
    final api = _MockScrollApi(msgs);
    final ctrl = StreamController<DashboardSnapshot>.broadcast();
    addTearDown(ctrl.close);

    final item = ManagedWorkItem(
      workId: 'w-heavy',
      sourceType: 'agy',
      title: '超长历史会话测试',
      project: 'swarmunity-app',
      state: 'waiting_input',
      messageCount: msgs.length,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: SessionDetailPage(
          workId: item.workId,
          initialItem: item,
          api: api,
          snapshotStream: ctrl.stream,
          getLatestSnapshot: () => null,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final sc = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(sc.position.pixels, 0.0);
    expect(find.byType(ChatMessageBubble), findsWidgets);
    expect(find.textContaining('最新一条回复：请直接看到我'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AssistantTab 打开超长历史对话后直接展示最新消息且不越界空白',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final msgs = _buildHeavyConversation();
    final api = _MockScrollApi(msgs);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: AssistantTab(
          api: api,
          brand: const BrandInfo(name: '清禾', assistantName: '清禾', shortTab: '清禾'),
          a2aUnreadCount: 0,
          onOpenA2A: () {},
          onOpenWebFallback: () {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final sc = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(sc.position.pixels, 0.0);
    expect(find.byType(ChatMessageBubble), findsWidgets);
    expect(find.textContaining('最新一条回复：请直接看到我'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
