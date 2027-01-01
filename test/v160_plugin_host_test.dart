import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/plugin_host_bridge.dart';
import 'package:swarmunity_app/core/plugin_market_service.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/sse_client.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/plugin_market_models.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/plugin_manager_page.dart';
import 'package:swarmunity_app/pages/workbench_tab.dart';

class _FakeUniversalPluginApi extends SwarmApiClient {
  _FakeUniversalPluginApi(this.plugins)
      : super(
          node: NodeConfig(
            id: 'node-v160',
            name: 'V160 Node',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2027, 1, 2),
          ),
          authService: RelayAuthService(),
        );

  final List<PluginRecord> plugins;

  @override
  Future<List<PluginRecord>> fetchPlugins() async => plugins;
}

class _EmptyMarketService extends PluginMarketService {
  @override
  Future<List<MarketPlugin>> fetchCatalog({bool forceRefresh = false}) async =>
      const <MarketPlugin>[];
}

void main() {
  group('v1.16.0 PluginHostBridge & MobilePluginPrefs 单元测试', () {
    test('PluginHostBridge 生成移动端自适应样式与原生桥引导脚本', () {
      final css = PluginHostBridge.buildResponsiveCss(isDark: true);
      expect(css, contains('max-width: 100vw'));
      expect(css, contains('max-height: 92dvh'));
      expect(css, contains('safe-area-inset-bottom'));

      final js = PluginHostBridge.buildBootstrapJs(
        pluginId: 'work-brief',
        fitMobile: true,
        isDark: false,
      );
      expect(js, contains('__SWARMUNITY_APP_SET_FIT__'));
      expect(js, contains('download_data_url'));
      expect(js, contains('open_file'));
      expect(js, contains('window.SwarmunityApp'));
      expect(js, contains('window.Notification'));
      expect(js, contains('empty_overlay_hint'));
    });

    test('MobilePluginPrefs 默认不置顶，手动置顶支持切换且限制最多 6 个', () {
      var prefs = const MobilePluginPrefs();
      expect(prefs.pinnedPluginIds, isEmpty);

      for (var i = 1; i <= 6; i++) {
        final next = prefs.togglePinned('plugin-$i');
        expect(next, isNotNull);
        prefs = next!;
        expect(prefs.isPinned('plugin-$i'), isTrue);
      }
      expect(prefs.pinnedPluginIds.length, 6);

      // 第 7 个置顶被拒绝（返回 null）
      expect(prefs.togglePinned('plugin-7'), isNull);

      // 取消置顶后可重新加入新插件
      final removed = prefs.togglePinned('plugin-3')!;
      expect(removed.isPinned('plugin-3'), isFalse);
      expect(removed.pinnedPluginIds.length, 5);
      final added = removed.togglePinned('plugin-7')!;
      expect(added.isPinned('plugin-7'), isTrue);
      expect(added.pinnedPluginIds.length, 6);
    });
  });

  group('v1.16.0 插件中心置顶与工作台快捷条组件测试', () {
    final samplePlugins = <PluginRecord>[
      const PluginRecord(
        id: 'work-brief',
        name: '工作简报',
        version: '1.2.0',
        description: '生成可保存海报',
        enabled: true,
        hasFrontend: true,
        hasBackend: true,
        hasAssistant: true,
        assistantSummary: '汇总今日工作简报',
      ),
      const PluginRecord(
        id: 'code-workspace',
        name: '代码工作台',
        version: '1.0.2',
        uiTarget: 'desktop_only',
        enabled: true,
        hasFrontend: true,
      ),
    ];

    testWidgets('PluginManagerPage 支持双用插件「置顶」「找清禾用」及桌面插件「缩放预览」',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeUniversalPluginApi(samplePlugins);
      MobilePluginPrefs savedPrefs = const MobilePluginPrefs();
      PluginRecord? openedPlugin;
      PluginRecord? assistantPlugin;

      await tester.pumpWidget(
        MaterialApp(
          home: PluginManagerPage(
            api: api,
            initialPrefs: savedPrefs,
            marketService: _EmptyMarketService(),
            onUpdatePrefs: (next) async {
              savedPrefs = next;
            },
            onNodePluginsChanged: () {},
            onOpenPluginInWeb: (p) async {
              openedPlugin = p;
            },
            onUsePluginWithAssistant: (p) async {
              assistantPlugin = p;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 滚动到电脑节点插件区域
      final workBriefFinder = find.text('工作简报');
      await tester.scrollUntilVisible(workBriefFinder, 250);
      await tester.pumpAndSettle();

      // 双用插件同时有「打开」「置顶」「找清禾用」
      expect(find.text('打开'), findsOneWidget);
      expect(find.text('找清禾用'), findsOneWidget);
      expect(find.text('置顶'), findsWidgets);

      // 点「置顶」持久化并切换为「已置顶」
      await tester.tap(find.text('置顶').first);
      await tester.pumpAndSettle();
      expect(savedPrefs.isPinned('work-brief'), isTrue);
      expect(find.text('已置顶'), findsOneWidget);

      // 点「找清禾用」触发助理联动
      await tester.tap(find.text('找清禾用'));
      await tester.pumpAndSettle();
      expect(assistantPlugin?.id, 'work-brief');

      // 桌面插件仍支持「缩放预览」打开
      final desktopPreview = find.text('缩放预览');
      await tester.scrollUntilVisible(desktopPreview, 250);
      await tester.tap(desktopPreview);
      await tester.pumpAndSettle();
      expect(openedPlugin?.id, 'code-workspace');
    });

    testWidgets('WorkbenchTab 默认无置顶条；手动置顶后展示快捷胶囊并可直达插件',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeUniversalPluginApi(samplePlugins);
      final snap = DashboardSnapshot(
        generatedAt: '2027-01-02T00:00:00Z',
        acpAlive: true,
        items: const <ManagedWorkItem>[],
      );

      // 1) 默认 pinnedPlugins 为空时不渲染工作简报胶囊
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkbenchTab(
              nodeName: 'V160 Node',
              brand: const BrandInfo(name: '清禾'),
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
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('工作简报'), findsNothing);

      // 2) 手动置顶后展示胶囊，点击触发 onOpenPinnedPlugin
      PluginRecord? tapped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkbenchTab(
              nodeName: 'V160 Node',
              brand: const BrandInfo(name: '清禾'),
              api: api,
              snapshot: snap,
              sseState: SseConnectionState.connected,
              usage: null,
              a2aUnreadCount: 0,
              pinnedPlugins: <PluginRecord>[samplePlugins.first],
              onOpenPinnedPlugin: (p) => tapped = p,
              onRefresh: () async {},
              onOpenSession: (_) {},
              onOpenA2A: () {},
              onOpenUsage: () {},
              onOpenWebFallback: () {},
              onOpenNewModal: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('工作简报'), findsOneWidget);

      await tester.tap(find.text('工作简报'));
      await tester.pumpAndSettle();
      expect(tapped?.id, 'work-brief');
    });
  });
}
