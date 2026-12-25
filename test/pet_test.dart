import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:swarmunity_app/core/mobile_theme.dart';
import 'package:swarmunity_app/core/pet_sprite_cache.dart';
import 'package:swarmunity_app/core/relay_auth_service.dart';
import 'package:swarmunity_app/core/swarm_api_client.dart';
import 'package:swarmunity_app/models/node_config.dart';
import 'package:swarmunity_app/models/pet_models.dart';
import 'package:swarmunity_app/pages/pet_weather_sheet.dart';

class _FakePetApi extends SwarmApiClient {
  _FakePetApi()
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

  String? lastAction;
  Map<String, dynamic>? lastPatch;

  @override
  Future<PetState?> fetchPetState() async => null;

  @override
  Future<PetWeather?> fetchPetWeather({
    bool force = false,
    String city = '',
  }) async =>
      null;

  @override
  Future<PetDailyRecap?> fetchPetRecap() async => const PetDailyRecap(
        date: '2026-12-25',
        rank: '🌟 元气满格大丰收',
        comment: '今天推进得太稳啦！',
        tasksCompletedToday: 12,
        waterToday: 6,
        waterGoal: 8,
        stretchToday: 2,
        feedCountToday: 3,
        affection: 143,
      );

  @override
  Future<PetState?> performPetAction(
    String action, {
    String text = '',
    String source = 'mobile_app',
  }) async {
    lastAction = action;
    return const PetState(
      date: '2026-12-25',
      vitals: PetVitals(hunger: 98, energy: 70, mood: 99, affection: 145),
      daily: PetDailyStats(waterToday: 6, feedCountToday: 4),
    );
  }

  @override
  Future<PetState?> patchPetConfig(Map<String, dynamic> patch) async {
    lastPatch = patch;
    return PetState(
      date: '2026-12-25',
      config: PetConfig(
        festivalTheme: (patch['festival_theme'] as String?) ?? 'auto',
      ),
    );
  }
}

void main() {
  test('Pet models parse live dafeiyu-pet payloads and resolve all 6 festivals',
      () {
    final st = PetState.fromJson(<String, dynamic>{
      'ok': true,
      'state': <String, dynamic>{
        'date': '2026-12-25',
        'vitals': <String, dynamic>{
          'hunger': 74.8,
          'energy': 26.9,
          'mood': 96.3,
          'affection': 143,
          'sleeping': false,
        },
        'daily': <String, dynamic>{
          'water_today': 13,
          'feed_count_today': 6,
          'tasks_completed_today': 119,
        },
        'config': <String, dynamic>{
          'festival_theme': 'auto',
          'birthday_mmdd': '05-20',
          'water_goal': 8,
          'water_minutes': 60,
          'sedentary_minutes': 45,
        },
        'reminders': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'rem-1',
            'label': '喝杯温水',
            'kind': 'daily',
            'time': '15:30',
            'enabled': true,
          },
        ],
      },
    });

    expect(st.vitals.affection, 143);
    expect(st.daily.waterToday, 13);
    expect(st.reminders.first.scheduleLabel, '每天 15:30');
    expect(
      resolveActivePetFestival(st.config, now: DateTime(2026, 12, 25)),
      'christmas',
    );
    expect(
      resolveActivePetFestival(st.config, now: DateTime(2026, 5, 20)),
      'birthday',
    );
    expect(
      resolveActivePetFestival(st.config, now: DateTime(2026, 4, 2)),
      'sakura',
    );
    expect(
      resolveActivePetFestival(st.config, now: DateTime(2026, 10, 31)),
      'halloween',
    );
    expect(
      resolveActivePetFestival(
        const PetConfig(festivalTheme: 'mid_autumn'),
        now: DateTime(2026, 6, 1),
      ),
      'mid_autumn',
    );
    expect(
      resolveActivePetFestival(
        const PetConfig(festivalTheme: 'none'),
        now: DateTime(2026, 12, 25),
      ),
      'none',
    );

    final wx = PetWeather.fromJson(<String, dynamic>{
      'ok': true,
      'weather': <String, dynamic>{
        'ok': true,
        'city': '深圳',
        'temp': 11.6,
        'feels_like': 7.5,
        'humidity': 64,
        'label': '阴',
        'icon': '☁️',
        'rain_soon': true,
        'rain_soon_prob': 70,
      },
    });
    expect(wx.ok, isTrue);
    expect(wx.city, '深圳');
    expect(wx.tempDisplay, '11.6°C');
    expect(wx.rainSoon, isTrue);
  });

  testWidgets(
      'PetWeatherSheet renders cleanly at 390x844 and syncs feed & festival config',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FakePetApi();
    final cache = PetSpriteCache(api: api);
    addTearDown(cache.dispose);

    const initial = PetState(
      date: '2026-12-25',
      vitals: PetVitals(hunger: 75, energy: 60, mood: 95, affection: 143),
      daily: PetDailyStats(waterToday: 6, feedCountToday: 3),
      config: PetConfig(festivalTheme: 'auto', waterGoal: 8),
    );
    const weather = PetWeather(
      ok: true,
      city: '深圳',
      temp: 11.6,
      feelsLike: 7.5,
      tempMin: 10.7,
      tempMax: 19.4,
      humidity: 64,
      windKmh: 19.8,
      label: '阴',
      icon: '☁️',
      advice: '天气舒爽，记得按时喝水呀',
    );

    await MobileTheme.setMode(AppThemeMode.appleLight);
    await tester.pumpWidget(
      MaterialApp(
        theme: MobileTheme.buildMaterialTheme(),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () {
                  showPetWeatherSheet(
                    context: ctx,
                    api: api,
                    spriteCache: cache,
                    initialState: initial,
                    initialWeather: weather,
                    floatingVisible: true,
                    notificationsEnabled: true,
                    onStateUpdated: (_) {},
                    onWeatherUpdated: (_) {},
                    onToggleFloatingVisible: (_) async {},
                    onToggleNotificationsEnabled: (_) async {},
                    onActionFeedback: (_, _) {},
                  );
                },
                child: const Text('OPEN_PET'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_PET'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('大肥鱼灵宠与天气'), findsOneWidget);
    expect(find.text('深圳'), findsOneWidget);
    expect(find.text('🍚 喂饭'), findsOneWidget);

    await tester.tap(find.text('🍚 喂饭'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.lastAction, 'feed');

    await tester.tap(find.text('🌸 樱花'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.lastPatch?['festival_theme'], 'sakura');

    // Switch to Settings tab
    await tester.tap(find.text('提醒与设置'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('显示桌面悬浮大肥鱼'), findsOneWidget);
    expect(find.text('喝水 / 久坐 / 下雨手机通知'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });
}
