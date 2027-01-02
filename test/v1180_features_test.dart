import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/models/v170_models.dart';
import 'package:swarmunity_app/models/v180_models.dart';
import 'package:swarmunity_app/pages/knowledge_memory_page.dart';
import 'package:swarmunity_app/pages/persona_brand_page.dart';
import 'package:swarmunity_app/pages/server_ops_page.dart';
import 'package:swarmunity_app/pages/workbench_tab.dart';
import 'package:swarmunity_app/widgets/markdown_bubble.dart';

class _FakeV1180Api extends SwarmApiClient {
  _FakeV1180Api()
      : super(
          node: NodeConfig(
            id: 'v1180-node',
            name: 'V1180 Node',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2027, 1, 2),
          ),
          authService: RelayAuthService(),
        );

  bool manualTaskSubmitted = false;
  bool batchHandoffStarted = false;
  String? fetchedToolDetailId;

  KnowledgeMemoryOverview memoryOverview = KnowledgeMemoryOverview.fromJson(
    <String, dynamic>{
      'memory': <String, dynamic>{
        'version': 3,
        'archived_count': 2,
        'hydrating': false,
        'last_hydrated_at': '2027-01-02 10:00',
        'last_run_summary': '提炼了 2 条新项目进展',
        'config': <String, dynamic>{
          'auto_hydrate': true,
          'hydrate_interval_hours': 12,
        },
        'pages': <Map<String, dynamic>>[
          <String, dynamic>{
            'path': 'people.md',
            'title': '人物与协作关系',
            'summary': '常用协作者与沟通偏好',
            'enabled': true,
            'locked': true,
            'tags': <String>['核心'],
            'size_chars': 420,
          },
          <String, dynamic>{
            'path': 'stories.md',
            'title': '近期故事与里程碑',
            'summary': 'v1.18.0 移动客户端全量对齐',
            'enabled': true,
            'locked': false,
            'size_chars': 310,
          },
          <String, dynamic>{
            'path': 'notes/release.md',
            'title': '发版备忘录',
            'summary': 'Android 签名与 OTA 检查清单',
            'enabled': true,
            'locked': false,
            'size_chars': 180,
          },
        ],
        'snapshots': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'snap_20270102',
            'reason': '自动整理前备份',
            'created_at': '2027-01-02 09:55',
            'page_count': 6,
          },
        ],
      },
    },
  );

  PersonaProfile personaProfile = PersonaProfile.fromJson(<String, dynamic>{
    'persona': <String, dynamic>{
      'enabled': true,
      'address_user': '老板',
      'summary': '干脆利落的移动端研发搭档',
      'tone_rules': <String>['结论先行', '少说废话'],
      'catchphrases': <String>['收到，马上办'],
      'avoid_rules': <String>['禁止空话套话'],
      'version': 2,
    },
  });

  @override
  Future<KnowledgeMemoryOverview> fetchKnowledgeMemory() async => memoryOverview;

  @override
  Future<PersonaProfile> fetchPersona() async => personaProfile;

  @override
  Future<BrandInfo?> fetchBrand() async => const BrandInfo(
        name: 'Swarmunity',
        assistantName: '小蜂助理',
        shortTab: '助理',
      );

  @override
  Future<String> fetchManagedToolDetail(String workId, String toolId) async {
    fetchedToolDetailId = toolId;
    return 'TOOL_DETAIL_BODY for $workId / $toolId\nexit_code=0';
  }

  @override
  Future<List<String>> listRecentDirs({String path = ''}) async =>
      <String>['/tmp/demo'];

  @override
  Future<DashboardSnapshot> fetchSnapshot({bool force = false}) async {
    return DashboardSnapshot.fromJson(<String, dynamic>{
      'items': const <dynamic>[],
    });
  }

  @override
  Future<List<DiscoveredSessionItem>> discoverSessions({
    String engine = '',
    int limit = 60,
  }) async =>
      <DiscoveredSessionItem>[
        DiscoveredSessionItem.fromJson(<String, dynamic>{
          'session_id': 'disc_001',
          'engine': 'codex',
          'title': '重构登录模块与单测修复',
          'project': 'swarmunity-app',
          'preview': '已完成 3 个用例修复，待合并。',
          'already_managed': false,
        }),
      ];

  @override
  Future<SessionPreviewData> previewDiscoveredSession(
    String sessionId, {
    String engine = '',
    int limit = 24,
  }) async {
    return SessionPreviewData(
      sessionId: sessionId,
      engine: engine,
      title: '重构登录模块与单测修复',
      totalMessages: 2,
      messages: <ChatMessage>[
        const ChatMessage(id: 'm1', role: 'user', text: '请帮我排查登录超时问题'),
        const ChatMessage(id: 'm2', role: 'assistant', text: '已定位到重试逻辑并修复。'),
      ],
    );
  }

  @override
  Future<String> createManualTask({
    required String title,
    String project = '个人计划',
    String currentStatusNote = '',
    String firstIdea = '',
    String priority = 'normal',
  }) async {
    manualTaskSubmitted = true;
    return 'manual_work_99';
  }

  @override
  Future<ServerUpdateStatus> fetchServerUpdateStatus() async =>
      ServerUpdateStatus.fromJson(<String, dynamic>{
        'configured': true,
        'current': <String, dynamic>{'version': '2027.01.02'},
        'remote': <String, dynamic>{'version': '2027.01.02'},
        'update_available': false,
      });

  @override
  Future<DaemonDrainState> fetchDaemonDrain() async =>
      const DaemonDrainState(armed: false, phase: 'idle');

  @override
  Future<BloatedScanReport> scanBloatedSessions({
    bool includeHibernated = false,
  }) async =>
      BloatedScanReport.fromJson(<String, dynamic>{
        'scanned': 5,
        'compact_candidates': <Map<String, dynamic>>[
          <String, dynamic>{
            'work_id': 'w_cmp_1',
            'title': '高上下文排查会话',
            'message_count': 42,
            'session_size_mb': 1.8,
            'reason': '上下文偏高，建议压缩',
          },
        ],
        'handoff_candidates': <Map<String, dynamic>>[
          <String, dynamic>{
            'work_id': 'w_ho_1',
            'title': '超长跨周迭代对话需要换新会话接力',
            'message_count': 135,
            'session_size_mb': 6.4,
            'reason': '体积超过 5 MB，建议接力',
          },
        ],
      });

  @override
  Future<BatchCompactJobState> startBatchHandoff({
    List<String>? workIds,
    bool hibernateOld = true,
    bool directFallback = false,
  }) async {
    batchHandoffStarted = true;
    return BatchCompactJobState.fromJson(<String, dynamic>{
      'batch_id': 'hb_1',
      'status': 'done',
      'total': workIds?.length ?? 1,
      'completed': workIds?.length ?? 1,
      'succeeded': workIds?.length ?? 1,
      'failed': 0,
    });
  }
}

void main() {
  group('v1.18.0 Markdown 预处理（CommonMark 尖括号路径 + 轻量 LaTeX）', () {
    test('编码 CommonMark 尖括号路径空格而不破坏代码块', () {
      const input = '''
请查看 [项目交付报告](</Users/demo/My Reports/final v1.pdf>) 与普通链接。
```
[不该转义](</raw/path with space.md>)
```
''';
      final out = ChatMessageBubble.preprocessMarkdown(input);
      expect(
        out,
        contains('[项目交付报告](/Users/demo/My%20Reports/final%20v1.pdf)'),
      );
      expect(out, contains('[不该转义](</raw/path with space.md>)'));
    });

    test('转换块级与行内 LaTeX 公式且保留金额与行内代码', () {
      const input = r'''
成本为 $12.50 或 $99，行内代码 `$x^2$` 保持原样。
行内公式 $x^2 + \alpha_i \leq \pi$ 应当美化。
$$
\frac{a+b}{2} \geq \sqrt{ab}
$$
''';
      final out = ChatMessageBubble.preprocessMarkdown(input);
      expect(out, contains(r'$12.50'));
      expect(out, contains(r'$99'));
      expect(out, contains(r'`$x^2$`'));
      expect(out, contains('x² + αᵢ ≤ π'));
      expect(out, contains('```math\n(a+b)/(2) ≥ √(ab)\n```'));
    });
  });

  group('v1.18.0 模型解析', () {
    test('KnowledgeMemoryPageMeta 正确识别 stories.md 等核心页', () {
      final stories = KnowledgeMemoryPageMeta.fromJson(
        const <String, dynamic>{'path': 'stories.md', 'title': '故事'},
      );
      final custom = KnowledgeMemoryPageMeta.fromJson(
        const <String, dynamic>{'path': 'notes/custom.md', 'title': '自定义'},
      );
      expect(stories.isCorePage, isTrue);
      expect(custom.isCorePage, isFalse);
    });

    test('ToolCallInfo 支持 id / hasDetail / detail 与 canInspect', () {
      final inlineTool = ToolCallInfo.fromJson(const <String, dynamic>{
        'id': 'tc_1',
        'name': 'Bash',
        'summary': 'flutter test',
        'detail': 'All tests passed',
      });
      final lazyTool = ToolCallInfo.fromJson(const <String, dynamic>{
        'id': 'tc_2',
        'name': 'Read',
        'summary': 'main.dart',
        'has_detail': true,
      });
      final plainTool = ToolCallInfo.fromJson(const <String, dynamic>{
        'name': 'Ping',
        'summary': 'ok',
      });
      expect(inlineTool.canInspect, isTrue);
      expect(lazyTool.canInspect, isTrue);
      expect(plainTool.canInspect, isFalse);
    });
  });

  group('v1.18.0 Loopback HTTP 接口契约与智能分片上传', () {
    late HttpServer server;
    late SwarmApiClient api;
    final List<String> seenRequests = <String>[];
    final Map<String, BytesBuilder> chunkBuffers = <String, BytesBuilder>{};
    String? receivedSha256;

    setUp(() async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      seenRequests.clear();
      chunkBuffers.clear();
      receivedSha256 = null;

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      api = SwarmApiClient(
        node: NodeConfig(
          id: 'loopback-v1180',
          name: 'Loopback',
          mode: NodeMode.direct,
          url: 'http://127.0.0.1:${server.port}',
          createdAt: DateTime(2027, 1, 2),
        ),
        authService: RelayAuthService(),
      );

      server.listen((req) async {
        final key = '${req.method} ${req.uri.path}';
        seenRequests.add(key);

        if (key == 'POST /api/uploads/file') {
          await req.drain<void>();
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{
              'ok': true,
              'file': <String, dynamic>{
                'name': 'small.txt',
                'path': '/uploads/small.txt',
                'url': '/api/uploads/small.txt',
                'size': 12,
              },
            }));
          await req.response.close();
          return;
        }

        if (key == 'POST /api/chat/upload/start') {
          await utf8.decoder.bind(req).join();
          chunkBuffers['up_001'] = BytesBuilder(copy: false);
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{
              'upload_id': 'up_001',
              'chunk_size': 1024 * 1024,
            }));
          await req.response.close();
          return;
        }

        if (key == 'POST /api/chat/upload/chunk') {
          final uid = req.uri.queryParameters['upload_id'] ?? '';
          final b = chunkBuffers[uid]!;
          await for (final part in req) {
            b.add(part);
          }
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{'ok': true}));
          await req.response.close();
          return;
        }

        if (key == 'POST /api/chat/upload/finish') {
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          final uid = body['upload_id'] as String;
          receivedSha256 = body['sha256'] as String?;
          final totalBytes = chunkBuffers[uid]?.length ?? 0;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{
              'ok': true,
              'file': <String, dynamic>{
                'name': 'big.bin',
                'path': '/uploads/big.bin',
                'url': '/api/uploads/big.bin',
                'size': totalBytes,
              },
            }));
          await req.response.close();
          return;
        }

        if (key == 'GET /api/managed/w1/tool-detail') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{'text': 'tool output ok'}));
          await req.response.close();
          return;
        }

        if (key == 'POST /api/watchers') {
          final body = jsonDecode(await utf8.decoder.bind(req).join())
              as Map<String, dynamic>;
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{
              'watcher': <String, dynamic>{
                'id': 'wt_1',
                'source_work_id': body['source_work_id'],
                'notify_assistant': body['notify_assistant'],
                'note': body['note'],
                'status': 'watching',
              },
            }));
          await req.response.close();
          return;
        }

        if (key == 'POST /api/manual-tasks') {
          await utf8.decoder.bind(req).join();
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{'work_id': 'man_42'}));
          await req.response.close();
          return;
        }

        if (key == 'GET /api/sessions/s9/preview') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{
              'session_id': 's9',
              'engine': 'agy',
              'title': '未托管预览',
              'total_messages': 1,
              'messages': <Map<String, dynamic>>[
                <String, dynamic>{'id': '1', 'role': 'user', 'text': '你好'},
              ],
            }));
          await req.response.close();
          return;
        }

        if (key == 'DELETE /api/sessions/s9') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{'ok': true}));
          await req.response.close();
          return;
        }

        if (key == 'POST /api/handoff/batch') {
          await utf8.decoder.bind(req).join();
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{
              'batch_id': 'hb_99',
              'status': 'running',
              'total': 2,
              'completed': 0,
            }));
          await req.response.close();
          return;
        }

        if (key == 'GET /api/handoff/batch/hb_99') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(<String, dynamic>{
              'batch_id': 'hb_99',
              'status': 'done',
              'total': 2,
              'completed': 2,
              'succeeded': 2,
              'failed': 0,
            }));
          await req.response.close();
          return;
        }

        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDown(() async {
      api.dispose();
      await server.close(force: true);
    });

    test('小文件直传 + 大文件（> 2 MB）自动分片上传并校验 SHA-256', () async {
      // 1. 小文件直传
      final smallMeta = await api.uploadFileSmart(
        bytes: Uint8List.fromList(utf8.encode('hello world!')),
        fileName: 'small.txt',
        mimeType: 'text/plain',
      );
      expect(smallMeta['name'], 'small.txt');
      expect(seenRequests, contains('POST /api/uploads/file'));

      // 2. 大文件 2.4 MB 自动走 start -> 3x chunk -> finish
      final bigBytes = Uint8List(2400 * 1024);
      for (var i = 0; i < bigBytes.length; i += 4096) {
        bigBytes[i] = (i ~/ 4096) & 0xFF;
      }
      final expectedSha = crypto.sha256.convert(bigBytes).toString();
      final progressSteps = <double>[];

      final bigMeta = await api.uploadFileSmart(
        bytes: bigBytes,
        fileName: 'big.bin',
        mimeType: 'application/octet-stream',
        onProgress: progressSteps.add,
      );

      expect(bigMeta['name'], 'big.bin');
      expect(bigMeta['size'], bigBytes.length);
      expect(receivedSha256, expectedSha);
      expect(progressSteps.isNotEmpty, isTrue);
      expect(progressSteps.last, 1.0);
      expect(
        seenRequests.where((e) => e == 'POST /api/chat/upload/chunk').length,
        3,
      );
    });

    test('工具详情、盯盘、手动任务卡、未托管预览删除与批量接力接口契约', () async {
      final detail = await api.fetchManagedToolDetail('w1', 'tc_9');
      expect(detail, 'tool output ok');

      final watcher = await api.createWatcher(
        sourceWorkId: 'w_build_1',
        notifyAssistant: true,
        note: '编译完成后通知助理',
      );
      expect(watcher.sourceWorkId, 'w_build_1');
      expect(watcher.notifyAssistant, isTrue);

      final manualId = await api.createManualTask(title: '发版核对清单');
      expect(manualId, 'man_42');

      final preview = await api.previewDiscoveredSession('s9', engine: 'agy');
      expect(preview.messages.length, 1);
      await api.deleteDiscoveredSessionPermanently('s9', engine: 'agy');

      final started = await api.startBatchHandoff(workIds: <String>['w1', 'w2']);
      expect(started.batchId, 'hb_99');
      final polled = await api.fetchHandoffBatchJob('hb_99');
      expect(polled.isRunning, isFalse);
      expect(polled.succeeded, 2);
    });
  });

  group('v1.18.0 页面与弹窗 390×844 布局与交互测试', () {
    void configure390(WidgetTester tester) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('KnowledgeMemoryPage 在 390×844 下完整展示核心页与状态卡无溢出',
        (tester) async {
      configure390(tester);
      MobileTheme.setMode(AppThemeMode.appleLight);
      final api = _FakeV1180Api();
      addTearDown(api.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: KnowledgeMemoryPage(api: api),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('长期知识记忆库'), findsOneWidget);
      expect(find.text('人物与协作关系'), findsOneWidget);
      expect(find.text('近期故事与里程碑'), findsOneWidget);
      expect(find.text('发版备忘录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PersonaBrandPage 在 390×844 下完整展示品牌/人设/角色包无溢出',
        (tester) async {
      configure390(tester);
      MobileTheme.setMode(AppThemeMode.appleLight);
      final api = _FakeV1180Api();
      addTearDown(api.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: PersonaBrandPage(
            api: api,
            initialBrand: const BrandInfo(
              name: 'Swarmunity',
              assistantName: '小蜂助理',
              shortTab: '助理',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('助理人设与形象'), findsOneWidget);
      expect(find.text('从相册换头像'), findsOneWidget);
      expect(find.text('启用自定义性格人设'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ChatMessageBubble 点击工具调用行弹出远程详情底栏', (tester) async {
      configure390(tester);
      MobileTheme.setMode(AppThemeMode.appleLight);
      final api = _FakeV1180Api();
      addTearDown(api.dispose);

      final msg = ChatMessage(
        id: 'm_tool',
        role: 'assistant',
        text: '已执行检查，详见工具输出。',
        tools: <ToolCallInfo>[
          const ToolCallInfo(
            id: 'tool_42',
            title: 'Bash · flutter test',
            status: 'completed',
            hasDetail: true,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                ChatMessageBubble(
                  message: msg,
                  api: api,
                  workId: 'work_abc',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 展开工具折叠区并点击该工具
      await tester.tap(find.textContaining('工具调用'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bash · flutter test'));
      await tester.pumpAndSettle();

      expect(api.fetchedToolDetailId, 'tool_42');
      expect(find.textContaining('TOOL_DETAIL_BODY'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('新建/接管/手动任务卡三栏弹窗在 390×844 下无溢出并可预览与创建手动卡',
        (tester) async {
      configure390(tester);
      MobileTheme.setMode(AppThemeMode.appleLight);
      final api = _FakeV1180Api();
      addTearDown(api.dispose);

      String? poppedWorkId;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    poppedWorkId = await showNewOrAdoptSessionSheet(
                      context: ctx,
                      api: api,
                      snapshot: null,
                    );
                  },
                  child: const Text('打开弹窗'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();

      // 切到「接管已有」查看未托管会话及预览按钮
      await tester.tap(find.text('接管已有'));
      await tester.pumpAndSettle();
      expect(find.text('重构登录模块与单测修复'), findsOneWidget);
      expect(find.text('预览'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);

      // 切到「手动任务卡」并创建
      await tester.tap(find.text('手动任务卡'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        '周五发版前核对清单',
      );
      await tester.tap(find.text('创建手动任务卡'));
      await tester.pumpAndSettle();

      expect(api.manualTaskSubmitted, isTrue);
      expect(poppedWorkId, 'manual_work_99');
      expect(tester.takeException(), isNull);
    });

    testWidgets('ServerOpsPage 在 390×844 下扫描膨胀会话并展示一键批量接力',
        (tester) async {
      configure390(tester);
      MobileTheme.setMode(AppThemeMode.appleLight);
      final api = _FakeV1180Api();
      addTearDown(api.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: ServerOpsPage(api: api),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();

      await tester.tap(find.text('立即扫描'));
      await tester.pumpAndSettle();

      expect(find.text('一键全部压缩'), findsOneWidget);
      expect(find.text('一键批量接力'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('v1.18.1 安卓长按选中 AI Markdown 气泡文字正常弹出复制菜单且无全屏报错灰蒙层',
        (tester) async {
      configure390(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      MobileTheme.setMode(AppThemeMode.appleLight);
      final api = _FakeV1180Api();
      addTearDown(api.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: MobileTheme.buildMaterialTheme(),
          home: Scaffold(
            body: ListView(
              children: [
                ChatMessageBubble(
                  message: const ChatMessage(
                    id: 'a_select_1',
                    role: 'assistant',
                    text: 'Selectable markdown reply for Android copy test',
                  ),
                  api: api,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.longPress(
        find.text('Selectable markdown reply for Android copy test'),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
    });
  });
}
