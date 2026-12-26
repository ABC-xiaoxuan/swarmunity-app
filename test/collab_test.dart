import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/sse_client.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/collab_models.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/collab_room_page.dart';
import 'package:swarmunity_app/pages/workbench_tab.dart';
import 'package:swarmunity_app/widgets/markdown_bubble.dart';

void main() {
  group('Collab models parsing', () {
    test('parses /api/collab/sessions and /api/room/state payloads accurately', () {
      final overview = CollabOverview.fromJson({
        'ok': true,
        'sessions': {
          'w-local': {
            'work_id': 'w-local',
            'mode': 'collab',
            'room_token': 'rm_local_1',
            'share_url': 'https://r1.smucloud.com/room/rm_local_1',
            'host_name': 'alice',
            'allowed_nodes': ['bob', 'charlie'],
            'relay_synced': true,
          },
        },
        'joined': [
          {
            'token': 'rm_54c501f32f51918d',
            'host_node_id': 'swfly',
            'work_id': 'w-ext-1',
            'title': 'SwarmunityCloud',
            'active': true,
            'host_online': true,
            'share_url': 'https://r1.smucloud.com/room/rm_54c501f32f51918d',
          },
        ],
      });

      expect(overview.sessions.containsKey('w-local'), isTrue);
      expect(overview.sessions['w-local']!.isCollab, isTrue);
      expect(overview.sessions['w-local']!.allowedNodes, ['bob', 'charlie']);
      expect(overview.joined.length, 1);
      expect(overview.joined.first.displayTitle, 'SwarmunityCloud');
      expect(overview.joined.first.hostNodeId, 'swfly');

      final roomState = CollabRoomState.fromJson({
        'title': 'SwarmunityCloud',
        'host_name': 'swfly',
        'source_type': 'codex',
        'worker_status': 'idle',
        'visitor_node': 'guest-1',
        'messages': [
          {
            'id': 'tr_1',
            'role': 'mode_switch',
            'to_mode': 'collab',
            'title': '🔀 已转换为协作 Session',
            'detail': '多位协作者可共同参与对话',
          },
          {
            'id': 'm1',
            'role': 'user',
            'speaker': 'swfly',
            'text': '大家好，一起来排查这个问题',
          },
          {
            'id': 'm2',
            'role': 'assistant',
            'text': '收到，已开始分析。',
          },
        ],
      });

      expect(roomState.engineLabel, 'Codex');
      expect(roomState.messages.length, 3);
      expect(roomState.messages[0].isModeSwitch, isTrue);
      expect(roomState.messages[1].speaker, 'swfly');
    });
  });

  group('Collab UI & live room integration', () {
    testWidgets('WorkbenchTab displays external collab, chatgroup, local collab badge & filter cleanly at 390x844',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final node = NodeConfig(
        id: 'n1',
        name: 'Swarmunity Plus',
        mode: NodeMode.direct,
        url: 'http://127.0.0.1:3721',
        createdAt: DateTime(2026, 12, 26),
      );
      final api = SwarmApiClient(node: node, authService: RelayAuthService());
      addTearDown(api.dispose);

      const snapshot = DashboardSnapshot(
        generatedAt: '2026-12-26T12:45:00Z',
        acpAlive: true,
        items: [
          ManagedWorkItem(
            workId: 'w-local',
            title: '本机协作项目',
            project: 'demo',
            state: 'waiting_input',
            sourceType: 'agy',
            updatedAt: '2026-12-26T12:44:00Z',
          ),
          ManagedWorkItem(
            workId: 'w-solo',
            title: '普通单人任务',
            project: 'demo',
            state: 'waiting_input',
            sourceType: 'codex',
            updatedAt: '2026-12-26T12:40:00Z',
          ),
        ],
      );

      JoinedCollabRoom? openedExt;
      ChatgroupRoom? openedGroup;

      await MobileTheme.setMode(AppThemeMode.appleLight);
      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: WorkbenchTab(
            nodeName: 'Swarmunity Plus',
            brand: const BrandInfo(name: '清禾'),
            api: api,
            snapshot: snapshot,
            sseState: SseConnectionState.connected,
            usage: null,
            a2aUnreadCount: 0,
            collabMap: const {
              'w-local': CollabSessionInfo(
                workId: 'w-local',
                mode: 'collab',
                roomToken: 'rm_local',
              ),
            },
            joinedCollabRooms: const [
              JoinedCollabRoom(
                token: 'rm_ext',
                hostNodeId: 'swfly',
                title: 'SwarmunityCloud',
                active: true,
                hostOnline: true,
              ),
            ],
            chatgroupRooms: const [
              ChatgroupRoom(
                token: 'grp_1',
                hostNodeId: 'swfly',
                title: '研发大群',
              ),
            ],
            onRefresh: () async {},
            onOpenSession: (_) {},
            onOpenJoinedCollab: (rm) => openedExt = rm,
            onRemoveJoinedCollab: (_) async {},
            onOpenChatgroupRoom: (rm) => openedGroup = rm,
            onOpenA2A: () {},
            onOpenUsage: () {},
            onOpenWebFallback: () {},
            onOpenNewModal: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Active tab shows group room, external collab card, and local collab badge
      expect(find.text('研发大群'), findsOneWidget);
      expect(find.text('SwarmunityCloud'), findsOneWidget);
      expect(find.text('👥 外部协作'), findsOneWidget);
      expect(find.text('👥 协作'), findsOneWidget);
      expect(find.text('👥 多人 (3)'), findsOneWidget);

      await tester.tap(find.text('SwarmunityCloud'));
      expect(openedExt?.token, 'rm_ext');

      await tester.tap(find.text('研发大群'));
      expect(openedGroup?.token, 'grp_1');

      // Switch to 👥 多人 filter -> solo item hidden, collab items remain
      await tester.tap(find.text('👥 多人 (3)'));
      await tester.pumpAndSettle();
      expect(find.text('普通单人任务'), findsNothing);
      expect(find.text('本机协作项目'), findsOneWidget);
      expect(find.text('SwarmunityCloud'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ChatMessageBubble renders mode_switch card and speaker attribution cleanly',
        (tester) async {
      final node = NodeConfig(
        id: 'n2',
        name: 'Local',
        mode: NodeMode.direct,
        url: 'http://127.0.0.1:3721',
        createdAt: DateTime(2026, 12, 26),
      );
      final api = SwarmApiClient(node: node, authService: RelayAuthService());
      addTearDown(api.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: Scaffold(
            body: Column(
              children: [
                ChatMessageBubble(
                  message: const ChatMessage(
                    id: 'tr1',
                    role: 'mode_switch',
                    toMode: 'collab',
                    title: '🔀 已转换为协作 Session',
                    detail: '多人协作模式已启用',
                  ),
                  api: api,
                ),
                ChatMessageBubble(
                  message: const ChatMessage(
                    id: 'u1',
                    role: 'user',
                    speaker: 'swfly',
                    text: '协作测试发言',
                  ),
                  api: api,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('🔀 已转换为协作 Session'), findsOneWidget);
      expect(find.text('swfly'), findsOneWidget);
      expect(find.text('协作测试发言'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CollabRoomPage loads live room state and sends speaker-attributed prompt',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      String? receivedSender;
      String? receivedPrompt;
      final server = await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      );
      expect(server, isNotNull);
      addTearDown(() => server!.close(force: true));

      server!.listen((req) async {
        if (req.method == 'GET' && req.uri.path == '/api/room/rm_demo/state') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'title': 'SwarmunityCloud',
            'host_name': 'swfly',
            'source_type': 'agy',
            'worker_status': 'idle',
            'visitor_node': 'xiaoxuan',
            'messages': [
              {
                'id': 'm1',
                'role': 'user',
                'speaker': 'swfly',
                'text': '欢迎加入协作房间',
              },
              if (receivedPrompt != null)
                {
                  'id': 'm2',
                  'role': 'user',
                  'speaker': receivedSender ?? 'xiaoxuan',
                  'text': receivedPrompt,
                },
            ],
          }));
          await req.response.close();
          return;
        }
        if (req.method == 'POST' && req.uri.path == '/api/room/rm_demo/send') {
          final raw = await utf8.decoder.bind(req).join();
          final body = jsonDecode(raw) as Map<String, dynamic>;
          receivedSender = body['sender'] as String?;
          receivedPrompt = body['prompt'] as String?;
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write('{"ok":true}');
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final node = NodeConfig(
        id: 'n-room',
        name: 'Plus',
        mode: NodeMode.direct,
        url: 'http://127.0.0.1:${server.port}',
        createdAt: DateTime(2026, 12, 26),
      );
      final api = SwarmApiClient(node: node, authService: RelayAuthService());
      addTearDown(api.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: CollabRoomPage(
            room: const JoinedCollabRoom(
              token: 'rm_demo',
              hostNodeId: 'swfly',
              title: 'SwarmunityCloud',
              active: true,
              hostOnline: true,
            ),
            api: api,
            storage: NodeStorage(),
          ),
        ),
      );

      for (var i = 0; i < 6 && find.text('欢迎加入协作房间').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
      }

      expect(find.text('SwarmunityCloud'), findsOneWidget);
      expect(find.text('欢迎加入协作房间'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '收到，手机端已接入');
      await tester.pump();
      await tester.tap(find.text('发送'));
      for (var i = 0; i < 12 && receivedPrompt == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump();
      }
      for (var i = 0;
          i < 12 && find.text('收到，手机端已接入').evaluate().isEmpty;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)),
        );
        await tester.pump();
      }

      expect(receivedSender, 'xiaoxuan');
      expect(receivedPrompt, '收到，手机端已接入');
      expect(find.text('收到，手机端已接入'), findsOneWidget);

      // Unmount cleanly so poll timer is cancelled with zero pending timer warnings
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 31));
      expect(tester.takeException(), isNull);
    });
  });
}
