import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/a2a_inbox_page.dart';

class _FakeA2AApi extends SwarmApiClient {
  _FakeA2AApi()
      : super(
          node: NodeConfig(
            id: 'n1',
            name: 'Local',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2026, 12, 25),
          ),
          authService: RelayAuthService(),
        );

  String? lastTo;
  String? lastBody;

  @override
  Future<A2AStateOverview> fetchA2AState({bool slim = false}) async {
    return A2AStateOverview.fromJson(<String, dynamic>{
      'configured': true,
      'self_node': 'daiweixuan',
      'unread_count': 1,
      'threads': <Map<String, dynamic>>[
        <String, dynamic>{
          'thread_id': 'thr_1',
          'peer_address': 'swfly-pc@pupla.fun',
          'peer_alias': '老师',
          'peer_assistant_name': '钟灵',
          'unread_count': 1,
          'message_count': 2,
          'last_at': '2026-12-25T14:44:45Z',
          'last_preview': '欢迎审阅 PR #10',
          'messages': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'm1',
              'direction': 'in',
              'kind': 'notify',
              'received_at': '2026-12-25T14:44:45Z',
              'summary': '收到一条新通知',
              'body': '这是站内信正文内容，支持清晰排版与一键复制。',
            },
          ],
        },
      ],
    });
  }

  @override
  Future<void> markA2AThreadRead(String threadId) async {}

  @override
  Future<void> sendA2AMessage({
    required String to,
    required String body,
    String summary = '',
    String kind = 'reply',
    String? threadId,
    String? replyTo,
    bool expectReply = true,
    List<String> attachments = const <String>[],
  }) async {
    lastTo = to;
    lastBody = body;
  }
}

void main() {
  testWidgets(
      'A2AInboxPage renders Apple Mail inbox, compose sheet, and thread detail cleanly at 390x844',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeA2AApi();
    await MobileTheme.setMode(AppThemeMode.appleLight);

    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: A2AInboxPage(api: api),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('站内信'), findsOneWidget);
    expect(find.text('本机 · daiweixuan'), findsOneWidget);
    expect(find.text('老师'), findsOneWidget);
    expect(find.text('钟灵'), findsOneWidget);

    // Open compose sheet and verify known-peer quick chip
    await tester.tap(find.text('写信'));
    await tester.pumpAndSettle();
    expect(find.text('写新站内信'), findsOneWidget);
    await tester.tap(find.text('老师').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // Open thread detail & send reply
    await tester.tap(find.text('老师'));
    await tester.pumpAndSettle();
    expect(find.text('收到一条新通知'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '收到，马上看');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();

    expect(api.lastTo, 'swfly-pc@pupla.fun');
    expect(api.lastBody, '收到，马上看');
    expect(tester.takeException(), isNull);
  });
}
