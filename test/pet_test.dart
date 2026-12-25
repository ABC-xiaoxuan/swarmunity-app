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
  Map<String, dynamic>? lastAddedReminder;
  String? lastToggledReminderId;
  bool? lastToggledReminderEnabled;
  String? lastDeletedReminderId;
  List<PetReminder> _reminders = <PetReminder>[
    const PetReminder(
      id: 'rem-init',
      label: '喝水休息',
      kind: 'daily',
      time: '10:30',
      enabled: true,
    ),
  ];

  PetState _buildState({PetConfig? config}) => PetState(
        date: '2026-12-25',
        vitals: const PetVitals(hunger: 98, energy: 70, mood: 99, affection: 145),
        daily: const PetDailyStats(waterToday: 6, feedCountToday: 4),
        config: config ?? const PetConfig(festivalTheme: 'auto', waterGoal: 8),
        reminders: List<PetReminder>.of(_reminders),
      );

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
    return _buildState(
      config: PetConfig(
        festivalTheme: (patch['festival_theme'] as String?) ?? 'auto',
        weatherCity: (patch['weather_city'] as String?) ?? '',
        birthdayMmdd: (patch['birthday_mmdd'] as String?) ?? '',
        waterMinutes: (patch['water_minutes'] as int?) ?? 60,
        waterGoal: (patch['water_goal'] as int?) ?? 8,
        sedentaryMinutes: (patch['sedentary_minutes'] as int?) ?? 45,
        weatherEnabled: (patch['weather_enabled'] as bool?) ?? true,
        bubbleEnabled: (patch['bubble_enabled'] as bool?) ?? true,
        quietWhenSleeping: (patch['quiet_when_sleeping'] as bool?) ?? true,
      ),
    );
  }

  @override
  Future<PetState?> addPetReminder({
    required String label,
    required String kind,
    String time = '',
    int everyMinutes = 0,
  }) async {
    lastAddedReminder = <String, dynamic>{
      'label': label,
      'kind': kind,
      'time': time,
      'every_minutes': everyMinutes,
    };
    _reminders.add(
      PetReminder(
        id: 'rem-new',
        label: label,
        kind: kind,
        time: time,
        everyMinutes: everyMinutes,
        enabled: true,
      ),
    );
    return _buildState();
  }

  @override
  Future<PetState?> patchPetReminder(
    String rid, {
    bool? enabled,
    String? lastFiredKey,
  }) async {
    lastToggledReminderId = rid;
    lastToggledReminderEnabled = enabled;
    _reminders = _reminders
        .map(
          (r) => r.id == rid
              ? PetReminder(
                  id: r.id,
                  label: r.label,
                  kind: r.kind,
                  time: r.time,
                  everyMinutes: r.everyMinutes,
                  enabled: enabled ?? r.enabled,
                )
              : r,
        )
        .toList();
    return _buildState();
  }

  @override
  Future<PetState?> deletePetReminder(String rid) async {
    lastDeletedReminderId = rid;
    _reminders.removeWhere((r) => r.id == rid);
    return _buildState();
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
      reminders: <PetReminder>[
        PetReminder(
          id: 'rem-init',
          label: '喝水休息',
          kind: 'daily',
          time: '10:30',
          enabled: true,
        ),
      ],
    );
    bool? toggledFloat;
    bool? toggledNotify;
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
                    onToggleFloatingVisible: (v) async => toggledFloat = v,
                    onToggleNotificationsEnabled: (v) async =>
                        toggledNotify = v,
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

    // 1. Tap local switch rows directly by row text
    await tester.tap(find.text('显示桌面悬浮大肥鱼'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(toggledFloat, isFalse);
    expect(find.text('已隐藏桌面悬浮大肥鱼'), findsOneWidget);

    await tester.tap(find.text('喝水 / 久坐 / 下雨手机通知'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(toggledNotify, isFalse);
    expect(find.text('已暂停灵宠手机通知'), findsOneWidget);

    // 2. Tap synced preference toggle row
    await tester.tap(find.text('小憩睡眠时保持静默'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.lastPatch?['quiet_when_sleeping'], isFalse);

    // 3. Open Edit Config dialog, save normalized birthday & city
    await tester.ensureVisible(find.text('编辑'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('编辑'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('调整天气与健康提醒'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), '上海');
    await tester.enterText(find.byType(TextField).at(1), '5-20');
    await tester.tap(find.text('保存同步'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(api.lastPatch?['weather_city'], '上海');
    expect(api.lastPatch?['birthday_mmdd'], '05-20');
    expect(find.text('已同步灵宠与天气设置'), findsOneWidget);

    // 4. Open Add Reminder dialog, test validation + 9:30 normalization
    await tester.ensureVisible(find.text('新增'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('新增'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('添加'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('请先输入提醒内容'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), '喝杯热茶');
    await tester.enterText(find.byType(TextField).at(1), '9：30');
    await tester.tap(find.text('添加'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(api.lastAddedReminder?['label'], '喝杯热茶');
    expect(api.lastAddedReminder?['time'], '09:30');

    // 5. Toggle & delete existing reminder
    await tester.ensureVisible(find.text('喝水休息'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('喝水休息'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.lastToggledReminderId, 'rem-init');
    expect(api.lastToggledReminderEnabled, isFalse);

    await tester.tap(find.byTooltip('删除提醒').first);
    await tester.pump(const Duration(milliseconds: 200));
    expect(api.lastDeletedReminderId, 'rem-init');

    expect(tester.takeException(), isNull);
  });
}
