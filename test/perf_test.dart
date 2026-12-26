import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/json_decode_helper.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/pet_sprite_cache.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/swarm_models.dart';
import 'package:swarmunity_app/widgets/floating_spirit_pet.dart';
import 'package:swarmunity_app/widgets/markdown_bubble.dart';

void main() {
  tearDownAll(() {
    disposeJsonDecodeWorker();
  });

  test('persistent worker decodes small sync and repeated large snapshots off UI thread',
      () async {
    final small = await decodeJsonMapAsync('{"ok":true,"count":3}');
    expect(small['ok'], isTrue);
    expect(small['count'], 3);

    // > 24 KB snapshot payload exercises persistent background worker Isolate
    final items = List<Map<String, dynamic>>.generate(
      140,
      (i) => <String, dynamic>{
        'work_id': 'w-$i',
        'title': 'Session $i ${'x' * 220}',
        'state': i % 3 == 0 ? 'running' : 'waiting_input',
        'updated_at': '2026-12-26T11:45:00Z',
      },
    );
    final rawLarge = jsonEncode(<String, dynamic>{
      'generated_at': '2026-12-26T11:45:00Z',
      'acp_alive': true,
      'items': items,
    });
    expect(rawLarge.length, greaterThan(kBackgroundJsonDecodeThreshold));

    final decodedLarge = await decodeJsonMapAsync(rawLarge);
    expect((decodedLarge['items'] as List).length, 140);

    // Full DashboardSnapshot decoded & constructed inside persistent worker
    final snap1 = await decodeDashboardSnapshotAsync(rawLarge);
    final snap2 = await decodeDashboardSnapshotAsync(rawLarge);
    expect(snap1, isNotNull);
    expect(snap1!.items.length, 140);
    expect(snap2?.items.length, 140);

    final invalid = await decodeJsonMapAsync('not-json');
    expect(invalid, isEmpty);
  });

  test('ChatMessageBubble splits streaming Markdown blocks without breaking code fences',
      () {
    const md = '''
第一段普通文字说明。

```dart
void hello() {

  print("blank line inside fence stays intact");
}
```

第三段正在流式吐字中…''';

    final blocks = ChatMessageBubble.splitMarkdownBlocks(md);
    expect(blocks.length, 3);
    expect(blocks[0], '第一段普通文字说明。');
    expect(blocks[1], startsWith('```dart'));
    expect(blocks[1], endsWith('```'));
    expect(blocks[1], contains('blank line inside fence stays intact'));
    expect(blocks[2], '第三段正在流式吐字中…');
  });

  test('ChatMessageBubble caches MarkdownStyleSheet per theme key', () {
    final a = ChatMessageBubble.cachedStyleSheet('appleLight_l');
    final b = ChatMessageBubble.cachedStyleSheet('appleLight_l');
    expect(identical(a, b), isTrue);
  });

  testWidgets('Streaming ChatMessageBubble renders chunked blocks cleanly at 390x844',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = SwarmApiClient(
      node: NodeConfig(
        id: 'perf-stream',
        name: 'Local',
        mode: NodeMode.direct,
        url: 'http://127.0.0.1:3721',
        createdAt: DateTime(2026, 12, 26),
      ),
      authService: RelayAuthService(),
    );
    addTearDown(api.dispose);

    const streamingMsg = ChatMessage(
      id: 'stream-1',
      role: 'assistant',
      streaming: true,
      text: '已完成段落一。\n\n```python\ndef fast():\n    return 120\n```\n\n正在流式输出的末尾段落',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChatMessageBubble(message: streamingMsg, api: api),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('输出中…'), findsOneWidget);
    expect(find.text('python'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('WhaleGirlSpriteView stepped low-power motion pauses & disposes cleanly',
      (tester) async {
    final api = SwarmApiClient(
      node: NodeConfig(
        id: 'perf-node',
        name: 'Local',
        mode: NodeMode.direct,
        url: 'http://127.0.0.1:3721',
        createdAt: DateTime(2026, 12, 26),
      ),
      authService: RelayAuthService(),
    );
    final cache = PetSpriteCache(api: api);
    addTearDown(() {
      cache.dispose();
      api.dispose();
    });

    await MobileTheme.setMode(AppThemeMode.appleLight);
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Scaffold(
          body: WhaleGirlSpriteView(
            spriteCache: cache,
            animState: 'idle',
            festivalId: 'none',
            active: true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 220));

    // Switch to inactive and unmount cleanly with zero pending timers
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Scaffold(
          body: WhaleGirlSpriteView(
            spriteCache: cache,
            animState: 'idle',
            festivalId: 'none',
            active: false,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.byType(WhaleGirlSpriteView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
