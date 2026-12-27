import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/pet_sprite_cache.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/pet_models.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/pages/file_viewer_page.dart';
import 'package:swarmunity_app/pages/radar_tab.dart';
import 'package:swarmunity_app/widgets/floating_spirit_pet.dart';

class _FakeInteractionApi extends SwarmApiClient {
  _FakeInteractionApi()
      : super(
          node: NodeConfig(
            id: 'n-ux',
            name: 'Local',
            mode: NodeMode.direct,
            url: 'http://127.0.0.1:3721',
            createdAt: DateTime(2026, 12, 27),
          ),
          authService: RelayAuthService(),
        );

  final List<String> deletedRadarIds = <String>[];

  @override
  Future<void> deleteRadarItem(String itemId) async {
    deletedRadarIds.add(itemId);
  }

  @override
  Future<Map<String, dynamic>> inspectMedia(String path) async {
    if (path == '/proj') {
      return <String, dynamic>{
        'path': '/proj',
        'name': 'proj',
        'parent': '/',
        'kind': 'dir',
        'listing': <String, dynamic>{
          'dirs': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'lib', 'path': '/proj/lib'},
          ],
          'files': <Map<String, dynamic>>[],
        },
      };
    }
    return <String, dynamic>{
      'path': '/proj/lib',
      'name': 'lib',
      'parent': '/proj',
      'kind': 'dir',
      'listing': <String, dynamic>{
        'dirs': <Map<String, dynamic>>[],
        'files': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'main.dart',
            'path': '/proj/lib/main.dart',
            'size': 420,
          },
        ],
      },
    };
  }
}

void main() {
  testWidgets('RadarTab asks confirmation before deleting an item', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeInteractionApi();
    const radar = RadarOverview(
      pendingCount: 1,
      items: <RadarItem>[
        RadarItem(
          id: 'r-1',
          source: '微信',
          sender: '测试联系人',
          title: '明天下午三点开评审会',
          status: 'pending',
        ),
      ],
    );

    await MobileTheme.setMode(AppThemeMode.appleLight);
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: RadarTab(
          api: api,
          brand: const BrandInfo(),
          radar: radar,
          onRefresh: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 点击「删除」应先弹出确认框，不直接删除
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除这条提示？'), findsOneWidget);
    expect(api.deletedRadarIds, isEmpty);

    // 点「取消」不删除
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.deletedRadarIds, isEmpty);

    // 再次点「删除」并点「确认删除」才真正删除
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(api.deletedRadarIds, <String>['r-1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FileViewerPage back button steps up directory history before popping route',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeInteractionApi();
    await MobileTheme.setMode(AppThemeMode.appleLight);
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute<void>(
                      builder: (_) => FileViewerPage(
                        api: api,
                        targetPath: '/proj',
                      ),
                    ),
                  );
                },
                child: const Text('OPEN_DIR'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_DIR'));
    await tester.pumpAndSettle();
    expect(find.text('lib'), findsOneWidget);

    // 进入子目录 /proj/lib
    await tester.tap(find.text('lib'));
    await tester.pumpAndSettle();
    expect(find.text('main.dart'), findsOneWidget);

    // 点击返回键应先回到 /proj，而不是直接关掉文件查看器
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('lib'), findsOneWidget);
    expect(find.text('OPEN_DIR'), findsNothing);

    // 在顶层再点返回才关闭文件查看器回到原页面
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('OPEN_DIR'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FloatingSpiritPetOverlay supports tucking and vertical dragging while tucked',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakeInteractionApi();
    final cache = PetSpriteCache(api: api);
    await MobileTheme.setMode(AppThemeMode.appleLight);
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Scaffold(
          body: Stack(
            children: [
              FloatingSpiritPetOverlay(
                spriteCache: cache,
                petState: PetState.fromJson(const <String, dynamic>{}),
                baseAnimState: 'idle',
                onTapOpenSheet: () {},
                onDoubleTapPat: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    // 验证收起按钮完整 34×34 热区严格位于屏幕 [0, 390] 内，无右边缘裁切
    final tuckBtnBox = find.ancestor(
      of: find.byIcon(Icons.chevron_right_rounded),
      matching: find.byWidgetPredicate(
        (w) => w is SizedBox && w.width == 34 && w.height == 34,
      ),
    );
    expect(tuckBtnBox, findsOneWidget);
    final tuckRect = tester.getRect(tuckBtnBox);
    expect(tuckRect.left, greaterThanOrEqualTo(0));
    expect(tuckRect.right, lessThanOrEqualTo(390));

    // 点击扩大热区后的收起按钮
    await tester.tap(find.byIcon(Icons.chevron_right_rounded));
    await tester.pump();
    expect(find.byIcon(Icons.chevron_left_rounded), findsOneWidget);

    // 贴边状态下可直接上下拖动位置
    final beforeTop = tester.getTopLeft(find.byIcon(Icons.chevron_left_rounded)).dy;
    await tester.drag(find.byIcon(Icons.chevron_left_rounded), const Offset(0, -120));
    await tester.pump();
    final afterTop = tester.getTopLeft(find.byIcon(Icons.chevron_left_rounded)).dy;
    expect(afterTop, lessThan(beforeTop - 50));

    // 卸载清理 timer
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
