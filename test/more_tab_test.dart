import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/ota_update_service.dart';
import 'package:swarmunity_app/core/sse_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/style_mirror_models.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/more_tab.dart';

void main() {
  final testNode = NodeConfig(
    id: 'n1',
    name: '办公机 Mac Studio',
    mode: NodeMode.relay,
    url: 'https://relay.example.com/mac',
    nodeId: 'mac-studio',
    password: 'secret',
    createdAt: DateTime(2026, 12, 25),
  );

  const testSnapshot = DashboardSnapshot(
    generatedAt: '2026-12-25T21:50:00Z',
    acpAlive: true,
    acpPid: 1234,
    codexAlive: true,
    codexPid: 5678,
    opencodeAlive: false,
    kiroAvailable: true,
    kiroAlive: true,
  );

  const testUsage = UsageOverview(
    fetchedLocal: '21:50',
    gemini5hPct: 100,
    geminiWeeklyPct: 86,
    claude5hPct: 92,
    claudeWeeklyPct: 74,
    codexTodayCost: 1.48,
  );

  final testStyle = StyleMirrorState.fromJson({
    'profile': {
      'version': 53,
      'identity_summary': '注重简洁直接与工程实测验收',
      'rules': [
        {'id': 'r1', 'pattern': '先结论后细节', 'category': 'general'},
      ],
    },
    'metrics': {
      'total_reviews': 53,
      'total_feedback': 100,
      'adoption_rate': 68.0,
    },
  });

  Widget buildApp({
    required VoidCallback onSwitchNode,
    required VoidCallback onOpenReceipt,
    required VoidCallback onOpenUsage,
    required VoidCallback onOpenStyle,
  }) {
    return MaterialApp(
      theme: MobileTheme.buildMaterialTheme(),
      home: MoreTab(
        node: testNode,
        storage: NodeStorage(),
        snapshot: testSnapshot,
        sseState: SseConnectionState.connected,
        usage: testUsage,
        loadingUsage: false,
        a2aUnreadCount: 3,
        bgNotificationsEnabled: true,
        appVersion: const AppVersionInfo(versionName: '1.2.5', versionCode: 12),
        otaManifestUrl: 'https://ota.example.com/latest.json',
        otaAutoCheck: true,
        checkingOta: false,
        styleMirror: testStyle,
        onOpenStyleMirror: onOpenStyle,
        onRefreshUsage: () {},
        onOpenDetailedUsage: onOpenUsage,
        onOpenTokenReceipt: onOpenReceipt,
        onConfigureOtaUrl: () {},
        onToggleOtaAutoCheck: (_) async {},
        onCheckOtaUpdate: () {},
        onOpenA2AInbox: () {},
        onToggleBgNotifications: (_) async {},
        onTestNotification: () {},
        onOpenWebFallback: () {},
        onSwitchNode: onSwitchNode,
        onReconnect: () {},
      ),
    );
  }

  testWidgets('MoreTab renders cleanly in Apple Light & Obsidian Dark at 390x844',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var switched = false;
    var openedReceipt = false;
    var openedUsage = false;
    var openedStyle = false;

    await MobileTheme.setMode(AppThemeMode.appleLight);
    await tester.pumpWidget(
      buildApp(
        onSwitchNode: () => switched = true,
        onOpenReceipt: () => openedReceipt = true,
        onOpenUsage: () => openedUsage = true,
        onOpenStyle: () => openedStyle = true,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('切换节点'), findsOneWidget);
    expect(find.text('Apple 浅'), findsOneWidget);
    expect(find.text('宣纸浅'), findsOneWidget);
    expect(find.text('墨曜深'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);

    await tester.tap(find.text('切换节点'));
    expect(switched, isTrue);

    await tester.tap(find.text('小票'));
    expect(openedReceipt, isTrue);

    await tester.tap(find.text('额度监控'));
    expect(openedUsage, isTrue);

    await tester.tap(find.text('思维镜像与预测'));
    expect(openedStyle, isTrue);

    // Switch to Obsidian Dark and verify zero layout errors
    await MobileTheme.setMode(AppThemeMode.obsidianDark);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Restore default Apple Light
    await MobileTheme.setMode(AppThemeMode.appleLight);
  });
}
