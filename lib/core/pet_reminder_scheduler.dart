import 'dart:async';

import '../models/pet_models.dart';
import 'notification_service.dart';
import 'swarm_api_client.dart';

/// 灵宠喝水 / 久坐 / 下雨预警 / 自定义定时提醒本地调度器（每 60 秒轻检一次，复用到安卓系统通知栏）。
class PetReminderScheduler {
  PetReminderScheduler({
    required this.api,
    required this.onBubble,
  });

  final SwarmApiClient api;
  final void Function(String action, String text) onBubble;

  Timer? _timer;
  PetState? _state;
  PetWeather? _weather;
  bool _notificationsEnabled = true;

  DateTime _lastWaterPromptAt = DateTime.now();
  DateTime _lastSedentaryPromptAt = DateTime.now();
  DateTime? _lastWeatherAlertAt;
  final Set<String> _firedReminderKeys = <String>{};

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _tick());
  }

  void update({
    PetState? state,
    PetWeather? weather,
    bool? notificationsEnabled,
  }) {
    if (state != null) _state = state;
    if (weather != null) {
      final prevRain = _weather?.rainSoon == true;
      final prevSnow = _weather?.snowSoon == true;
      _weather = weather;
      if ((weather.rainSoon && !prevRain) ||
          (weather.snowSoon && !prevSnow) ||
          weather.alerts.isNotEmpty) {
        _maybeFireWeatherAlert(weather);
      }
    }
    if (notificationsEnabled != null) {
      _notificationsEnabled = notificationsEnabled;
    }
  }

  void resetWaterTimer() => _lastWaterPromptAt = DateTime.now();
  void resetSedentaryTimer() => _lastSedentaryPromptAt = DateTime.now();

  void _tick() {
    final st = _state;
    if (st == null) return;
    final cfg = st.config;
    if (st.vitals.sleeping && cfg.quietWhenSleeping) return;

    final now = DateTime.now();

    // 1. 喝水间隔提醒
    if (cfg.waterMinutes > 0) {
      final elapsedMin = now.difference(_lastWaterPromptAt).inMinutes;
      if (elapsedMin >= cfg.waterMinutes) {
        _lastWaterPromptAt = now;
        final msg =
            '喝水时间到！距离上次已经 $elapsedMin 分钟啦，快喝几口温水（今日 ${st.daily.waterToday}/${cfg.waterGoal} 杯）';
        onBubble('play', msg);
        if (_notificationsEnabled && cfg.desktopNotify) {
          NotificationService.showSystemNotification(
            title: '💧 大肥鱼提醒你喝水',
            body: msg,
            dedupKey: 'pet_water_${now.hour}_${now.minute}',
          );
        }
      }
    }

    // 2. 久坐起身提醒
    if (cfg.sedentaryMinutes > 0) {
      final elapsedMin = now.difference(_lastSedentaryPromptAt).inMinutes;
      if (elapsedMin >= cfg.sedentaryMinutes) {
        _lastSedentaryPromptAt = now;
        final msg = '已经专注 $elapsedMin 分钟啦！快站起来伸个大懒腰、活动一下肩颈～';
        onBubble('welcome', msg);
        if (_notificationsEnabled && cfg.desktopNotify) {
          NotificationService.showSystemNotification(
            title: '🧘 大肥鱼久坐提醒',
            body: msg,
            dedupKey: 'pet_sedentary_${now.hour}_${now.minute}',
          );
        }
      }
    }

    // 3. 自定义定时提醒（与电脑端 last_fired_key 同步去重）
    final hhmm =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final ymd =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final ymdHm = '$ymd $hhmm';

    for (final rem in st.reminders) {
      if (!rem.enabled || rem.id.isEmpty) continue;
      String? fireKey;
      if (rem.kind == 'daily' && rem.time == hhmm) {
        fireKey = ymdHm;
      } else if (rem.kind == 'once' && rem.time == ymdHm) {
        fireKey = ymdHm;
      } else if (rem.kind == 'interval' && rem.everyMinutes >= 5) {
        final totalMin = now.hour * 60 + now.minute;
        if (totalMin % rem.everyMinutes == 0) {
          fireKey = ymdHm;
        }
      }
      if (fireKey == null) continue;
      final memKey = '${rem.id}:$fireKey';
      if (rem.lastFiredKey == fireKey || _firedReminderKeys.contains(memKey)) {
        continue;
      }
      _firedReminderKeys.add(memKey);
      if (_firedReminderKeys.length > 100) {
        _firedReminderKeys.remove(_firedReminderKeys.first);
      }

      onBubble('welcome', '⏰ 提醒：${rem.label}');
      if (_notificationsEnabled && cfg.desktopNotify) {
        NotificationService.showSystemNotification(
          title: '⏰ 大肥鱼定时提醒',
          body: rem.label,
          dedupKey: 'pet_rem_$memKey',
        );
      }
      // 同步回后端防止电脑/手机重复弹
      unawaited(
        api
            .patchPetReminder(rem.id, lastFiredKey: fireKey)
            .catchError((_) => null),
      );
    }
  }

  void _maybeFireWeatherAlert(PetWeather wx) {
    if (!wx.ok || !_notificationsEnabled) return;
    final st = _state;
    if (st != null && (!st.config.weatherEnabled || !st.config.desktopNotify)) {
      return;
    }
    final now = DateTime.now();
    if (_lastWeatherAlertAt != null &&
        now.difference(_lastWeatherAlertAt!) < const Duration(hours: 2)) {
      return;
    }
    String? msg;
    if (wx.alerts.isNotEmpty) {
      msg = '${wx.city}天气预警：${wx.alerts.first}';
    } else if (wx.snowSoon) {
      msg = '${wx.city}即将下雪（${wx.tempDisplay}），出门记得保暖防滑 ❄️';
    } else if (wx.rainSoon) {
      msg = '${wx.city}近期有降雨（概率 ${wx.rainSoonProb}%），出门记得带伞 ☔';
    }
    if (msg == null) return;
    _lastWeatherAlertAt = now;
    onBubble('think', msg);
    NotificationService.showSystemNotification(
      title: '☔ 大肥鱼天气提醒',
      body: msg,
      dedupKey: 'pet_weather_${now.year}_${now.month}_${now.day}_${now.hour}',
    );
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    stop();
  }
}
