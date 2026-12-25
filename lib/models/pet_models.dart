/// 大肥鱼动态灵宠（`dafeiyu-pet` 插件）原生数据模型、6 套节日装扮与开源 `whale-girl` 精灵图元数据。
class PetVitals {
  const PetVitals({
    this.hunger = 80.0,
    this.energy = 80.0,
    this.mood = 85.0,
    this.affection = 10,
    this.sleeping = false,
  });

  final double hunger;
  final double energy;
  final double mood;
  final int affection;
  final bool sleeping;

  factory PetVitals.fromJson(Map<String, dynamic> json) {
    return PetVitals(
      hunger: (json['hunger'] as num?)?.toDouble() ?? 80.0,
      energy: (json['energy'] as num?)?.toDouble() ?? 80.0,
      mood: (json['mood'] as num?)?.toDouble() ?? 85.0,
      affection: (json['affection'] as num?)?.toInt() ?? 10,
      sleeping: json['sleeping'] == true,
    );
  }
}

class PetDailyStats {
  const PetDailyStats({
    this.waterToday = 0,
    this.feedCountToday = 0,
    this.patCountToday = 0,
    this.stretchToday = 0,
    this.pomodoroToday = 0,
    this.tasksCompletedToday = 0,
  });

  final int waterToday;
  final int feedCountToday;
  final int patCountToday;
  final int stretchToday;
  final int pomodoroToday;
  final int tasksCompletedToday;

  factory PetDailyStats.fromJson(Map<String, dynamic> json) {
    return PetDailyStats(
      waterToday: (json['water_today'] as num?)?.toInt() ?? 0,
      feedCountToday: (json['feed_count_today'] as num?)?.toInt() ?? 0,
      patCountToday: (json['pat_count_today'] as num?)?.toInt() ?? 0,
      stretchToday: (json['stretch_today'] as num?)?.toInt() ?? 0,
      pomodoroToday: (json['pomodoro_today'] as num?)?.toInt() ?? 0,
      tasksCompletedToday:
          (json['tasks_completed_today'] as num?)?.toInt() ?? 0,
    );
  }
}

class PetConfig {
  const PetConfig({
    this.skin = 'whale-girl',
    this.roamMode = 'roam',
    this.scale = 1.0,
    this.festivalTheme = 'auto',
    this.birthdayMmdd = '',
    this.weatherEnabled = true,
    this.weatherCity = '',
    this.sedentaryMinutes = 45,
    this.waterMinutes = 60,
    this.waterGoal = 8,
    this.pomodoroWorkMin = 25,
    this.pomodoroBreakMin = 5,
    this.desktopNotify = true,
    this.bubbleEnabled = true,
    this.quietWhenSleeping = true,
  });

  final String skin;
  final String roamMode;
  final double scale;
  final String festivalTheme;
  final String birthdayMmdd;
  final bool weatherEnabled;
  final String weatherCity;
  final int sedentaryMinutes;
  final int waterMinutes;
  final int waterGoal;
  final int pomodoroWorkMin;
  final int pomodoroBreakMin;
  final bool desktopNotify;
  final bool bubbleEnabled;
  final bool quietWhenSleeping;

  factory PetConfig.fromJson(Map<String, dynamic> json) {
    return PetConfig(
      skin: (json['skin'] as String?)?.trim() ?? 'whale-girl',
      roamMode: (json['roam_mode'] as String?)?.trim() ?? 'roam',
      scale: (json['scale'] as num?)?.toDouble() ?? 1.0,
      festivalTheme: (json['festival_theme'] as String?)?.trim() ?? 'auto',
      birthdayMmdd: (json['birthday_mmdd'] as String?)?.trim() ?? '',
      weatherEnabled: json['weather_enabled'] != false,
      weatherCity: (json['weather_city'] as String?)?.trim() ?? '',
      sedentaryMinutes: (json['sedentary_minutes'] as num?)?.toInt() ?? 45,
      waterMinutes: (json['water_minutes'] as num?)?.toInt() ?? 60,
      waterGoal: (json['water_goal'] as num?)?.toInt() ?? 8,
      pomodoroWorkMin: (json['pomodoro_work_min'] as num?)?.toInt() ?? 25,
      pomodoroBreakMin: (json['pomodoro_break_min'] as num?)?.toInt() ?? 5,
      desktopNotify: json['desktop_notify'] != false,
      bubbleEnabled: json['bubble_enabled'] != false,
      quietWhenSleeping: json['quiet_when_sleeping'] != false,
    );
  }
}

class PetReminder {
  const PetReminder({
    required this.id,
    required this.label,
    required this.kind,
    this.time = '',
    this.everyMinutes = 0,
    this.enabled = true,
    this.lastFiredKey = '',
  });

  final String id;
  final String label;
  final String kind; // daily | once | interval
  final String time;
  final int everyMinutes;
  final bool enabled;
  final String lastFiredKey;

  String get scheduleLabel => switch (kind) {
        'daily' => '每天 $time',
        'once' => '单次 $time',
        'interval' => '每 $everyMinutes 分钟',
        _ => time,
      };

  factory PetReminder.fromJson(Map<String, dynamic> json) {
    return PetReminder(
      id: (json['id'] as String?) ?? '',
      label: (json['label'] as String?)?.trim() ?? '',
      kind: (json['kind'] as String?)?.trim() ?? 'daily',
      time: (json['time'] as String?)?.trim() ?? '',
      everyMinutes: (json['every_minutes'] as num?)?.toInt() ?? 0,
      enabled: json['enabled'] != false,
      lastFiredKey: (json['last_fired_key'] as String?)?.trim() ?? '',
    );
  }
}

class PetEvent {
  const PetEvent({
    this.ts = 0,
    this.time = '',
    this.kind = '',
    this.detail = '',
  });

  final int ts;
  final String time;
  final String kind;
  final String detail;

  factory PetEvent.fromJson(Map<String, dynamic> json) {
    return PetEvent(
      ts: (json['ts'] as num?)?.toInt() ?? 0,
      time: (json['time'] as String?)?.trim() ?? '',
      kind: (json['kind'] as String?)?.trim() ?? '',
      detail: (json['detail'] as String?)?.trim() ?? '',
    );
  }
}

class PetState {
  const PetState({
    this.date = '',
    this.vitals = const PetVitals(),
    this.daily = const PetDailyStats(),
    this.config = const PetConfig(),
    this.reminders = const <PetReminder>[],
    this.recentEvents = const <PetEvent>[],
    this.cmdSeq = 0,
  });

  final String date;
  final PetVitals vitals;
  final PetDailyStats daily;
  final PetConfig config;
  final List<PetReminder> reminders;
  final List<PetEvent> recentEvents;
  final int cmdSeq;

  factory PetState.fromJson(Map<String, dynamic> raw) {
    final json = (raw['state'] is Map)
        ? (raw['state'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : raw;

    final vitalsMap = (json['vitals'] is Map)
        ? (json['vitals'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : const <String, dynamic>{};
    final dailyMap = (json['daily'] is Map)
        ? (json['daily'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : const <String, dynamic>{};
    final cfgMap = (json['config'] is Map)
        ? (json['config'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : const <String, dynamic>{};

    final rems = <PetReminder>[];
    if (json['reminders'] is List) {
      for (final item in json['reminders'] as List) {
        if (item is Map) {
          rems.add(
            PetReminder.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }

    final events = <PetEvent>[];
    if (json['recent_events'] is List) {
      for (final item in json['recent_events'] as List) {
        if (item is Map) {
          events.add(
            PetEvent.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }

    return PetState(
      date: (json['date'] as String?)?.trim() ?? '',
      vitals: PetVitals.fromJson(vitalsMap),
      daily: PetDailyStats.fromJson(dailyMap),
      config: PetConfig.fromJson(cfgMap),
      reminders: rems,
      recentEvents: events,
      cmdSeq: (json['cmd_seq'] as num?)?.toInt() ?? 0,
    );
  }
}

class PetWeather {
  const PetWeather({
    this.ok = false,
    this.city = '',
    this.temp,
    this.feelsLike,
    this.tempMin,
    this.tempMax,
    this.humidity,
    this.windKmh,
    this.label = '',
    this.icon = '🌤️',
    this.category = 'clear',
    this.rainSoon = false,
    this.snowSoon = false,
    this.rainSoonProb = 0,
    this.advice = '',
    this.alerts = const <String>[],
    this.updatedAt = '',
  });

  final bool ok;
  final String city;
  final double? temp;
  final double? feelsLike;
  final double? tempMin;
  final double? tempMax;
  final int? humidity;
  final double? windKmh;
  final String label;
  final String icon;
  final String category;
  final bool rainSoon;
  final bool snowSoon;
  final int rainSoonProb;
  final String advice;
  final List<String> alerts;
  final String updatedAt;

  String get tempDisplay =>
      temp != null ? '${temp!.toStringAsFixed(1)}°C' : '--°C';

  factory PetWeather.fromJson(Map<String, dynamic> raw) {
    final json = (raw['weather'] is Map)
        ? (raw['weather'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : raw;
    final alertsList = <String>[];
    if (json['alerts'] is List) {
      for (final a in json['alerts'] as List) {
        final s = a?.toString().trim() ?? '';
        if (s.isNotEmpty) alertsList.add(s);
      }
    }
    return PetWeather(
      ok: json['ok'] == true,
      city: (json['city'] as String?)?.trim() ?? '',
      temp: (json['temp'] as num?)?.toDouble(),
      feelsLike: (json['feels_like'] as num?)?.toDouble(),
      tempMin: (json['temp_min'] as num?)?.toDouble(),
      tempMax: (json['temp_max'] as num?)?.toDouble(),
      humidity: (json['humidity'] as num?)?.toInt(),
      windKmh: (json['wind_kmh'] as num?)?.toDouble(),
      label: (json['label'] as String?)?.trim() ?? '',
      icon: (json['icon'] as String?)?.trim().isNotEmpty == true
          ? (json['icon'] as String).trim()
          : '🌤️',
      category: (json['category'] as String?)?.trim() ?? 'clear',
      rainSoon: json['rain_soon'] == true,
      snowSoon: json['snow_soon'] == true,
      rainSoonProb: (json['rain_soon_prob'] as num?)?.toInt() ?? 0,
      advice: (json['advice'] as String?)?.trim() ?? '',
      alerts: alertsList,
      updatedAt: (json['updated_at'] as String?)?.trim() ?? '',
    );
  }
}

class PetDailyRecap {
  const PetDailyRecap({
    this.date = '',
    this.rank = '',
    this.comment = '',
    this.tasksCompletedToday = 0,
    this.pomodoroToday = 0,
    this.waterToday = 0,
    this.waterGoal = 8,
    this.stretchToday = 0,
    this.feedCountToday = 0,
    this.affection = 10,
  });

  final String date;
  final String rank;
  final String comment;
  final int tasksCompletedToday;
  final int pomodoroToday;
  final int waterToday;
  final int waterGoal;
  final int stretchToday;
  final int feedCountToday;
  final int affection;

  factory PetDailyRecap.fromJson(Map<String, dynamic> raw) {
    final json = (raw['recap'] is Map)
        ? (raw['recap'] as Map).map((k, v) => MapEntry(k.toString(), v))
        : raw;
    return PetDailyRecap(
      date: (json['date'] as String?)?.trim() ?? '',
      rank: (json['rank'] as String?)?.trim() ?? '',
      comment: (json['comment'] as String?)?.trim() ?? '',
      tasksCompletedToday:
          (json['tasks_completed_today'] as num?)?.toInt() ?? 0,
      pomodoroToday: (json['pomodoro_today'] as num?)?.toInt() ?? 0,
      waterToday: (json['water_today'] as num?)?.toInt() ?? 0,
      waterGoal: (json['water_goal'] as num?)?.toInt() ?? 8,
      stretchToday: (json['stretch_today'] as num?)?.toInt() ?? 0,
      feedCountToday: (json['feed_count_today'] as num?)?.toInt() ?? 0,
      affection: (json['affection'] as num?)?.toInt() ?? 10,
    );
  }
}

/// 6 套节日装扮 + 自动识别 + 无装扮
class PetFestivalOption {
  const PetFestivalOption({
    required this.id,
    required this.emoji,
    required this.label,
  });

  final String id;
  final String emoji;
  final String label;
}

const List<PetFestivalOption> kPetFestivalOptions = <PetFestivalOption>[
  PetFestivalOption(id: 'auto', emoji: '✨', label: '自动节日'),
  PetFestivalOption(id: 'none', emoji: '🐳', label: '原版无帽'),
  PetFestivalOption(id: 'christmas', emoji: '🎄', label: '圣诞'),
  PetFestivalOption(id: 'spring_festival', emoji: '🧧', label: '春节'),
  PetFestivalOption(id: 'sakura', emoji: '🌸', label: '樱花'),
  PetFestivalOption(id: 'mid_autumn', emoji: '🏮', label: '中秋'),
  PetFestivalOption(id: 'halloween', emoji: '🎃', label: '万圣'),
  PetFestivalOption(id: 'birthday', emoji: '🎂', label: '生日'),
];

/// 按后端 `festival_theme` 配置与当前日期解析生效的节日主题 ID。
String resolveActivePetFestival(PetConfig cfg, {DateTime? now}) {
  final mode = cfg.festivalTheme.trim().toLowerCase();
  if (mode == 'none') return 'none';
  const validExplicit = <String>{
    'christmas',
    'spring_festival',
    'sakura',
    'mid_autumn',
    'halloween',
    'birthday',
  };
  if (validExplicit.contains(mode)) return mode;

  final dt = now ?? DateTime.now();
  final m = dt.month;
  final d = dt.day;
  final mmdd = '${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
  if (cfg.birthdayMmdd.isNotEmpty && cfg.birthdayMmdd == mmdd) {
    return 'birthday';
  }
  if (m == 12 && d >= 18 && d <= 28) return 'christmas';
  if ((m == 3 && d >= 20) || (m == 4 && d <= 18)) return 'sakura';
  if ((m == 10 && d >= 28) || (m == 11 && d == 1)) return 'halloween';
  // 春节与中秋常见公历窗口兜底（与网页端农历窗口对齐）
  if ((m == 1 && d >= 21) || (m == 2 && d <= 20)) return 'spring_festival';
  if (m == 9 && d >= 15 && d <= 28) return 'mid_autumn';
  return 'none';
}

/// 开源 `vlln/whale-girl` (MIT) 15 组 256×256 水平条形精灵图元数据。
class WhaleGirlAnimSpec {
  const WhaleGirlAnimSpec({
    required this.state,
    required this.file,
    required this.frames,
    required this.fps,
    this.playback = 'loop',
    this.motion = 'none',
  });

  final String state;
  final String file;
  final int frames;
  final double fps;
  final String playback; // loop | blink | pingpong | once
  final String motion; // none | float | tilt | shake | wiggle
}

const Map<String, WhaleGirlAnimSpec> kWhaleGirlAnims =
    <String, WhaleGirlAnimSpec>{
  'idle': WhaleGirlAnimSpec(
    state: 'idle',
    file: 'idle.png',
    frames: 3,
    fps: 2,
    playback: 'blink',
  ),
  'working': WhaleGirlAnimSpec(
    state: 'working',
    file: 'working.png',
    frames: 3,
    fps: 3,
  ),
  'celebrate': WhaleGirlAnimSpec(
    state: 'celebrate',
    file: 'celebrate.png',
    frames: 3,
    fps: 4,
  ),
  'error': WhaleGirlAnimSpec(
    state: 'error',
    file: 'error.png',
    frames: 2,
    fps: 6,
    motion: 'shake',
  ),
  'disappointed': WhaleGirlAnimSpec(
    state: 'disappointed',
    file: 'disappointed.png',
    frames: 2,
    fps: 2,
  ),
  'joy': WhaleGirlAnimSpec(
    state: 'joy',
    file: 'joy.png',
    frames: 2,
    fps: 5,
  ),
  'eat': WhaleGirlAnimSpec(
    state: 'eat',
    file: 'eat.png',
    frames: 3,
    fps: 7,
  ),
  'play': WhaleGirlAnimSpec(
    state: 'play',
    file: 'play.png',
    frames: 3,
    fps: 4,
  ),
  'drag': WhaleGirlAnimSpec(
    state: 'drag',
    file: 'drag.png',
    frames: 1,
    fps: 5,
    motion: 'tilt',
  ),
  'walk': WhaleGirlAnimSpec(
    state: 'walk',
    file: 'walk.png',
    frames: 3,
    fps: 6,
    playback: 'pingpong',
  ),
  'sleep': WhaleGirlAnimSpec(
    state: 'sleep',
    file: 'sleep.png',
    frames: 2,
    fps: 1.5,
  ),
  'wake': WhaleGirlAnimSpec(
    state: 'wake',
    file: 'wake.png',
    frames: 2,
    fps: 3,
    playback: 'once',
  ),
  'welcome': WhaleGirlAnimSpec(
    state: 'welcome',
    file: 'welcome.png',
    frames: 2,
    fps: 3,
  ),
  'think': WhaleGirlAnimSpec(
    state: 'think',
    file: 'think.png',
    frames: 1,
    fps: 2,
    motion: 'float',
  ),
  'wait': WhaleGirlAnimSpec(
    state: 'wait',
    file: 'wait.png',
    frames: 1,
    fps: 2,
    motion: 'wiggle',
  ),
};
