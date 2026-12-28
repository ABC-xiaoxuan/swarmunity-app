import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/notification_service.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/sse_client.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/style_mirror_models.dart';
import 'package:swarmunity_app/pages/style_mirror_page.dart';
import 'package:swarmunity_app/widgets/ota_update_sheet.dart';

class _FakeStyleApi extends SwarmApiClient {
  _FakeStyleApi()
      : super(
          node: NodeConfig(
            id: 'style-node',
            name: 'Style Node',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2026, 12, 28),
          ),
          authService: RelayAuthService(),
        );

  int addRuleCalls = 0;

  @override
  Future<StyleMirrorState> fetchStyleMirror() async {
    return StyleMirrorState.fromJson(const <String, dynamic>{
      'profile': <String, dynamic>{
        'version': 1,
        'identity_summary': '简洁务实',
        'rules': <dynamic>[],
      },
      'config': <String, dynamic>{},
      'stats': <String, dynamic>{},
    });
  }

  @override
  Future<StyleMirrorState?> addStyleRule({
    required String category,
    required String trigger,
    required String pattern,
    bool locked = true,
  }) async {
    addRuleCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    return StyleMirrorState.fromJson(<String, dynamic>{
      'profile': <String, dynamic>{
        'version': 2,
        'identity_summary': '简洁务实',
        'rules': <dynamic>[
          <String, dynamic>{
            'id': 'r1',
            'category': category,
            'trigger': trigger,
            'pattern': pattern,
            'locked': locked,
          },
        ],
      },
      'config': <String, dynamic>{},
      'stats': <String, dynamic>{},
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SwarmSseClient does not spawn duplicate loops across rapid pause/resume',
      () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var activeConnections = 0;
    var maxConcurrentConnections = 0;
    var failFirst = true;

    server.listen((req) async {
      if (req.uri.path != '/api/events') {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }
      if (failFirst) {
        // 首次返回 503 让旧循环进入退避等待
        failFirst = false;
        req.response.statusCode = 503;
        await req.response.close();
        return;
      }
      activeConnections++;
      if (activeConnections > maxConcurrentConnections) {
        maxConcurrentConnections = activeConnections;
      }
      req.response.headers.set('content-type', 'text/event-stream');
      req.response.write(': keepalive\n\n');
      await req.response.flush();
      try {
        await req.response.done;
      } catch (_) {
      } finally {
        activeConnections--;
      }
    });

    final node = NodeConfig(
      id: 'sse-test',
      name: 'SSE Test',
      mode: NodeMode.direct,
      url: 'http://127.0.0.1:${server.port}',
      createdAt: DateTime(2026, 12, 28),
    );
    final api = SwarmApiClient(node: node, authService: RelayAuthService());
    final sse = SwarmSseClient(api: api);

    try {
      sse.start();
      // 等首次 503 触发旧循环进入 2s 退避等待
      await Future<void>.delayed(const Duration(milliseconds: 120));
      // 模拟快速切后台再回前台
      sse.pause();
      sse.resume();
      // 等待超过旧循环 2s 退避时间，确认旧循环已作废退出，不会叠出第二条连接
      await Future<void>.delayed(const Duration(milliseconds: 2300));
      expect(maxConcurrentConnections, equals(1));
    } finally {
      await sse.dispose();
      api.dispose();
      await server.close(force: true);
    }
  });

  test('NotificationService.startBackgroundMonitor passes Plus metadata',
      () async {
    final recorded = <MethodCall>[];
    const notifChannel =
        MethodChannel('com.swarmunity.swarmunity_app/notifications');
    const permChannel =
        MethodChannel('flutter.baseflow.com/permissions/methods');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permChannel, (call) async {
      if (call.method == 'checkPermissionStatus') return 1; // granted
      if (call.method == 'requestPermissions') return <int, int>{17: 1};
      return 1;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(notifChannel, (call) async {
      recorded.add(call);
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(permChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notifChannel, null);
    });

    final plusNode = NodeConfig(
      id: 'plus-1',
      name: 'Swarmunity Plus',
      mode: NodeMode.plus,
      url: 'https://www.smucloud.com',
      nodeId: 'user@example.com',
      password: 'secret',
      resolvedWorkbenchUrl: 'https://r1.smucloud.com',
      createdAt: DateTime(2026, 12, 28),
    );

    final ok = await NotificationService.startBackgroundMonitor(
      node: plusNode,
      cookieHeader: 'sid=abc',
    );
    expect(ok, isTrue);
    expect(recorded, hasLength(1));
    final args = Map<String, dynamic>.from(recorded.single.arguments as Map);
    expect(args['baseUrl'], 'https://r1.smucloud.com');
    expect(args['isPlus'], isTrue);
    expect(args['isRelay'], isFalse);
    expect(args['portalUrl'], 'https://www.smucloud.com');
    expect(args['nodeId'], 'user@example.com');
  });

  testWidgets('showOtaConfigDialog disposes controller safely after close',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = NodeStorage();
    await MobileTheme.setMode(AppThemeMode.appleLight);

    String? savedUrl;
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  savedUrl = await showOtaConfigDialog(
                    ctx,
                    storage: storage,
                    currentUrl: 'https://example.com/latest.json',
                  );
                },
                child: const Text('OPEN_OTA'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_OTA'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://example.com/v2/latest.json',
    );
    await tester.tap(find.text('保存地址'));
    // 完整跑完退场动画，验证不会触发 TextEditingController used after dispose
    await tester.pumpAndSettle();
    expect(savedUrl, 'https://example.com/v2/latest.json');
    expect(tester.takeException(), isNull);
  });

  testWidgets('StyleMirrorPage add-rule dialog prevents double-submit & disposes safely',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeStyleApi();
    await MobileTheme.setMode(AppThemeMode.appleLight);

    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: StyleMirrorPage(api: api),
      ),
    );
    await tester.pumpAndSettle();

    final addRuleBtn = find.text('加铁律');
    await tester.ensureVisible(addRuleBtn);
    await tester.pumpAndSettle();
    await tester.tap(addRuleBtn);
    await tester.pumpAndSettle();

    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), '改动较大前');
    await tester.enterText(fields.at(1), '先给方案确认');

    // 快速连点两次「保存并锁定」，只应提交 1 次
    await tester.tap(find.text('保存并锁定'));
    await tester.pump(const Duration(milliseconds: 20));
    await tester.tap(find.text('保存中…'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(api.addRuleCalls, equals(1));
    expect(tester.takeException(), isNull);
  });
}
