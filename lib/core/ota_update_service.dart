import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class AppVersionInfo {
  const AppVersionInfo({
    required this.versionName,
    required this.versionCode,
  });

  final String versionName;
  final int versionCode;

  String get displayLabel => 'v$versionName (build $versionCode)';
}

class OtaReleaseInfo {
  const OtaReleaseInfo({
    required this.version,
    required this.build,
    required this.apkUrl,
    required this.sha256,
    required this.releaseNotes,
    required this.force,
    required this.publishedAt,
  });

  final String version;
  final int build;
  final String apkUrl;
  final String sha256;
  final String releaseNotes;
  final bool force;
  final String publishedAt;

  /// 将相对 `apk_url` 基于清单地址解析为完整 URL。
  static String resolveApkUrl(String manifestUrl, String rawApkUrl) {
    final trimmed = rawApkUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final base = Uri.tryParse(manifestUrl.trim());
    if (base == null) return trimmed;
    return base.resolve(trimmed).toString();
  }

  factory OtaReleaseInfo.fromJson(
    Map<String, dynamic> json, {
    required String manifestUrl,
  }) {
    final rawBuild = json['build'] ?? json['version_code'] ?? json['versionCode'];
    final parsedBuild = rawBuild is int
        ? rawBuild
        : int.tryParse(rawBuild?.toString() ?? '') ?? 0;
    final rawApk = (json['apk_url'] ?? json['apkUrl'] ?? json['url'] ?? '')
        .toString();
    return OtaReleaseInfo(
      version: (json['version'] ?? json['version_name'] ?? '').toString().trim(),
      build: parsedBuild,
      apkUrl: resolveApkUrl(manifestUrl, rawApk),
      sha256: (json['sha256'] ?? '').toString().trim().toLowerCase(),
      releaseNotes:
          (json['release_notes'] ?? json['notes'] ?? '').toString().trim(),
      force: json['force'] == true,
      publishedAt: (json['published_at'] ?? '').toString().trim(),
    );
  }
}

class OtaCheckResult {
  const OtaCheckResult({
    required this.current,
    required this.latest,
    required this.hasUpdate,
  });

  final AppVersionInfo current;
  final OtaReleaseInfo latest;
  final bool hasUpdate;
}

class OtaDownloadProgress {
  const OtaDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
    required this.bytesPerSecond,
  });

  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

/// 自有服务器 Android OTA 更新服务（支持任意静态 HTTP/HTTPS 服务器或 OSS）。
class OtaUpdateService {
  OtaUpdateService._();

  static const MethodChannel _channel =
      MethodChannel('com.swarmunity.swarmunity_app/ota');

  static const AppVersionInfo fallbackVersion = AppVersionInfo(
    versionName: '1.17.0',
    versionCode: 42,
  );

  static const String sampleManifestJson = '''{
  "version": "1.2.1",
  "build": 8,
  "apk_url": "swarmunity-v1.2.1.apk",
  "sha256": "可选：shasum -a 256 生成的校验值",
  "release_notes": "1. 优化界面细节\\n2. 修复已知问题",
  "force": false
}''';

  static Future<AppVersionInfo> getAppVersion() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      if (raw != null) {
        final name = (raw['versionName'] as String?)?.trim() ?? '';
        final code = (raw['versionCode'] as num?)?.toInt() ?? 0;
        if (name.isNotEmpty && code > 0) {
          return AppVersionInfo(versionName: name, versionCode: code);
        }
      }
    } catch (_) {}
    return fallbackVersion;
  }

  /// 判断远端版本是否比当前安装版本更新。
  static bool isNewerVersion(AppVersionInfo current, OtaReleaseInfo remote) {
    if (remote.build > 0 && current.versionCode > 0) {
      if (remote.build != current.versionCode) {
        return remote.build > current.versionCode;
      }
    }
    return compareSemver(remote.version, current.versionName) > 0;
  }

  static int compareSemver(String a, String b) {
    final pa = a
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('.')
        .map((e) => int.tryParse(e.split('+').first.split('-').first) ?? 0)
        .toList();
    final pb = b
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('.')
        .map((e) => int.tryParse(e.split('+').first.split('-').first) ?? 0)
        .toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// 检查自有服务器 `latest.json` 是否有新版本。
  static Future<OtaCheckResult> checkForUpdate(String manifestUrl) async {
    final cleaned = manifestUrl.trim();
    if (cleaned.isEmpty) {
      throw const FormatException('请先填写自有服务器的 OTA 更新清单地址（latest.json）');
    }
    final uri = Uri.tryParse(cleaned);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('更新清单地址格式不正确，请输入 http:// 或 https:// 开头的网址');
    }

    final current = await getAppVersion();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 12));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('获取更新清单失败（HTTP ${res.statusCode}）');
      }
      final dynamic decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw const FormatException('更新清单不是有效的 JSON 对象');
      }
      final map = decoded.map((k, v) => MapEntry(k.toString(), v));
      final latest = OtaReleaseInfo.fromJson(map, manifestUrl: cleaned);
      if (latest.version.isEmpty || latest.apkUrl.isEmpty) {
        throw const FormatException('更新清单缺少 version 或 apk_url 字段');
      }
      final hasUpdate = isNewerVersion(current, latest);
      return OtaCheckResult(
        current: current,
        latest: latest,
        hasUpdate: hasUpdate,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 清理缓存目录中残留的旧版本 APK 与未完成分片，防止多次 OTA 占用手机存储。
  static Future<void> cleanupCachedApks({String? keepFileName}) async {
    try {
      final cacheDirPath =
          await _channel.invokeMethod<String>('getOtaCacheDir') ?? '';
      if (cacheDirPath.isEmpty) return;
      final dir = Directory(cacheDirPath);
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.lastOrNull ?? '';
          if (keepFileName != null && name == keepFileName) continue;
          if (name.endsWith('.apk') || name.endsWith('.part')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  /// 流式下载安装包到应用缓存目录，并可选校验 SHA-256。
  static Future<String> downloadAndVerifyApk(
    OtaReleaseInfo release, {
    void Function(OtaDownloadProgress progress)? onProgress,
  }) async {
    final uri = Uri.tryParse(release.apkUrl);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw const FormatException('安装包下载地址无效');
    }

    final cacheDirPath =
        await _channel.invokeMethod<String>('getOtaCacheDir') ?? '';
    if (cacheDirPath.isEmpty) {
      throw StateError('无法获取本地更新缓存目录');
    }
    final safeVer = release.version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    final targetFileName = 'swarmunity-$safeVer-b${release.build}.apk';
    final targetPath = '$cacheDirPath/$targetFileName';

    // 先清理旧版本残留安装包释放存储空间
    await cleanupCachedApks(keepFileName: targetFileName);
    final tmpFile = File('$targetPath.part');
    if (await tmpFile.exists()) {
      await tmpFile.delete();
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    IOSink? sink;
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      final res = await req.close().timeout(const Duration(seconds: 25));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('下载安装包失败（HTTP ${res.statusCode}）');
      }

      final total = res.contentLength;
      sink = tmpFile.openWrite();
      var received = 0;
      final sw = Stopwatch()..start();
      var lastEmitMs = 0;

      await for (final chunk in res.timeout(
        const Duration(seconds: 30),
        onTimeout: (eventSink) {
          eventSink.addError(
            TimeoutException('下载安装包超时（30 秒无响应），请检查网络后重试'),
          );
          eventSink.close();
        },
      )) {
        sink.add(chunk);
        received += chunk.length;
        final nowMs = sw.elapsedMilliseconds;
        if (onProgress != null && (nowMs - lastEmitMs >= 150 || received == total)) {
          lastEmitMs = nowMs;
          final secs = nowMs > 0 ? nowMs / 1000.0 : 0.001;
          onProgress(
            OtaDownloadProgress(
              receivedBytes: received,
              totalBytes: total,
              bytesPerSecond: received / secs,
            ),
          );
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (received < 1024 * 1024) {
        throw const FormatException('下载文件体积异常偏小，请检查服务器上的安装包是否完整');
      }

      final finalFile = File(targetPath);
      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await tmpFile.rename(targetPath);

      if (release.sha256.isNotEmpty) {
        final actualHash =
            (await _channel.invokeMethod<String>('computeSha256', <String, dynamic>{
                      'filePath': targetPath,
                    }) ??
                    '')
                .trim()
                .toLowerCase();
        if (actualHash.isEmpty || actualHash != release.sha256) {
          await finalFile.delete();
          throw StateError(
            '安装包完整性校验失败（SHA-256 不匹配），已取消安装',
          );
        }
      }
      return targetPath;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// 调用安卓系统安装器安装已下载的 APK。
  /// 返回 `"launched"` 或 `"need_permission"`。
  static Future<String> triggerInstall(String apkPath) async {
    final res = await _channel.invokeMethod<String>(
      'installApk',
      <String, dynamic>{'filePath': apkPath},
    );
    return res ?? 'launched';
  }
}
