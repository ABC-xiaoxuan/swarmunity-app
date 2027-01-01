import 'dart:async';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/node_config.dart';

class BackgroundMonitorStatus {
  const BackgroundMonitorStatus({
    required this.running,
    this.nodeName,
    this.baseUrl,
  });

  final bool running;
  final String? nodeName;
  final String? baseUrl;
}

/// 统一桥接 Android 系统通知、点击直达会话路由与原生后台 SSE 监听前台服务。
class NotificationService {
  NotificationService._();

  static const MethodChannel _channel =
      MethodChannel('com.swarmunity.swarmunity_app/notifications');

  static final StreamController<String> _tappedWorkIdCtrl =
      StreamController<String>.broadcast();
  static bool _handlerInstalled = false;

  /// 用户点击系统通知栏后广播对应的 `workId`（用于直达会话详情页）。
  static Stream<String> get tappedWorkIds => _tappedWorkIdCtrl.stream;

  /// 在应用启动时注册原生通知点击回调。
  static void initialize() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNotificationTap') {
        final args = call.arguments;
        if (args is Map) {
          final wid = (args['workId'] as String?)?.trim() ?? '';
          if (wid.isNotEmpty) {
            _tappedWorkIdCtrl.add(wid);
          }
        }
      }
    });
  }

  /// 读取并清空冷启动或点击通知带入的待跳转会话 ID。
  static Future<String?> consumePendingNotificationWorkId() async {
    try {
      final wid =
          await _channel.invokeMethod<String>('consumePendingNotificationWorkId');
      final clean = wid?.trim() ?? '';
      return clean.isEmpty ? null : clean;
    } catch (_) {
      return null;
    }
  }

  /// 确保已获取系统通知权限（Android 13+ 触发运行时弹窗）。
  static Future<bool> ensurePermission() async {
    try {
      final status = await Permission.notification.status;
      if (status.isGranted) return true;
      final requested = await Permission.notification.request();
      return requested.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// 触发一条高优先级安卓系统通知（原生层内置 15 秒去重窗口，支持携带 workId 点击直达与桌面角标计数）。
  static Future<bool> showSystemNotification({
    required String title,
    required String body,
    String? dedupKey,
    String? workId,
    String? tag,
    int? badgeCount,
  }) async {
    try {
      final granted = await ensurePermission();
      if (!granted) return false;
      final res = await _channel.invokeMethod<bool>(
        'showNotification',
        <String, dynamic>{
          'title': title,
          'body': body,
          'dedupKey': dedupKey,
          'workId': workId,
          if (tag != null && tag.isNotEmpty) 'tag': tag,
          if (badgeCount != null && badgeCount > 0) 'badgeCount': badgeCount,
        },
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 按标签清除已读提醒通知（如进入站内信清空未读后同步消掉桌面通知角标）。
  static Future<void> clearNotificationsByTag(String tag) async {
    if (tag.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<bool>(
        'clearNotificationsByTag',
        <String, dynamic>{'tag': tag.trim()},
      );
    } catch (_) {}
  }

  /// 启动或更新原生后台 SSE 监听前台服务（支持锁屏与切后台收通知）。
  static Future<bool> startBackgroundMonitor({
    required NodeConfig node,
    String? cookieHeader,
  }) async {
    try {
      final granted = await ensurePermission();
      if (!granted) return false;
      final res = await _channel.invokeMethod<bool>(
        'startBackgroundMonitor',
        <String, dynamic>{
          'nodeName': node.name,
          'baseUrl': node.normalizedBaseUrl,
          'cookieHeader': cookieHeader ?? '',
          'isRelay': node.isRelay,
          'isPlus': node.isPlus,
          'portalUrl': node.portalBaseUrl,
          'nodeId': node.nodeId,
          'password': node.password,
        },
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 停止原生后台监听服务。
  static Future<void> stopBackgroundMonitor() async {
    try {
      await _channel.invokeMethod<bool>('stopBackgroundMonitor');
    } catch (_) {}
  }

  /// 查询当前原生后台监听服务状态。
  static Future<BackgroundMonitorStatus> getMonitorStatus() async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'isBackgroundMonitorRunning',
      );
      return BackgroundMonitorStatus(
        running: (map?['running'] as bool?) ?? false,
        nodeName: map?['nodeName'] as String?,
        baseUrl: map?['baseUrl'] as String?,
      );
    } catch (_) {
      return const BackgroundMonitorStatus(running: false);
    }
  }

  /// 将 name/value 对拼接为标准 HTTP `Cookie` 请求头。
  static String buildCookieHeader(Map<String, String> cookies) {
    final parts = <String>[];
    cookies.forEach((name, value) {
      final k = name.trim();
      if (k.isNotEmpty) {
        parts.add('$k=$value');
      }
    });
    return parts.join('; ');
  }
}
