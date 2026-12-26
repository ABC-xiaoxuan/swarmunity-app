import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/json_decode_helper.dart';
import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/pet_sprite_cache.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/widgets/floating_spirit_pet.dart';
import 'package:swarmunity_app/widgets/markdown_bubble.dart';

void main() {
  test('decodeJsonMapAsync handles small sync and large Isolate payloads',
      () async {
    final small = await decodeJsonMapAsync('{"ok":true,"count":3}');
    expect(small['ok'], isTrue);
    expect(small['count'], 3);

    // > 24 KB payload exercises background Isolate.run path
    final items = List<Map<String, dynamic>>.generate(
      120,
      (i) => <String, dynamic>{
        'work_id': 'w-$i',
        'title': 'Session $i ${'x' * 220}',
      },
    );
    final rawLarge = jsonEncode(<String, dynamic>{'items': items});
    expect(rawLarge.length, greaterThan(kBackgroundJsonDecodeThreshold));

    final decodedLarge = await decodeJsonMapAsync(rawLarge);
    expect((decodedLarge['items'] as List).length, 120);

    final invalid = await decodeJsonMapAsync('not-json');
    expect(invalid, isEmpty);
  });

  test('ChatMessageBubble caches MarkdownStyleSheet per theme key', () {
    final a = ChatMessageBubble.cachedStyleSheet('appleLight_l');
    final b = ChatMessageBubble.cachedStyleSheet('appleLight_l');
    expect(identical(a, b), isTrue);
  });

  testWidgets('WhaleGirlSpriteView pauses cleanly when active becomes false',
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
            active: false,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(WhaleGirlSpriteView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
