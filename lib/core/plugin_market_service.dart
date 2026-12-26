import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/plugin_market_models.dart';

class PluginMarketException implements Exception {
  const PluginMarketException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Swarmunity 官方插件市场服务（只读拉取市场目录 + 下载并强校验 SHA-256）。
class PluginMarketService {
  PluginMarketService({
    String? baseUrl,
    this.timeout = const Duration(seconds: 20),
  }) : baseUrl = _normalizeBase(baseUrl ?? defaultBaseUrl);

  static const String defaultBaseUrl = 'https://www.smucloud.com';

  /// 与服务端 `zhongling/plugins.py` 的 `MAX_PLUGIN_ZIP_BYTES` 保持一致（25 MB）。
  static const int maxPluginZipBytes = 25 * 1024 * 1024;

  final String baseUrl;
  final Duration timeout;

  static String _normalizeBase(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultBaseUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  /// 计算原始字节的 SHA-256 小写十六进制摘要。
  static String computeSha256Hex(List<int> bytes) {
    return sha256.convert(bytes).toString().toLowerCase();
  }

  /// 从官方插件市场拉取已发布的社区插件目录。
  Future<List<MarketPlugin>> fetchCatalog() async {
    final uri = Uri.parse('$baseUrl/api/plugins');
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(timeout);
      final rawText = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw PluginMarketException(
          '拉取插件市场失败（HTTP ${res.statusCode}）',
          statusCode: res.statusCode,
        );
      }
      final dynamic decoded = jsonDecode(rawText);
      if (decoded is! Map) {
        throw const PluginMarketException('插件市场返回数据格式异常');
      }
      final rawList = decoded['plugins'];
      if (rawList is! List) return const <MarketPlugin>[];
      final out = <MarketPlugin>[];
      for (final item in rawList) {
        if (item is Map) {
          final plugin = MarketPlugin.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
            marketBaseUrl: baseUrl,
          );
          if (plugin.pluginId.isNotEmpty) out.add(plugin);
        }
      }
      return out;
    } on PluginMarketException {
      rethrow;
    } on TimeoutException {
      throw const PluginMarketException('连接插件市场超时，请稍后重试');
    } on SocketException catch (e) {
      throw PluginMarketException('无法访问插件市场（${e.message}）');
    } on FormatException {
      throw const PluginMarketException('插件市场响应解析失败');
    } finally {
      client.close(force: true);
    }
  }

  /// 下载 `.swarmplugin.zip` 并严格校验体积、ZIP 文件头与 SHA-256 摘要。
  Future<Uint8List> downloadAndVerifyPackage(MarketPlugin plugin) async {
    final uri = Uri.tryParse(plugin.downloadUrl);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw const PluginMarketException('插件包下载地址无效');
    }

    final client = HttpClient()..connectionTimeout = timeout;
    const downloadTimeout = Duration(seconds: 40);
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/zip, */*');
      final res = await req.close().timeout(downloadTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw PluginMarketException(
          '下载插件包失败（HTTP ${res.statusCode}）',
          statusCode: res.statusCode,
        );
      }
      if (res.contentLength > maxPluginZipBytes) {
        throw const PluginMarketException('插件包超过 25 MB 限制，已拒绝下载');
      }

      final builder = BytesBuilder(copy: false);
      var received = 0;
      await for (final chunk in res.timeout(downloadTimeout)) {
        received += chunk.length;
        if (received > maxPluginZipBytes) {
          throw const PluginMarketException('插件包超过 25 MB 限制，已中止下载');
        }
        builder.add(chunk);
      }

      final bytes = builder.takeBytes();
      if (bytes.length < 22 ||
          bytes[0] != 0x50 ||
          bytes[1] != 0x4B ||
          (bytes[2] != 0x03 && bytes[2] != 0x05)) {
        throw const PluginMarketException('下载的文件不是有效的插件 ZIP 压缩包');
      }

      if (plugin.sha256.isNotEmpty) {
        final actual = computeSha256Hex(bytes);
        if (actual != plugin.sha256.toLowerCase()) {
          throw const PluginMarketException(
            '插件包完整性校验失败（SHA-256 不匹配），已中止安装',
          );
        }
      }
      return bytes;
    } on PluginMarketException {
      rethrow;
    } on TimeoutException {
      throw const PluginMarketException('下载插件包超时，请检查网络后重试');
    } on SocketException catch (e) {
      throw PluginMarketException('下载插件包中断（${e.message}）');
    } finally {
      client.close(force: true);
    }
  }
}
