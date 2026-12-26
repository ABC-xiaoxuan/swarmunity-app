import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/ota_update_service.dart';
import 'package:swarmunity_app/core/plugin_market_service.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/sse_client.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/plugin_market_models.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/more_tab.dart';
import 'package:swarmunity_app/pages/plugin_manager_page.dart';
import 'package:swarmunity_app/pages/plugin_standalone_page.dart';

/// 构造一个满足 ZIP 文件头与最小长度校验的模拟插件包字节。
Uint8List _makeFakeZipBytes(String tag) {
  final body = utf8.encode('FAKE-SWARMUNITY-PLUGIN-ZIP::$tag');
  return Uint8List.fromList(<int>[
    0x50, 0x4B, 0x03, 0x04, // PK\x03\x04 ZIP header
    ...body,
  ]);
}

class _FakeMarketNodeApi extends SwarmApiClient {
  _FakeMarketNodeApi()
      : super(
          node: NodeConfig(
            id: 'n-market',
            name: 'Local',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2026, 12, 26),
          ),
          authService: RelayAuthService(),
        );

  List<PluginRecord> plugins = <PluginRecord>[
    const PluginRecord(
      id: 'work-heatmap',
      name: '工作热力图',
      version: '1.4.0',
      description: 'GitHub 经典绿格子工作热力图',
      enabled: true,
      hasFrontend: true,
      hasBackend: true,
    ),
  ];

  int importCalls = 0;
  String? lastUninstalledId;

  @override
  Future<List<PluginRecord>> fetchPlugins() async => List<PluginRecord>.from(plugins);

  @override
  Future<List<PluginRecord>> importNodePluginZip(Uint8List zipBytes) async {
    importCalls++;
    final text = utf8.decode(zipBytes.sublist(4));
    if (text.contains('work-heatmap')) {
      plugins = plugins
          .map(
            (p) => p.id == 'work-heatmap'
                ? const PluginRecord(
                    id: 'work-heatmap',
                    name: '工作热力图',
                    version: '1.4.1',
                    description: 'GitHub 经典绿格子工作热力图',
                    enabled: true,
                    hasFrontend: true,
                    hasBackend: true,
                  )
                : p,
          )
          .toList();
    } else if (text.contains('wallpaper-studio')) {
      plugins = <PluginRecord>[
        ...plugins,
        const PluginRecord(
          id: 'wallpaper-studio',
          name: '背景壁纸工坊',
          version: '1.0.0',
          description: '自由更换背景壁纸',
          enabled: true,
          hasFrontend: true,
          hasBackend: true,
        ),
      ];
    }
    return List<PluginRecord>.from(plugins);
  }

  @override
  Future<List<PluginRecord>> uninstallNodePlugin(String pluginId) async {
    lastUninstalledId = pluginId;
    plugins = plugins.where((p) => p.id != pluginId).toList();
    return List<PluginRecord>.from(plugins);
  }
}

class _FakeMarketService extends PluginMarketService {
  _FakeMarketService({
    required this.catalog,
    required this.packages,
  });

  final List<MarketPlugin> catalog;
  final Map<String, Uint8List> packages;

  @override
  Future<List<MarketPlugin>> fetchCatalog() async => catalog;

  @override
  Future<Uint8List> downloadAndVerifyPackage(MarketPlugin plugin) async {
    final bytes = packages[plugin.pluginId];
    if (bytes == null) {
      throw const PluginMarketException('测试插件包缺失');
    }
    if (plugin.sha256.isNotEmpty) {
      final actual = PluginMarketService.computeSha256Hex(bytes);
      if (actual != plugin.sha256.toLowerCase()) {
        throw const PluginMarketException('SHA-256 不匹配');
      }
    }
    return bytes;
  }
}

void main() {
  group('MarketPlugin model & version comparison', () {
    test('parses official market JSON and compares versions accurately', () {
      final plugin = MarketPlugin.fromJson(<String, dynamic>{
        'plugin_id': 'work-heatmap',
        'name': '工作热力图',
        'summary': '绿格子热力图',
        'category': 'utility',
        'category_label': '效率工具',
        'icon': '📅',
        'author_name': 'alice',
        'latest_version': '1.4.1',
        'has_frontend': true,
        'has_backend': true,
        'has_assistant_skill': true,
        'file_size': 31418,
        'sha256': 'ABCDEF0123',
        'files': <String>['backend.py', 'plugin.json'],
        'download_url': '/api/plugins/work-heatmap/download',
        'install_prompt': '请帮我审计并安装 work-heatmap',
      });

      expect(plugin.pluginId, 'work-heatmap');
      expect(plugin.downloadUrl, 'https://www.smucloud.com/api/plugins/work-heatmap/download');
      expect(plugin.sha256, 'abcdef0123');
      expect(plugin.formattedSize, '30.7 KB');
      expect(plugin.isDesktopOriented, isFalse);

      expect(MarketPlugin.compareVersions('1.4.1', '1.4.0'), greaterThan(0));
      expect(MarketPlugin.compareVersions('v2.0.0', '1.12.9'), greaterThan(0));
      expect(MarketPlugin.compareVersions('1.4.1', '1.4.1'), 0);
      expect(MarketPlugin.compareVersions('1.3.9', '1.4.0'), lessThan(0));

      expect(
        plugin.statusAgainst(null),
        MarketPluginStatus.notInstalled,
      );
      expect(
        plugin.statusAgainst(
          const PluginRecord(id: 'work-heatmap', name: '工作热力图', version: '1.4.0'),
        ),
        MarketPluginStatus.updateAvailable,
      );
      expect(
        plugin.statusAgainst(
          const PluginRecord(id: 'work-heatmap', name: '工作热力图', version: '1.4.1'),
        ),
        MarketPluginStatus.installed,
      );

      final desktopPlugin = MarketPlugin.fromJson(<String, dynamic>{
        'plugin_id': 'code-workspace',
        'name': '代码工作区',
        'latest_version': '1.0.0',
      });
      expect(desktopPlugin.isDesktopOriented, isTrue);
    });
  });

  group('PluginMarketService HTTP & SHA-256 verification', () {
    test('fetches catalog, verifies matching SHA-256, and rejects tampered zip', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final goodZip = _makeFakeZipBytes('good-plugin');
      final goodHash = PluginMarketService.computeSha256Hex(goodZip);
      final badZip = _makeFakeZipBytes('tampered-plugin');

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        if (req.uri.path == '/api/plugins') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(<String, dynamic>{
            'ok': true,
            'plugins': <Map<String, dynamic>>[
              <String, dynamic>{
                'plugin_id': 'good-plugin',
                'name': '正版插件',
                'latest_version': '1.0.0',
                'sha256': goodHash,
                'download_url': '/api/plugins/good-plugin/download',
              },
              <String, dynamic>{
                'plugin_id': 'bad-plugin',
                'name': '篡改插件',
                'latest_version': '1.0.0',
                'sha256': goodHash,
                'download_url': '/api/plugins/bad-plugin/download',
              },
            ],
          }));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/plugins/good-plugin/download') {
          req.response.statusCode = 200;
          req.response.add(goodZip);
          await req.response.close();
          return;
        }
        if (req.uri.path == '/api/plugins/bad-plugin/download') {
          req.response.statusCode = 200;
          req.response.add(badZip);
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final service = PluginMarketService(
        baseUrl: 'http://127.0.0.1:${server.port}',
      );
      final catalog = await service.fetchCatalog();
      expect(catalog.length, 2);
      expect(catalog.first.pluginId, 'good-plugin');

      final downloaded = await service.downloadAndVerifyPackage(catalog[0]);
      expect(downloaded, goodZip);

      await expectLater(
        () => service.downloadAndVerifyPackage(catalog[1]),
        throwsA(
          isA<PluginMarketException>().having(
            (e) => e.message,
            'message',
            contains('SHA-256'),
          ),
        ),
      );
    });
  });

  group('PluginManagerPage market install, upgrade, audit & uninstall UI', () {
    testWidgets(
      'supports market browse, upgrade badge, direct install, assistant audit & uninstall at 390x844',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final heatmapZip = _makeFakeZipBytes('work-heatmap');
        final wallpaperZip = _makeFakeZipBytes('wallpaper-studio');
        final marketService = _FakeMarketService(
          catalog: <MarketPlugin>[
            MarketPlugin(
              pluginId: 'work-heatmap',
              name: '工作热力图',
              summary: 'GitHub 经典绿格子热力图',
              category: 'utility',
              categoryLabel: '效率工具',
              icon: '📅',
              authorName: 'dev',
              latestVersion: '1.4.1',
              hasFrontend: true,
              hasBackend: true,
              hasAssistantSkill: true,
              sha256: PluginMarketService.computeSha256Hex(heatmapZip),
              fileSize: heatmapZip.length,
              changelog: 'v1.4.1 修复图标',
              files: const <String>['backend.py', 'plugin.json'],
              downloadUrl: 'https://www.smucloud.com/api/plugins/work-heatmap/download',
              installPrompt: '请审计并安装 work-heatmap',
            ),
            MarketPlugin(
              pluginId: 'wallpaper-studio',
              name: '背景壁纸工坊',
              summary: '自定义背景壁纸与毛玻璃特效',
              category: 'ui',
              categoryLabel: '界面增强',
              icon: '🎨',
              authorName: 'dev',
              latestVersion: '1.0.0',
              hasFrontend: true,
              hasBackend: true,
              sha256: PluginMarketService.computeSha256Hex(wallpaperZip),
              fileSize: wallpaperZip.length,
              files: const <String>['backend.py', 'frontend/entry.js'],
              downloadUrl: 'https://www.smucloud.com/api/plugins/wallpaper-studio/download',
              installPrompt: '请审计并安装 wallpaper-studio',
            ),
          ],
          packages: <String, Uint8List>{
            'work-heatmap': heatmapZip,
            'wallpaper-studio': wallpaperZip,
          },
        );

        final api = _FakeMarketNodeApi();
        var prefs = const MobilePluginPrefs();
        var nodeChangedCount = 0;
        String? auditedPrompt;
        String? auditedName;

        await MobileTheme.setMode(AppThemeMode.appleLight);
        await tester.pumpWidget(
          MaterialApp(
            theme: MobileTheme.buildMaterialTheme(),
            home: PluginManagerPage(
              api: api,
              initialPrefs: prefs,
              marketService: marketService,
              assistantName: '清禾',
              onUpdatePrefs: (next) async => prefs = next,
              onNodePluginsChanged: () => nodeChangedCount++,
              onSendInstallPromptToAssistant: (prompt, name) async {
                auditedPrompt = prompt;
                auditedName = name;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 已安装页直接展示市场发现的升级按钮与角标
        expect(find.text('升级 v1.4.1'), findsOneWidget);
        expect(find.text('1'), findsOneWidget);

        // 切到插件市场页
        await tester.tap(find.text('插件市场'));
        await tester.pumpAndSettle();

        expect(find.text('背景壁纸工坊'), findsOneWidget);
        expect(find.text('安装'), findsOneWidget);
        expect(find.text('升级'), findsOneWidget);

        // 点击「安装」→ 弹出含后端确认对话框 → 确认直装
        await tester.tap(find.text('安装'));
        await tester.pumpAndSettle();
        expect(find.textContaining('backend.py'), findsOneWidget);

        await tester.tap(find.text('校验并安装'));
        await tester.pumpAndSettle();

        expect(api.importCalls, 1);
        expect(nodeChangedCount, 1);
        expect(find.text('已安装'), findsAtLeastNWidgets(2));

        // 点开「工作热力图」详情并点击「让清禾先审计源码再安装」
        await tester.tap(find.text('工作热力图'));
        await tester.pumpAndSettle();
        expect(find.text('让清禾先审计源码再安装'), findsOneWidget);

        await tester.tap(find.text('让清禾先审计源码再安装'));
        await tester.pumpAndSettle();
        expect(auditedName, '工作热力图');
        expect(auditedPrompt, contains('work-heatmap'));

        // 等待顶部提示胶囊淡出后切回已安装页并卸载「背景壁纸工坊」
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        await tester.tap(find.text('已安装').first);
        await tester.pumpAndSettle();

        final uninstallBtn = find.text('卸载').last;
        await tester.ensureVisible(uninstallBtn);
        await tester.pumpAndSettle();
        await tester.tap(uninstallBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认卸载'));
        await tester.pumpAndSettle();

        expect(api.lastUninstalledId, 'wallpaper-studio');
        expect(nodeChangedCount, 2);
        expect(tester.takeException(), isNull);
      },
    );

    test('PluginRecord ui_target, assistant skill & PluginStandalonePage URL builder', () {
      final desktop = PluginRecord.fromJson(<String, dynamic>{
        'id': 'custom-ide',
        'name': '宽屏工作区',
        'ui_target': 'desktop_only',
        'enabled': true,
        'has_frontend': true,
      });
      expect(desktop.isDesktopOnly, isTrue);
      expect(desktop.supportsStandaloneView, isFalse);

      final assistantOnly = PluginRecord.fromJson(<String, dynamic>{
        'id': 'im-relay',
        'name': 'IM 发文件',
        'enabled': true,
        'has_frontend': false,
        'has_assistant': true,
        'assistant_summary': '发送文件到钉钉与飞书',
      });
      expect(assistantOnly.isAssistantOnly, isTrue);
      expect(assistantOnly.supportsStandaloneView, isFalse);

      final heatmap = PluginRecord.fromJson(<String, dynamic>{
        'id': 'work-heatmap',
        'name': '工作热力图',
        'ui_target': 'all',
        'enabled': true,
        'has_frontend': true,
      });
      expect(heatmap.supportsStandaloneView, isTrue);

      expect(
        PluginStandalonePage.buildStandaloneUrl(
          baseUrl: 'https://r1.smucloud.com/',
          pluginId: 'work-heatmap',
          isDark: false,
        ),
        'https://r1.smucloud.com/?plugin_only=work-heatmap&theme=light',
      );
      expect(
        PluginStandalonePage.buildStandaloneUrl(
          baseUrl: 'https://example.com/zl',
          pluginId: 'wallpaper-studio',
          isDark: true,
        ),
        'https://example.com/zl/?plugin_only=wallpaper-studio&theme=dark',
      );
    });

    testWidgets(
      'MoreTab renders quick plugin launch strip excluding desktop_only and native plugins at 390x844',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        PluginRecord? opened;
        await MobileTheme.setMode(AppThemeMode.appleLight);
        await tester.pumpWidget(
          MaterialApp(
            theme: MobileTheme.buildMaterialTheme(),
            home: MoreTab(
              node: NodeConfig(
                id: 'n1',
                name: 'Plus',
                mode: NodeMode.direct,
                url: 'http://127.0.0.1:3721',
                createdAt: DateTime(2026, 12, 26),
              ),
              storage: NodeStorage(),
              snapshot: null,
              sseState: SseConnectionState.connected,
              usage: null,
              loadingUsage: false,
              a2aUnreadCount: 0,
              bgNotificationsEnabled: true,
              appVersion: const AppVersionInfo(versionName: '1.13.0', versionCode: 32),
              otaManifestUrl: '',
              otaAutoCheck: false,
              checkingOta: false,
              nodePlugins: const <PluginRecord>[
                PluginRecord(
                  id: 'work-heatmap',
                  name: '工作热力图',
                  enabled: true,
                  hasFrontend: true,
                ),
                PluginRecord(
                  id: 'code-workspace',
                  name: '代码工作区',
                  uiTarget: 'desktop_only',
                  enabled: true,
                  hasFrontend: true,
                ),
                PluginRecord(
                  id: 'dafeiyu-pet',
                  name: '大肥鱼动态灵宠',
                  enabled: true,
                  hasFrontend: true,
                ),
              ],
              onOpenPluginManager: () {},
              onOpenStandalonePlugin: (p) => opened = p,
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

        expect(find.text('工作热力图'), findsOneWidget);
        expect(find.text('代码工作区'), findsNothing);

        await tester.tap(find.text('工作热力图'));
        await tester.pumpAndSettle();
        expect(opened?.id, 'work-heatmap');
        expect(tester.takeException(), isNull);
      },
    );
  });
}
