import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/plugin_manager_page.dart';

class _FakePluginApi extends SwarmApiClient {
  _FakePluginApi()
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

  List<PluginRecord> plugins = const <PluginRecord>[
    PluginRecord(
      id: 'dafeiyu-pet',
      name: '大肥鱼动态灵宠',
      version: '1.6.0',
      description: '自主动态交互灵宠',
      enabled: true,
    ),
    PluginRecord(
      id: 'wallpaper-studio',
      name: '背景壁纸工坊',
      version: '1.0.0',
      description: '自由更换页面背景壁纸',
      enabled: false,
    ),
  ];

  String? lastToggledId;
  bool? lastToggledEnabled;

  @override
  Future<List<PluginRecord>> fetchPlugins() async => plugins;

  @override
  Future<List<PluginRecord>> toggleNodePlugin(
    String pluginId, {
    required bool enabled,
  }) async {
    lastToggledId = pluginId;
    lastToggledEnabled = enabled;
    plugins = plugins
        .map(
          (p) => p.id == pluginId
              ? PluginRecord(
                  id: p.id,
                  name: p.name,
                  version: p.version,
                  description: p.description,
                  enabled: enabled,
                )
              : p,
        )
        .toList();
    return plugins;
  }
}

void main() {
  test('PluginRecord parses /api/plugins JSON cleanly', () {
    final rec = PluginRecord.fromJson(<String, dynamic>{
      'id': 'dafeiyu-pet',
      'name': '大肥鱼动态灵宠',
      'version': '1.6.0',
      'enabled': true,
      'has_frontend': true,
      'has_backend': true,
      'backend_loaded': true,
    });
    expect(rec.id, 'dafeiyu-pet');
    expect(rec.enabled, isTrue);
    expect(rec.hasNativeMobileSupport, isTrue);
  });

  testWidgets(
      'PluginManagerPage renders both phone and node plugin sections cleanly at 390x844',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakePluginApi();
    var prefs = const MobilePluginPrefs();
    var nodeChangedCount = 0;

    await MobileTheme.setMode(AppThemeMode.appleLight);
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: PluginManagerPage(
          api: api,
          initialPrefs: prefs,
          onUpdatePrefs: (next) async => prefs = next,
          onNodePluginsChanged: () => nodeChangedCount++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('插件管理'), findsOneWidget);
    expect(find.text('3/3 已开'), findsOneWidget);
    expect(find.text('背景壁纸工坊'), findsOneWidget);
    expect(find.text('手机原生'), findsOneWidget);

    // Toggle phone-side pet switch (first switch in list)
    await tester.tap(find.byType(GestureDetector).at(0));
    await tester.pumpAndSettle();

    // Verify remote toggle on wallpaper-studio (last switch)
    final switches = find.byWidgetPredicate(
      (w) => w is AnimatedContainer && w.constraints?.maxWidth == 46,
    );
    await tester.tap(switches.last);
    await tester.pumpAndSettle();

    expect(api.lastToggledId, 'wallpaper-studio');
    expect(api.lastToggledEnabled, isTrue);
    expect(nodeChangedCount, 1);
    expect(tester.takeException(), isNull);
  });
}
