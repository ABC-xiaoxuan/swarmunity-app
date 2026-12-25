import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/workbench_tab.dart';

class _FakeNewSessionApi extends SwarmApiClient {
  _FakeNewSessionApi()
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

  String? lastEngine;
  String? lastModel;
  String? lastMode;
  String? lastEffort;

  @override
  Future<List<String>> listRecentDirs({String path = ''}) async =>
      const <String>['/Users/demo/project-a', '/Users/demo/project-b'];

  @override
  Future<String> createManagedSession({
    required String engine,
    required String cwd,
    String title = '',
    String project = '',
    String? model,
    String mode = 'auto',
    String? reasoningEffort,
    String? prompt,
    bool autoApprove = true,
  }) async {
    lastEngine = engine;
    lastModel = model;
    lastMode = mode;
    lastEffort = reasoningEffort;
    return 'w-new-1';
  }
}

void main() {
  testWidgets(
      'showNewOrAdoptSessionSheet allows picking engine, model, mode, and Codex effort at 390x844',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeApi = _FakeNewSessionApi();
    final snap = DashboardSnapshot.fromJson(<String, dynamic>{
      'acp_alive': true,
      'codex_alive': true,
      'opencode_alive': true,
      'kiro_available': true,
      'kiro_alive': false,
      'available_models': <Map<String, dynamic>>[
        {'id': 'gemini-4-neon', 'name': 'Gemini Neon'},
        {'id': 'gemini-4-carbon', 'name': 'Gemini Carbon'},
      ],
      'available_modes': <Map<String, dynamic>>[
        {'id': 'auto', 'name': 'Auto'},
        {'id': 'plan', 'name': 'Plan'},
      ],
      'codex_models': <Map<String, dynamic>>[
        {
          'id': 'gpt-6.3-astra',
          'name': 'GPT-6.3 Astra',
          'efforts': ['low', 'medium', 'high', 'xhigh'],
          'default_effort': 'high',
        },
        {
          'id': 'gpt-5.2',
          'name': 'GPT-5.2',
          'efforts': ['low', 'medium', 'high'],
          'default_effort': 'medium',
        },
      ],
      'codex_modes': <Map<String, dynamic>>[
        {'id': 'auto', 'name': '全自动无沙箱 (Full Auto)'},
        {'id': 'workspace-write', 'name': '工作区写入 (Workspace)'},
      ],
      'opencode_models': List.generate(
        10,
        (i) => {'id': 'provider/model-$i', 'name': 'Provider Model $i'},
      ),
      'opencode_modes': <Map<String, dynamic>>[
        {'id': 'build', 'name': 'Build'},
        {'id': 'plan', 'name': 'Plan'},
      ],
    });

    await MobileTheme.setMode(AppThemeMode.appleLight);
    String? returnedWorkId;
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  returnedWorkId = await showNewOrAdoptSessionSheet(
                    context: ctx,
                    api: fakeApi,
                    snapshot: snap,
                  );
                },
                child: const Text('OPEN'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN'));
    await tester.pumpAndSettle();

    // Switch engine to Codex
    await tester.tap(find.text('Codex'));
    await tester.pumpAndSettle();

    // Open searchable model picker and select GPT-6.3 Astra
    await tester.tap(find.text('模型'));
    await tester.pumpAndSettle();
    expect(find.text('GPT-6.3 Astra'), findsOneWidget);
    await tester.tap(find.text('GPT-6.3 Astra'));
    await tester.pumpAndSettle();

    // Verify model name displayed and Codex effort pills visible
    expect(find.text('GPT-6.3 Astra'), findsOneWidget);
    expect(find.text('极高'), findsOneWidget);
    await tester.tap(find.text('极高'));
    await tester.pumpAndSettle();

    // Pick Workspace mode (concise label visible without scrolling)
    await tester.tap(find.text('工作区写入'));
    await tester.pumpAndSettle();

    // Submit
    await tester.tap(find.text('创建并进入会话'));
    await tester.pumpAndSettle();

    expect(returnedWorkId, 'w-new-1');
    expect(fakeApi.lastEngine, 'codex');
    expect(fakeApi.lastModel, 'gpt-6.3-astra');
    expect(fakeApi.lastMode, 'workspace-write');
    expect(fakeApi.lastEffort, 'xhigh');
    expect(tester.takeException(), isNull);
  });
}
