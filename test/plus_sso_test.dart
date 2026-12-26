import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/node_storage.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/pages/node_list_page.dart';

class _MemoryNodeStorage extends NodeStorage {
  List<NodeConfig> _nodes = <NodeConfig>[];

  @override
  Future<List<NodeConfig>> loadNodes() async => _nodes;

  @override
  Future<void> saveNodes(List<NodeConfig> nodes) async {
    _nodes = List<NodeConfig>.from(nodes);
  }
}

void main() {
  group('NodeConfig Plus mode serialization & backup compatibility', () {
    test('round-trips Plus, Relay, and Direct nodes with backward compatibility', () {
      final legacyJson = jsonEncode([
        {
          'id': 'legacy-relay',
          'name': '旧自建中继',
          'mode': 'relay',
          'url': 'https://old.example.com/zl',
          'nodeId': 'mac-old',
          'password': 'old-secret-password',
          'order': 0,
          'createdAt': '2026-12-24T00:00:00.000Z',
        },
        {
          'id': 'legacy-direct',
          'name': '局域网直连',
          'mode': 'direct',
          'url': 'http://192.168.1.50:3721',
          'order': 1,
          'createdAt': '2026-12-24T00:00:00.000Z',
        },
      ]);

      final decodedLegacy = NodeConfig.decodeList(legacyJson);
      expect(decodedLegacy.length, 2);
      expect(decodedLegacy[0].isRelay, isTrue);
      expect(decodedLegacy[0].resolvedWorkbenchUrl, '');
      expect(decodedLegacy[1].isDirect, isTrue);

      final plusNode = NodeConfig(
        id: 'plus-1',
        name: 'Swarmunity Plus',
        mode: NodeMode.plus,
        url: NodeConfig.defaultPlusPortalUrl,
        nodeId: 'alice@example.com',
        password: 'plus-password-123',
        resolvedWorkbenchUrl: 'https://r1.smucloud.com',
        order: 2,
        createdAt: DateTime.utc(2026, 12, 26),
      );

      expect(plusNode.isPlus, isTrue);
      expect(plusNode.requiresAuth, isTrue);
      expect(plusNode.portalBaseUrl, 'https://www.smucloud.com');
      expect(plusNode.normalizedBaseUrl, 'https://r1.smucloud.com');
      expect(plusNode.entryUrl, 'https://r1.smucloud.com/');
      expect(plusNode.loginUrl, 'https://www.smucloud.com/api/auth/login');

      final encoded = NodeConfig.encodeList([...decodedLegacy, plusNode]);
      final restored = NodeConfig.decodeList(encoded);
      expect(restored.length, 3);
      expect(restored[2].mode, NodeMode.plus);
      expect(restored[2].nodeId, 'alice@example.com');
      expect(restored[2].resolvedWorkbenchUrl, 'https://r1.smucloud.com');

      // Backup export strips password by default and merges cleanly without duplicating
      final safeBackup = NodeConfig.exportBackupJson(restored);
      expect(safeBackup.contains('plus-password-123'), isFalse);
      final parsedBackup = NodeConfig.parseBackupJson(safeBackup);
      final mergeRes = NodeConfig.mergeImportedNodes(restored, parsedBackup);
      expect(mergeRes.added, 0);
      expect(mergeRes.updated, 3);
      expect(mergeRes.merged[2].password, 'plus-password-123');
    });
  });

  group('RelayAuthService Swarmunity Plus SSO multi-hop login', () {
    late HttpServer portalServer;
    late HttpServer workbenchServer;
    HttpOverrides? prevOverrides;
    bool portalSawValidCookie = false;
    bool workbenchSawPortalCookieLeak = false;
    bool workbenchExpiredOnce = false;
    int loginCallCount = 0;

    setUp(() async {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      portalSawValidCookie = false;
      workbenchSawPortalCookieLeak = false;
      workbenchExpiredOnce = false;
      loginCallCount = 0;

      // Workbench mock on localhost:<portB>
      workbenchServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      workbenchServer.listen((HttpRequest req) async {
        final cookieHdr = req.headers.value(HttpHeaders.cookieHeader) ?? '';
        if (cookieHdr.contains('portal_sid=')) {
          workbenchSawPortalCookieLeak = true;
        }

        if (req.uri.path == '/sso/callback') {
          final token = req.uri.queryParameters['token'];
          if (token == 'valid-sso-ticket') {
            req.response.statusCode = 302;
            req.response.headers.add(
              HttpHeaders.setCookieHeader,
              'wb_session=wb_secret_cookie_v$loginCallCount; Path=/; HttpOnly',
            );
            req.response.headers.set(HttpHeaders.locationHeader, '/');
            await req.response.close();
            return;
          }
          req.response.statusCode = 302;
          req.response.headers.set(HttpHeaders.locationHeader, '/login');
          await req.response.close();
          return;
        }

        if (req.uri.path == '/') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.html;
          req.response.write('<html><body>Workbench Ready</body></html>');
          await req.response.close();
          return;
        }

        if (req.uri.path == '/api/auth/me') {
          if (cookieHdr.contains('wb_session=wb_secret_cookie_v')) {
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'authenticated': true,
              'node_online': true,
              'hostname': 'studio-mac',
              'email': 'alice@example.com',
            }));
          } else {
            req.response.statusCode = 401;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({'detail': 'unauthorized'}));
          }
          await req.response.close();
          return;
        }

        if (req.uri.path == '/api/brand') {
          if (!workbenchExpiredOnce) {
            workbenchExpiredOnce = true;
            req.response.statusCode = 401;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({'detail': 'session expired'}));
            await req.response.close();
            return;
          }
          if (cookieHdr.contains('wb_session=wb_secret_cookie_v2')) {
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'name': '清禾 Plus',
              'assistant_name': '清禾',
            }));
          } else {
            req.response.statusCode = 401;
            req.response.write('{"detail":"stale cookie"}');
          }
          await req.response.close();
          return;
        }

        req.response.statusCode = 404;
        await req.response.close();
      });

      // Portal mock on 127.0.0.1:<portA>
      portalServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      portalServer.listen((HttpRequest req) async {
        final cookieHdr = req.headers.value(HttpHeaders.cookieHeader) ?? '';

        if (req.method == 'POST' && req.uri.path == '/api/auth/login') {
          final body = await utf8.decoder.bind(req).join();
          final map = jsonDecode(body) as Map<String, dynamic>;
          final email = map['email'];
          final pwd = map['password'];
          final nextUrl = map['next_url'];

          if (email == 'alice@example.com' && pwd == 'correct-secret') {
            loginCallCount++;
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            req.response.headers.add(
              HttpHeaders.setCookieHeader,
              'portal_sid=portal_only_secret; Path=/; HttpOnly',
            );
            req.response.write(jsonEncode({
              'ok': true,
              'redirect': nextUrl ?? '/go-workbench?next=%2F',
            }));
            await req.response.close();
            return;
          }

          if (email == 'unbound@example.com' && pwd == 'correct-secret') {
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.json;
            req.response.headers.add(
              HttpHeaders.setCookieHeader,
              'portal_sid=unbound_sid; Path=/; HttpOnly',
            );
            req.response.write(jsonEncode({
              'ok': true,
              'redirect': '/go-workbench?next=%2F',
            }));
            await req.response.close();
            return;
          }

          req.response.statusCode = 401;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'detail': '邮箱或密码错误'}));
          await req.response.close();
          return;
        }

        if (req.uri.path == '/go-workbench') {
          if (cookieHdr.contains('portal_sid=portal_only_secret')) {
            portalSawValidCookie = true;
            req.response.statusCode = 302;
            // Redirect to a DIFFERENT host ("localhost") to verify cross-host Cookie isolation!
            req.response.headers.set(
              HttpHeaders.locationHeader,
              'http://localhost:${workbenchServer.port}/sso/callback?token=valid-sso-ticket',
            );
            await req.response.close();
            return;
          }
          if (cookieHdr.contains('portal_sid=unbound_sid')) {
            req.response.statusCode = 302;
            req.response.headers.set(HttpHeaders.locationHeader, '/login');
            await req.response.close();
            return;
          }
          req.response.statusCode = 302;
          req.response.headers.set(HttpHeaders.locationHeader, '/login');
          await req.response.close();
          return;
        }

        if (req.uri.path == '/login') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.html;
          req.response.write('<html><body>Please login</body></html>');
          await req.response.close();
          return;
        }

        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDown(() async {
      HttpOverrides.global = prevOverrides;
      await portalServer.close(force: true);
      await workbenchServer.close(force: true);
    });

    test('follows multi-hop 302, isolates cross-host cookies, resolves workbench origin & verifies /api/auth/me',
        () async {
      final auth = RelayAuthService();
      final node = NodeConfig(
        id: 'p1',
        name: 'Swarmunity Plus',
        mode: NodeMode.plus,
        url: 'http://127.0.0.1:${portalServer.port}',
        nodeId: 'alice@example.com',
        password: 'correct-secret',
        createdAt: DateTime(2026, 12, 26),
      );

      final res = await auth.login(node);
      expect(res.ok, isTrue);
      expect(portalSawValidCookie, isTrue);
      // Host-only portal cookie MUST NOT leak to workbench host
      expect(workbenchSawPortalCookieLeak, isFalse);
      expect(res.resolvedUrl, 'http://localhost:${workbenchServer.port}');
      expect(res.hostname, 'studio-mac');
      expect(res.nodeOnline, isTrue);
      expect(res.cookies.any((c) => c.name == 'wb_session'), isTrue);

      // Verify SwarmApiClient auto-relogins via loginPlus on 401 and succeeds on retry
      String? updatedResolvedUrl;
      final api = SwarmApiClient(
        node: node.copyWith(resolvedWorkbenchUrl: res.resolvedUrl),
        authService: auth,
        initialCookies: res.cookies,
        onResolvedUrlUpdated: (u) => updatedResolvedUrl = u,
      );
      addTearDown(api.dispose);

      expect(api.baseUrl, 'http://localhost:${workbenchServer.port}');
      final brand = await api.fetchBrand();
      expect(brand, isNotNull);
      expect(brand!.name, '清禾 Plus');
      expect(loginCallCount, 2); // initial login + 401 silent refresh
      expect(updatedResolvedUrl, isNull); // origin stayed identical
    });

    test('handles wrong password cleanly without leaking password or cookies', () async {
      final auth = RelayAuthService();
      final node = NodeConfig(
        id: 'p-bad',
        name: 'Plus Bad',
        mode: NodeMode.plus,
        url: 'http://127.0.0.1:${portalServer.port}',
        nodeId: 'alice@example.com',
        password: 'wrong-secret-xyz',
        createdAt: DateTime(2026, 12, 26),
      );

      final res = await auth.login(node);
      expect(res.ok, isFalse);
      expect(res.statusCode, 401);
      expect(res.errorMessage, contains('邮箱或密码错误'));
      expect(res.errorMessage, isNot(contains('wrong-secret-xyz')));
    });

    test('reports clear Chinese error when /go-workbench bounces back to /login', () async {
      final auth = RelayAuthService();
      final node = NodeConfig(
        id: 'p-unbound',
        name: 'Plus Unbound',
        mode: NodeMode.plus,
        url: 'http://127.0.0.1:${portalServer.port}',
        nodeId: 'unbound@example.com',
        password: 'correct-secret',
        createdAt: DateTime(2026, 12, 26),
      );

      final res = await auth.login(node);
      expect(res.ok, isFalse);
      expect(res.errorMessage, contains('退回登录页'));
      expect(res.errorMessage, isNot(contains('correct-secret')));
    });
  });

  group('NodeListPage Plus editor UI', () {
    testWidgets('renders 3-mode selector and smucloud.com one-tap switch hint cleanly at 390x844',
        (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await MobileTheme.setMode(AppThemeMode.appleLight);
      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: NodeListPage(
            storage: _MemoryNodeStorage(),
            authService: RelayAuthService(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // NodeListPage home shows OTA update entry directly without entering any node
      expect(find.text('检查更新'), findsOneWidget);

      await tester.tap(find.text('添加节点'));
      await tester.pumpAndSettle();

      // Default mode shows ☁️ Plus with email/password & collapsed default portal URL
      expect(find.text('☁️ Plus'), findsOneWidget);
      expect(find.text('公网中继'), findsOneWidget);
      expect(find.text('局域网直连'), findsOneWidget);
      expect(find.text('官网用户名 / 邮箱'), findsOneWidget);
      expect(find.text('官网登录密码'), findsOneWidget);
      expect(find.textContaining('https://www.smucloud.com'), findsOneWidget);

      // Switch to 公网中继 and type a smucloud.com URL -> hint banner appears
      await tester.tap(find.text('公网中继'));
      await tester.pumpAndSettle();

      final urlField = find.widgetWithText(TextFormField, '中继地址 URL');
      expect(urlField, findsOneWidget);
      await tester.enterText(urlField, 'https://r1.smucloud.com');
      await tester.pumpAndSettle();

      expect(find.textContaining('smucloud.com'), findsWidgets);
      expect(find.text('一键切换'), findsOneWidget);

      // Tap one-tap switch -> returns to Plus mode with default portal URL
      await tester.tap(find.text('一键切换'));
      await tester.pumpAndSettle();

      expect(find.text('官网用户名 / 邮箱'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
