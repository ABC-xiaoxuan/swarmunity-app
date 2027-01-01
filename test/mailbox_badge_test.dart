import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/a2a_inbox_page.dart';
import 'package:swarmunity_app/widgets/apple_badge.dart';

class _FakeMailboxApi extends SwarmApiClient {
  _FakeMailboxApi()
      : super(
          node: NodeConfig(
            id: 'mail-node',
            name: 'Mail Node',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2027, 1, 1),
          ),
          authService: RelayAuthService(),
        );

  final List<String> markedReadIds = <String>[];
  List<A2AThreadItem> threads = <A2AThreadItem>[
    A2AThreadItem.fromJson(const <String, dynamic>{
      'thread_id': 't1',
      'peer_address': 'node-a@relay',
      'peer_alias': '研发节点 A',
      'unread_count': 2,
      'message_count': 3,
      'last_at': '2027-01-01T12:00:00Z',
      'last_preview': '有新构建结果请查收',
      'messages': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'm1',
          'direction': 'in',
          'body': '有新构建结果请查收',
          'ts': '2027-01-01T12:00:00Z',
        },
      ],
    }),
    A2AThreadItem.fromJson(const <String, dynamic>{
      'thread_id': 't2',
      'peer_address': 'node-b@relay',
      'peer_alias': '设计节点 B',
      'unread_count': 1,
      'message_count': 1,
      'last_at': '2027-01-01T11:30:00Z',
      'last_preview': '图标稿已上传',
      'messages': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'm2',
          'direction': 'in',
          'body': '图标稿已上传',
          'ts': '2027-01-01T11:30:00Z',
        },
      ],
    }),
  ];

  int get _totalUnread =>
      threads.fold<int>(0, (sum, t) => sum + t.unreadCount);

  @override
  Future<A2AStateOverview> fetchA2AState({bool slim = false}) async {
    return A2AStateOverview(
      configured: true,
      selfNode: 'self@relay',
      unreadCount: _totalUnread,
      threads: List<A2AThreadItem>.from(threads),
    );
  }

  @override
  Future<void> markA2AThreadRead(String threadId) async {
    markedReadIds.add(threadId);
    threads = threads
        .map((t) => t.threadId == threadId ? t.copyWith(unreadCount: 0) : t)
        .toList();
  }
}

void main() {
  test('formatBadgeCount & A2ASummaryOverview parse summary_only payload cleanly',
      () {
    expect(formatBadgeCount(0), '');
    expect(formatBadgeCount(-2), '');
    expect(formatBadgeCount(7), '7');
    expect(formatBadgeCount(99), '99');
    expect(formatBadgeCount(128), '99+');

    final summary = A2ASummaryOverview.fromJson(const <String, dynamic>{
      'configured': true,
      'unread_count': 4,
      'last_sync_at': '2027-01-01T12:40:00Z',
      'recent_inbound': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'msg-9',
          'thread_id': 't1',
          'peer_name': '测试机',
          'preview': '全部测试通过啦',
        },
      ],
    });
    expect(summary.configured, isTrue);
    expect(summary.unreadCount, 4);
    expect(summary.recentInbound, hasLength(1));
    expect(summary.recentInbound.first.peerName, '测试机');
    expect(summary.recentInbound.first.preview, '全部测试通过啦');
  });

  testWidgets('AppleMailboxButton switches icon and formats 99+ cap cleanly',
      (tester) async {
    await MobileTheme.setMode(AppThemeMode.appleLight);

    Future<void> pumpCount(int count) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: Scaffold(
            body: Center(
              child: AppleMailboxButton(
                unreadCount: count,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pumpCount(0);
    expect(find.byIcon(Icons.mail_outline_rounded), findsOneWidget);
    expect(find.byIcon(Icons.mark_email_unread_rounded), findsNothing);

    await pumpCount(5);
    expect(find.byIcon(Icons.mark_email_unread_rounded), findsOneWidget);
    expect(find.text('5'), findsOneWidget);

    await pumpCount(135);
    expect(find.text('99+'), findsOneWidget);
  });

  testWidgets(
      'A2AInboxPage clears thread badge optimistically and supports mark-all-read',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeMailboxApi();
    final reportedCounts = <int>[];
    await MobileTheme.setMode(AppThemeMode.appleLight);

    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: A2AInboxPage(
          api: api,
          onUnreadCountChanged: reportedCounts.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(reportedCounts.last, 3);
    expect(find.byIcon(Icons.done_all_rounded), findsOneWidget);

    // 1. 点开 t1（2 条未读）立刻乐观消角标为 1 并调用后端标已读
    await tester.tap(find.text('研发节点 A'));
    await tester.pumpAndSettle();
    expect(reportedCounts.last, 1);
    expect(api.markedReadIds, contains('t1'));

    // 返回列表页
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(reportedCounts.last, 1);

    // 2. 点顶部「全部标为已读」一键清空剩余未读并隐藏全部已读按钮
    await tester.tap(find.byIcon(Icons.done_all_rounded));
    await tester.pumpAndSettle();
    expect(reportedCounts.last, 0);
    expect(api.markedReadIds, contains('t2'));
    expect(find.byIcon(Icons.done_all_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
