import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/sse_client.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/models/v170_models.dart';
import 'package:swarmunity_app/pages/engine_settings_page.dart';
import 'package:swarmunity_app/pages/file_viewer_page.dart';
import 'package:swarmunity_app/pages/routines_page.dart';
import 'package:swarmunity_app/pages/server_ops_page.dart';
import 'package:swarmunity_app/pages/session_detail_page.dart';
import 'package:swarmunity_app/pages/workbench_tab.dart';
import 'package:swarmunity_app/widgets/codex_goal_bar.dart';
import 'package:swarmunity_app/widgets/status_pulse_badge.dart';

class _FakeV170Api extends SwarmApiClient {
  _FakeV170Api()
      : super(
          node: NodeConfig(
            id: 'v170-node',
            name: 'V170 Node',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2027, 1, 2),
          ),
          authService: RelayAuthService(),
        );

  EngineSettingsOverview engineSettings = EngineSettingsOverview.fromJson(
    <String, dynamic>{
      'engines': <String, dynamic>{
        'agy': <String, dynamic>{'enabled': true},
        'codex': <String, dynamic>{'enabled': true},
        'claude': <String, dynamic>{'enabled': true},
        'opencode': <String, dynamic>{'enabled': true},
        'gemini': <String, dynamic>{'enabled': false},
      },
      'diagnostics': <String, dynamic>{
        'agy': <String, dynamic>{
          'protocol': 'acp',
          'enabled': true,
          'installed': true,
          'alive': true,
          'pid': 1001,
          'models_count': 5,
        },
        'claude': <String, dynamic>{
          'protocol': 'claude_code',
          'enabled': true,
          'installed': true,
          'alive': false,
          'models_count': 3,
        },
        'gemini': <String, dynamic>{
          'protocol': 'acp',
          'enabled': false,
          'installed': false,
          'alive': false,
        },
      },
    },
  );

  OpenCodeProvidersOverview providersOverview =
      OpenCodeProvidersOverview.fromJson(<String, dynamic>{
    'presets': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'deepseek',
        'name': 'DeepSeek',
        'base_url': 'https://api.deepseek.com/v1',
        'default_models': <String>['deepseek-chat'],
      },
    ],
    'providers': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'deepseek',
        'name': 'DeepSeek',
        'base_url': 'https://api.deepseek.com/v1',
        'models': <String>['deepseek-chat', 'deepseek-reasoner'],
        'enabled': true,
        'has_key': true,
        'masked_key': 'sk-***88',
      },
    ],
  });

  ServerUpdateStatus serverUpdate = ServerUpdateStatus.fromJson(
    <String, dynamic>{
      'configured': true,
      'current': <String, dynamic>{'version': '2027.01.01'},
      'remote': <String, dynamic>{
        'version': '2027.01.02',
        'notes': '支持 a2a:// 附件预览',
      },
      'update_available': true,
      'daemon_restart_required': true,
    },
  );

  DaemonDrainState drainState = const DaemonDrainState(
    armed: true,
    phase: 'waiting',
    busyCount: 2,
    busyTitles: <String>['构建任务 A'],
    queuedCount: 1,
  );

  RoutinesState routinesState = RoutinesState.fromJson(<String, dynamic>{
    'paused_all': false,
    'active_count': 1,
    'routines': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'r1',
        'kind': 'recurring',
        'title': '晨间巡检',
        'text': '汇总昨日待办与告警',
        'action_mode': 'assistant_prompt',
        'schedule_type': 'weekdays',
        'time_of_day': '09:30',
        'enabled': true,
        'status': 'scheduled',
        'next_run_local': '明天 09:30',
      },
    ],
  });

  bool pauseAllCalled = false;
  bool runNowCalled = false;
  bool drainCancelled = false;

  @override
  Future<EngineSettingsOverview> fetchEngineSettings({bool probe = false}) async =>
      engineSettings;

  @override
  Future<OpenCodeProvidersOverview> fetchOpenCodeProviders() async =>
      providersOverview;

  @override
  Future<ServerUpdateStatus> fetchServerUpdateStatus() async => serverUpdate;

  @override
  Future<DaemonDrainState> fetchDaemonDrain() async => drainState;

  @override
  Future<DaemonDrainState> cancelDaemonDrain() async {
    drainCancelled = true;
    drainState = const DaemonDrainState(armed: false, phase: 'idle');
    return drainState;
  }

  @override
  Future<RoutinesState> fetchRoutines({bool includeDone = true}) async =>
      routinesState;

  @override
  Future<RoutinesState> pauseAllRoutines(bool paused) async {
    pauseAllCalled = true;
    routinesState = RoutinesState(
      pausedAll: paused,
      activeCount: paused ? 0 : 1,
      routines: routinesState.routines,
    );
    return routinesState;
  }

  @override
  Future<Map<String, dynamic>> runRoutineNow(String routineId) async {
    runNowCalled = true;
    return const <String, dynamic>{'ok': true};
  }

  @override
  Future<SessionMessagesPageData> fetchMessages(
    String workId, {
    int limit = 80,
  }) async {
    return const SessionMessagesPageData(
      messages: <ChatMessage>[],
      totalMessages: 0,
      hasMore: false,
    );
  }
}

void main() {
  group('v1.17.0 动态多引擎注册表与旧节点兼容', () {
    test('优先解析 snapshot.engines 并支持 Claude / Gemini / Qwen 动态模型与能力', () {
      final snap = DashboardSnapshot.fromJson(<String, dynamic>{
        'generated_at': '2027-01-02T12:00:00Z',
        'acp_alive': true,
        'engines': <String, dynamic>{
          'agy': <String, dynamic>{
            'id': 'agy',
            'name': 'agy',
            'enabled': true,
            'installed': true,
            'available': true,
            'alive': true,
            'supports_assistant': true,
            'models': <Map<String, dynamic>>[
              <String, dynamic>{'id': 'neon', 'name': 'Neon'},
            ],
            'modes': <Map<String, dynamic>>[
              <String, dynamic>{'id': 'auto', 'name': 'Auto'},
            ],
          },
          'claude': <String, dynamic>{
            'id': 'claude',
            'name': 'Claude Code',
            'protocol': 'claude_code',
            'enabled': true,
            'installed': true,
            'available': true,
            'alive': true,
            'supports_assistant': false,
            'requires_installed_for_picker': true,
            'default_mode': 'auto',
            'models': <Map<String, dynamic>>[
              <String, dynamic>{'id': 'claude-sonnet-4', 'name': 'Claude Sonnet 4'},
            ],
            'efforts': <Map<String, dynamic>>[
              <String, dynamic>{'id': 'medium', 'name': 'medium'},
              <String, dynamic>{'id': 'high', 'name': 'high'},
            ],
          },
          'gemini': <String, dynamic>{
            'id': 'gemini',
            'name': 'Gemini CLI',
            'enabled': true,
            'installed': false,
            'available': false,
            'alive': false,
            'requires_installed_for_picker': true,
          },
          'qwen': <String, dynamic>{
            'id': 'qwen',
            'name': 'Qwen Code',
            'enabled': true,
            'installed': true,
            'available': true,
            'alive': false,
            'requires_installed_for_picker': true,
            'default_mode': 'default',
          },
        },
      });

      final workIds = snap.workSessionEngines().map((e) => e.id).toList();
      expect(workIds, containsAll(<String>['agy', 'claude', 'qwen']));
      expect(workIds, isNot(contains('gemini'))); // 未安装且要求安装才入选择器

      expect(snap.engineDisplayName('claude'), 'Claude Code');
      expect(snap.defaultModeForEngine('qwen'), 'default');
      expect(snap.modelsForEngine('claude').single.id, 'claude-sonnet-4');
      expect(snap.effortsForEngine('claude').map((e) => e.id), <String>['medium', 'high']);
      expect(snap.pickAlternativeEngine('agy'), 'claude');
      expect(snap.assistantEngines().map((e) => e.id), <String>['agy']);
    });

    test('老服务端无 engines 字段时无损回退到 4 引擎平铺字段', () {
      final legacy = DashboardSnapshot.fromJson(<String, dynamic>{
        'generated_at': '2026-12-22T00:00:00Z',
        'acp_alive': true,
        'codex_alive': true,
        'opencode_alive': false,
        'kiro_available': true,
        'available_models': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'agy-m1', 'name': 'AGY M1'},
        ],
        'codex_models': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'gpt-5-codex',
            'name': 'GPT-5 Codex',
            'efforts': <String>['low', 'high'],
          },
        ],
      });

      final ids = legacy.workSessionEngines().map((e) => e.id).toList();
      expect(ids, <String>['agy', 'codex', 'opencode', 'kiro']);
      expect(legacy.modelsForEngine('agy').single.id, 'agy-m1');
      expect(
        legacy.effortsForEngine('codex', modelId: 'gpt-5-codex').map((e) => e.id),
        <String>['low', 'high'],
      );
    });
  });

  group('v1.17.0 站内信全格式预览与 a2a:// 路径识别', () {
    test('A2AAttachmentItem 正确识别可预览文件类型、标签与 a2a:// URI', () {
      final md = A2AAttachmentItem.fromJson(<String, dynamic>{
        'id': 'att_1',
        'name': 'design.md',
        'mime': 'text/markdown',
        'size': 2048,
      });
      final pdf = A2AAttachmentItem.fromJson(<String, dynamic>{
        'id': 'att_2',
        'name': 'report.pdf',
        'mime': 'application/pdf',
        'size': 40960,
      });
      final zip = A2AAttachmentItem.fromJson(<String, dynamic>{
        'id': 'att_3',
        'name': 'archive.zip',
        'mime': 'application/zip',
        'size': 100000,
      });

      expect(md.isPreviewable, isTrue);
      expect(md.badgeTag, 'MD');
      expect(md.mediaUri('msg_99'), 'a2a://msg_99/att_1');

      expect(pdf.isPreviewable, isTrue);
      expect(pdf.badgeTag, 'PDF');

      expect(zip.isPreviewable, isFalse);
      expect(zip.badgeTag, '');
    });

    test('FileViewerPage 接管 a2a:// 与 /api/a2a/attachments/ 直链', () {
      final api = _FakeV170Api();
      expect(FileViewerPage.shouldOpenInApp('a2a://m1/a1', api), isTrue);
      expect(
        FileViewerPage.resolveTargetWithBaseDir('a2a://m1/a1', '/tmp'),
        'a2a://m1/a1',
      );
      expect(
        FileViewerPage.isDirectNodeAssetUrl('/api/a2a/attachments/m1/a1', api),
        isTrue,
      );
    });
  });

  group('v1.17.0 原生页面与组件渲染回归', () {
    testWidgets('CodexGoalBar 展示目标进度与 Token 预算', (tester) async {
      final api = _FakeV170Api();
      const goal = CodexGoalState(
        objective: '完成 v1.17.0 全量回归',
        status: 'active',
        tokenBudget: 500000,
        tokensUsed: 125000,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CodexGoalBar(workId: 'w1', api: api, goal: goal),
          ),
        ),
      );
      expect(find.textContaining('完成 v1.17.0 全量回归'), findsOneWidget);
      expect(find.text('125k/500k'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });

    testWidgets('EngineSettingsPage 渲染多引擎卡片与 OpenCode 接口商', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = _FakeV170Api();
      await tester.pumpWidget(
        MaterialApp(home: EngineSettingsPage(api: api)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Claude Code'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('让助理协助安装'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('让助理协助安装'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('DeepSeek'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('DeepSeek'), findsOneWidget);
    });

    testWidgets('ServerOpsPage 展示更新提醒与预约重启状态并可取消预约', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = _FakeV170Api();
      await tester.pumpWidget(
        MaterialApp(home: ServerOpsPage(api: api, initialDrain: api.drainState)),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('2027.01.02'), findsOneWidget);
      expect(find.text('取消预约重启'), findsOneWidget);

      await tester.tap(find.text('取消预约重启'));
      await tester.pumpAndSettle();
      expect(api.drainCancelled, isTrue);
    });

    testWidgets('RoutinesPage 渲染定时任务并支持暂停全部与立即执行', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = _FakeV170Api();
      await tester.pumpWidget(
        MaterialApp(home: RoutinesPage(api: api)),
      );
      await tester.pumpAndSettle();

      expect(find.text('晨间巡检'), findsOneWidget);
      expect(find.text('工作日 09:30'), findsOneWidget);

      await tester.tap(find.text('暂停全部'));
      await tester.pumpAndSettle();
      expect(api.pauseAllCalled, isTrue);

      await tester.tap(find.text('立即执行'));
      await tester.pumpAndSettle();
      expect(api.runNowCalled, isTrue);
    });
  });

  group('v1.17.0 SwarmApiClient 本地回环接口联调', () {
    test('验证多引擎、会话操作、预约重启、定时任务、监听与站内信清理接口契约', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevOverrides);

      final seenPaths = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        seenPaths.add('${req.method} ${req.uri.path}');
        final res = req.response;
        if (req.uri.path == '/api/a2a/attachments/m1/a1') {
          res.headers.contentType = ContentType.text;
          res.write('# Hello A2A Markdown');
          await res.close();
          return;
        }
        res.headers.contentType = ContentType.json;
        switch ('${req.method} ${req.uri.path}') {
          case 'POST /api/managed/fork':
            res.write(jsonEncode({'work_id': 'w_fork_2'}));
            break;
          case 'POST /api/managed/w1/steer':
            res.write(jsonEncode({'ok': true}));
            break;
          case 'POST /api/managed/w1/rollback':
            res.write(jsonEncode({'ok': true, 'in_place': true}));
            break;
          case 'POST /api/daemon/drain/arm':
            res.write(jsonEncode({
              'armed': true,
              'phase': 'countdown',
              'quiet_window_sec': 12,
              'idle_elapsed_sec': 5,
            }));
            break;
          case 'GET /api/watchers':
            res.write(jsonEncode({
              'watchers': [
                {
                  'id': 'wt_1',
                  'source_work_id': 'w1',
                  'source_title': '打包任务',
                  'notify_assistant': true,
                  'status': 'watching',
                },
              ],
            }));
            break;
          case 'POST /api/a2a/cleanup':
            res.write(jsonEncode({
              'ok': true,
              'mode': 'old_read',
              'dry_run': true,
              'deleted_messages': 12,
              'freed_bytes': 4096,
            }));
            break;
          default:
            res.write(jsonEncode({'ok': true}));
        }
        await res.close();
      });

      final api = SwarmApiClient(
        node: NodeConfig(
          id: 'loop-170',
          name: 'Loopback',
          mode: NodeMode.direct,
          url: 'http://127.0.0.1:${server.port}',
          createdAt: DateTime(2027, 1, 2),
        ),
        authService: RelayAuthService(),
      );
      addTearDown(api.dispose);

      final forkedId = await api.forkManagedSession(
        sessionId: 's1',
        engine: 'claude',
      );
      expect(forkedId, 'w_fork_2');

      await api.steerManagedSession(workId: 'w1', ideaId: 'i1', prompt: '优先修测试');
      final rb = await api.rollbackManagedSession(
        workId: 'w1',
        messageId: 'm5',
        mode: 'before',
      );
      expect(rb['ok'], isTrue);

      final dr = await api.armDaemonDrain();
      expect(dr.isCountdown, isTrue);
      expect(dr.remainingCountdownSec, 7);

      final watchers = await api.fetchWatchers();
      expect(watchers.single.actionSummary, '完成后唤醒助理');

      final cleanup = await api.cleanupA2AMail(mode: 'old_read', dryRun: true);
      expect(cleanup.deletedMessages, 12);
      expect(cleanup.dryRun, isTrue);

      final text = await api.fetchDirectText('/api/a2a/attachments/m1/a1');
      expect(text, '# Hello A2A Markdown');

      expect(
        seenPaths,
        containsAll(<String>[
          'POST /api/managed/fork',
          'POST /api/managed/w1/steer',
          'POST /api/managed/w1/rollback',
          'POST /api/daemon/drain/arm',
          'GET /api/watchers',
          'POST /api/a2a/cleanup',
          'GET /api/a2a/attachments/m1/a1',
        ]),
      );
    });
  });

  group('v1.17.1 会话运行中与等你输入状态高亮区分', () {
    test('MobileTheme 语义色为活跃态生成不透明淡色底与区分胶囊色', () {
      for (final mode in <AppThemeMode>[
        AppThemeMode.appleLight,
        AppThemeMode.paperLight,
        AppThemeMode.obsidianDark,
      ]) {
        MobileTheme.setMode(mode);
        expect(MobileTheme.isHighlightedState('running'), isTrue);
        expect(MobileTheme.isHighlightedState('waiting_input'), isTrue);
        expect(MobileTheme.isHighlightedState('waiting_approval'), isTrue);
        expect(MobileTheme.isHighlightedState('error'), isTrue);
        expect(MobileTheme.isHighlightedState('hibernated'), isFalse);

        // 混合底色必须完全不透明（防止左滑操作条透底），且与默认卡片底区分
        final runBg = MobileTheme.stateTintCardBg('running');
        final waitBg = MobileTheme.stateTintCardBg('waiting_input');
        expect(runBg.a, 1.0);
        expect(waitBg.a, 1.0);
        expect(runBg, isNot(equals(MobileTheme.bgCard)));
        expect(waitBg, isNot(equals(MobileTheme.bgCard)));
        expect(runBg, isNot(equals(waitBg)));
        expect(MobileTheme.stateTintCardBg('hibernated'), MobileTheme.bgCard);
      }
      MobileTheme.setMode(AppThemeMode.appleLight);
    });

    testWidgets('WorkbenchTab 在 390x844 下高亮区分运行中与等你输入卡片且无溢出',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = _FakeV170Api();
      final snap = DashboardSnapshot(
        generatedAt: '2027-01-02T13:30:00Z',
        acpAlive: true,
        items: <ManagedWorkItem>[
          const ManagedWorkItem(
            workId: 'w_run',
            sourceType: 'codex',
            title: '正在构建发版任务',
            project: 'swarmunity-app',
            state: 'running',
            recapOneLine: '正在编译正式签名包',
          ),
          const ManagedWorkItem(
            workId: 'w_wait',
            sourceType: 'agy',
            title: '等你回复的方案讨论',
            project: 'swarmunity-app',
            state: 'waiting_input',
            recapOneLine: '已完成方案草稿，请确认下一步',
          ),
          const ManagedWorkItem(
            workId: 'w_perm',
            sourceType: 'claude',
            title: '待审批脚本执行',
            project: 'tools',
            state: 'waiting_approval',
            needsAttention: true,
          ),
          const ManagedWorkItem(
            workId: 'w_err',
            sourceType: 'opencode',
            title: '额度受限异常会话',
            project: 'api',
            state: 'error',
            needsAttention: true,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WorkbenchTab(
            nodeName: '办公机',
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
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(SessionStatusPill), findsNWidgets(4));
      expect(find.byType(StatusPulseDot), findsNWidgets(4));
      expect(find.text('运行中'), findsOneWidget);
      expect(find.text('等你输入'), findsOneWidget);
      expect(find.text('等你批准'), findsOneWidget);
      expect(find.text('执行报错'), findsOneWidget);
    });

    testWidgets('SessionDetailPage 运行中顶栏展示蓝色状态胶囊与顶部进度条且无溢出',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final api = _FakeV170Api();
      const runItem = ManagedWorkItem(
        workId: 'w_run_detail',
        sourceType: 'codex',
        title: '高优先级运行中会话标题测试',
        project: 'swarmunity-app',
        state: 'running',
        worker: SwarmWorkerState(
          sessionId: 'w_run_detail',
          engine: 'codex',
          status: 'running',
          statusDetail: '正在执行单元测试…',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: SessionDetailPage(
            workId: runItem.workId,
            initialItem: runItem,
            api: api,
            snapshotStream: const Stream<DashboardSnapshot>.empty(),
            getLatestSnapshot: () => null,
            enablePredictions: false,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(SessionStatusPill), findsOneWidget);
      expect(find.text('运行中'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });
  });
}
