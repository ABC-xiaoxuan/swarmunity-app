import 'dart:async';

import 'package:flutter/services.dart';

/// 从其他安卓应用（微信、浏览器、相册等）通过系统「分享」传入的内容载体。
class SharedPayload {
  const SharedPayload({
    this.text = '',
    this.subject = '',
    this.imagePath = '',
    this.imageName = '',
    this.mimeType = '',
  });

  final String text;
  final String subject;
  final String imagePath;
  final String imageName;
  final String mimeType;

  bool get hasText => text.trim().isNotEmpty || subject.trim().isNotEmpty;
  bool get hasImage => imagePath.trim().isNotEmpty;
  bool get hasContent => hasText || hasImage;

  String get combinedText {
    final s = subject.trim();
    final t = text.trim();
    if (s.isNotEmpty && t.isNotEmpty && !t.contains(s)) {
      return '$s\n$t';
    }
    return t.isNotEmpty ? t : s;
  }

  factory SharedPayload.fromMap(Map<dynamic, dynamic> map) {
    return SharedPayload(
      text: (map['text'] as String?)?.trim() ?? '',
      subject: (map['subject'] as String?)?.trim() ?? '',
      imagePath: (map['imagePath'] as String?)?.trim() ?? '',
      imageName: (map['imageName'] as String?)?.trim() ?? '',
      mimeType: (map['mimeType'] as String?)?.trim() ?? '',
    );
  }
}

/// 从 Android 系统文件选择器（`ACTION_OPEN_DOCUMENT`）选中的任意本地文档载体。
class PickedDocumentFile {
  const PickedDocumentFile({
    required this.path,
    required this.name,
    required this.mimeType,
    required this.size,
  });

  final String path;
  final String name;
  final String mimeType;
  final int size;

  bool get isImage => mimeType.toLowerCase().startsWith('image/');

  factory PickedDocumentFile.fromMap(Map<dynamic, dynamic> map) {
    return PickedDocumentFile(
      path: (map['path'] as String?)?.trim() ?? '',
      name: (map['name'] as String?)?.trim() ?? 'file.bin',
      mimeType: (map['mimeType'] as String?)?.trim() ??
          'application/octet-stream',
      size: (map['size'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 统一桥接 Android 系统分享接入、电池优化白名单检测/跳转以及原生缓存读写。
class SystemBridgeService {
  SystemBridgeService._();

  static const MethodChannel _channel =
      MethodChannel('com.swarmunity.swarmunity_app/system');

  static final StreamController<SharedPayload> _shareCtrl =
      StreamController<SharedPayload>.broadcast();
  static bool _initialized = false;

  static Stream<SharedPayload> get sharedPayloads => _shareCtrl.stream;

  static void initialize() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedContent') {
        final args = call.arguments;
        if (args is Map) {
          final payload = SharedPayload.fromMap(args);
          if (payload.hasContent) {
            _shareCtrl.add(payload);
          }
        }
      }
    });
  }

  /// 读取并清空冷启动时由系统「分享到 Swarmunity」带入的内容。
  static Future<SharedPayload?> consumePendingShare() async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'consumePendingShare',
      );
      if (raw == null) return null;
      final payload = SharedPayload.fromMap(raw);
      return payload.hasContent ? payload : null;
    } catch (_) {
      return null;
    }
  }

  /// 检测当前应用是否已被系统加入电池优化白名单（免后台被杀）。
  static Future<bool?> isIgnoringBatteryOptimizations() async {
    try {
      return await _channel.invokeMethod<bool>(
        'isIgnoringBatteryOptimizations',
      );
    } catch (_) {
      return null;
    }
  }

  /// 打开系统电池优化设置页（失败时自动回退到应用详情页）。
  static Future<bool> openBatteryOptimizationSettings() async {
    try {
      return await _channel.invokeMethod<bool>(
            'openBatteryOptimizationSettings',
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 打开系统应用通知设置页。
  static Future<bool> openAppNotificationSettings() async {
    try {
      return await _channel.invokeMethod<bool>(
            'openAppNotificationSettings',
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 获取 Android 原生缓存目录占用字节数（OTA 安装包、分享中转图、WebView 缓存等）。
  static Future<int> getNativeCacheBytes() async {
    try {
      final res = await _channel.invokeMethod<num>('getAppCacheBytes');
      return res?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 清理 Android 原生安全缓存目录（不动节点配置、加密密码与未发送草稿），返回释放字节数。
  static Future<int> clearNativeCache() async {
    try {
      final res = await _channel.invokeMethod<num>('clearAppCache');
      return res?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// 调用 Android 系统文件选择器选取任意文件（流式缓存、50 MB 上限，零额外权限）。
  static Future<PickedDocumentFile?> pickDocumentFile({
    List<String>? mimeTypes,
  }) async {
    final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
      'pickDocumentFile',
      <String, dynamic>{
        'mimeTypes': ?mimeTypes,
      },
    );
    if (raw == null) return null;
    final doc = PickedDocumentFile.fromMap(raw);
    return doc.path.isNotEmpty ? doc : null;
  }

  /// 清理本次文件选择产生的临时缓存文件。
  static Future<void> deleteTempFile(String path) async {
    if (path.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<bool>(
        'deleteTempFile',
        <String, dynamic>{'path': path},
      );
    } catch (_) {}
  }
}
