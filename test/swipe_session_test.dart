import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/sse_client.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/workbench_tab.dart';

class _FakeSwipeApi extends SwarmApiClient {
  _FakeSwipeApi()
      : super(
          node: NodeConfig(
            id: 'n-swipe',
            name: 'Local',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2026, 12, 27),
          ),
          authService: RelayAuthService(),
        );

  final List<String> hibernatedIds = <String>[];
  final List<String> wokenIds = <String>[];

  @override
  Future<void> hibernateSession(String workId) async {
    hibernatedIds.add(workId);
  }

  @override
  Future<void> wakeSession(String workId) async {
    wokenIds.add(workId);
  }
}

void main() {
  testWidgets(
    'WorkbenchTab swipe drawer opens left, closes cleanly on right swipe, and only hibernates on button tap',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeSwipeApi();
      final snap = DashboardSnapshot(
        generatedAt: '2026-12-27T12:25:00Z',
        acpAlive: true,
        items: const <ManagedWorkItem>[
          ManagedWorkItem(
            workId: 'w-swipe-1',
            title: '可双向滑动测试会话',
            sourceType: 'agy',
            state: 'waiting_input',
            project: 'swarmunity-app',
            cwd: '/Volumes/hiksemi512/swarmunity-app',
            updatedAt: '2026-12-27T12:25:00Z',
          ),
        ],
      );

      await MobileTheme.setMode(AppThemeMode.appleLight);
      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: WorkbenchTab(
            nodeName: 'Local',
            brand: const BrandInfo(),
            api: api,
            snapshot: snap,
            sseState: SseConnectionState.connected,
            usage: null,
            a2aUnreadCount: 0,
            onRefresh: () async {},
            onOpenSession: (_) {},
            onOpenA2A: () {},
            onOpenUsage: () {},
            onOpenWebFallback: () {},
            onOpenNewModal: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rowFinder = find.text('可双向滑动测试会话');
      expect(rowFinder, findsOneWidget);
      expect(find.text('休眠'), findsNothing);

      // 1. 左滑展开抽屉：露出「休眠」按钮，但不自动触发休眠
      await tester.drag(rowFinder, const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(find.text('休眠'), findsOneWidget);
      expect(api.hibernatedIds, isEmpty);

      // 2. 右滑关回抽屉：顺滑收起，不触发休眠
      await tester.drag(rowFinder, const Offset(100, 0));
      await tester.pumpAndSettle();
      expect(find.text('休眠'), findsNothing);
      expect(api.hibernatedIds, isEmpty);

      // 3. 再次左滑展开并点击「休眠」按钮：正式触发休眠并收起
      await tester.drag(rowFinder, const Offset(-100, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('休眠'));
      await tester.pumpAndSettle();
      expect(api.hibernatedIds, <String>['w-swipe-1']);
      expect(find.text('休眠'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
