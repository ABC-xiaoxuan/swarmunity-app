import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:swarmunity_app/core/cache_manager_service.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/ota_update_service.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/sse_client.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/core/system_bridge_service.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/more_tab.dart';
import 'package:swarmunity_app/widgets/code_highlighter.dart';
import 'package:swarmunity_app/widgets/markdown_bubble.dart';

void main() {
  group('NodeStorage input drafts', () {
    test('saves, restores, updates, and clears drafts per node', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final storage = NodeStorage();

      await storage.saveDraft('node_a', 'work_1', '准备提交重构方案');
      await storage.saveDraft('node_a', 'assistant_main', '帮我查一下今天的日志');
      await storage.saveDraft('node_b', 'work_1', '另一个节点的草稿');

      expect(await storage.getDraft('node_a', 'work_1'), '准备提交重构方案');
      expect(await storage.getDraft('node_a', 'assistant_main'), '帮我查一下今天的日志');
      expect(await storage.getDraft('node_b', 'work_1'), '另一个节点的草稿');

      // Clearing with whitespace removes the entry cleanly
      await storage.saveDraft('node_a', 'work_1', '   ');
      final draftsA = await storage.loadDrafts('node_a');
      expect(draftsA.containsKey('work_1'), isFalse);
      expect(draftsA['assistant_main'], '帮我查一下今天的日志');

      await storage.clearAllDrafts('node_a');
      expect(await storage.loadDrafts('node_a'), isEmpty);
      expect(await storage.getDraft('node_b', 'work_1'), '另一个节点的草稿');
    });
  });

  group('NodeConfig backup export & import', () {
    final existing = <NodeConfig>[
      NodeConfig(
        id: 'n1',
        name: '公司办公机',
        mode: NodeMode.relay,
        url: 'https://relay.example.com/office',
        nodeId: 'office-mac',
        password: 'super-secret-password',
        order: 0,
        createdAt: DateTime(2026, 12, 24),
      ),
      NodeConfig(
        id: 'n2',
        name: '局域网直连',
        mode: NodeMode.direct,
        url: 'http://192.168.1.100:3721',
        order: 1,
        createdAt: DateTime(2026, 12, 25),
      ),
    ];

    test('exports without passwords by default and preserves when opted in', () {
      final safeJson = NodeConfig.exportBackupJson(existing);
      expect(safeJson.contains('super-secret-password'), isFalse);
      expect(safeJson.contains('swarmunity_nodes_v1'), isTrue);

      final withPwdJson = NodeConfig.exportBackupJson(
        existing,
        includePasswords: true,
      );
      expect(withPwdJson.contains('super-secret-password'), isTrue);
    });

    test('parses backup and merges without wiping existing local passwords', () {
      final safeJson = NodeConfig.exportBackupJson(existing);
      final parsed = NodeConfig.parseBackupJson(safeJson);
      expect(parsed.length, 2);
      expect(parsed.first.password, '');

      final incomingWithNew = <NodeConfig>[
        parsed.first.copyWith(name: '公司办公机（重命名）'),
        NodeConfig(
          id: 'n3',
          name: '家里台式机',
          mode: NodeMode.direct,
          url: 'http://192.168.1.200:3721',
          createdAt: DateTime(2026, 12, 26),
        ),
      ];
      final res = NodeConfig.mergeImportedNodes(existing, incomingWithNew);
      expect(res.added, 1);
      expect(res.updated, 1);
      expect(res.merged.length, 3);
      expect(res.merged.first.name, '公司办公机（重命名）');
      // Preserves local password when imported item had empty password
      expect(res.merged.first.password, 'super-secret-password');
    });

    test('rejects invalid JSON with clear Chinese FormatException', () {
      expect(
        () => NodeConfig.parseBackupJson('not json'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => NodeConfig.parseBackupJson('{"foo": 1}'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('CodeHighlighter, SharedPayload & CacheStats', () {
    test('highlights keywords, strings, comments, numbers, and JSON keys', () {
      const base = TextStyle(fontSize: 12, color: Colors.black);
      final dartSpan = CodeHighlighter.highlight(
        code: '// comment\nfinal count = 42;\nfinal s = "hello";',
        language: 'dart',
        isDark: false,
        baseStyle: base,
      );
      expect(dartSpan.toPlainText(), contains('final count = 42;'));
      expect((dartSpan.children?.length ?? 0) > 4, isTrue);

      final jsonSpan = CodeHighlighter.highlight(
        code: '{"version": "1.8.0", "build": 26, "ok": true}',
        language: 'json',
        isDark: true,
        baseStyle: base,
      );
      expect(jsonSpan.toPlainText(), contains('"version"'));
      expect((jsonSpan.children?.length ?? 0) > 5, isTrue);
    });

    test('SharedPayload combines subject and text without duplicating', () {
      const p1 = SharedPayload(subject: '报错日志', text: 'Null check operator');
      expect(p1.combinedText, '报错日志\nNull check operator');

      const p2 = SharedPayload(subject: '相同标题', text: '相同标题 详细内容');
      expect(p2.combinedText, '相同标题 详细内容');
    });

    test('CacheStats formats bytes cleanly', () {
      expect(CacheStats.formatBytes(0), '0 B');
      expect(CacheStats.formatBytes(512), '512 B');
      expect(CacheStats.formatBytes(2048), '2.0 KB');
      expect(CacheStats.formatBytes(2 * 1024 * 1024), '2.00 MB');
    });
  });

  group('Widget layout verification at 390x844', () {
    testWidgets('Markdown bubble renders wide 5-col table + highlighted code without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final node = NodeConfig(
        id: 'n_md',
        name: 'Test',
        mode: NodeMode.direct,
        url: 'http://127.0.0.1:3721',
        createdAt: DateTime(2026, 12, 26),
      );
      final api = SwarmApiClient(node: node, authService: RelayAuthService());
      addTearDown(api.dispose);

      const mdText = '''
### 对比表格

| 模块 | 改动前状态 | 改动后状态 | 预期收益 | 实测耗时 |
| --- | --- | --- | --- | --- |
| 表格渲染 | 窄屏挤压成竖排单字 | 支持横向流畅滚动 | 可读性大幅提升 | 12ms |
| 代码高亮 | 单色纯文本显示 | 关键字与注释语法着色 | 排障定位更快 | 4ms |

```dart
// 示例高亮代码
Future<void> main() async {
  const version = "1.8.0";
  final count = 26;
}
```
''';

      const msg = ChatMessage(
        id: 'm1',
        role: 'assistant',
        text: mdText,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: ChatMessageBubble(message: msg, api: api),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('dart'), findsOneWidget);
      expect(find.text('复制代码'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MoreTab shows battery whitelist & cache manager rows cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final node = NodeConfig(
        id: 'n_more',
        name: '办公机',
        mode: NodeMode.direct,
        url: 'http://192.168.1.10:3721',
        createdAt: DateTime(2026, 12, 26),
      );

      var openedBattery = false;
      var openedCache = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: MoreTab(
            node: node,
            storage: NodeStorage(),
            snapshot: null,
            sseState: SseConnectionState.connected,
            usage: null,
            loadingUsage: false,
            a2aUnreadCount: 0,
            bgNotificationsEnabled: true,
            appVersion:
                const AppVersionInfo(versionName: '1.8.0', versionCode: 26),
            otaManifestUrl: '',
            otaAutoCheck: true,
            checkingOta: false,
            batteryExempt: false,
            onOpenBatteryGuide: () => openedBattery = true,
            cacheSizeLabel: '2.35 MB',
            onOpenCacheManager: () => openedCache = true,
            onRefreshUsage: () {},
            onOpenDetailedUsage: () {},
            onOpenTokenReceipt: () {},
            onConfigureOtaUrl: () {},
            onToggleOtaAutoCheck: (_) async {},
            onCheckOtaUpdate: () {},
            onOpenA2AInbox: () {},
            onToggleBgNotifications: (_) async {},
            onTestNotification: () {},
            onOpenWebFallback: () {},
            onSwitchNode: () {},
            onReconnect: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('后台防杀与电池白名单'),
        200,
      );
      expect(find.text('后台防杀与电池白名单'), findsOneWidget);
      expect(find.text('建议开启'), findsOneWidget);
      await tester.tap(find.text('后台防杀与电池白名单'));
      expect(openedBattery, isTrue);

      await tester.scrollUntilVisible(
        find.text('存储与缓存管理'),
        200,
      );
      expect(find.text('存储与缓存管理'), findsOneWidget);
      expect(find.text('2.35 MB'), findsOneWidget);
      await tester.tap(find.text('存储与缓存管理'));
      expect(openedCache, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
