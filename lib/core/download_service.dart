import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class DownloadResult {
  const DownloadResult({
    required this.success,
    required this.message,
    this.fileName,
  });

  final bool success;
  final String message;
  final String? fileName;
}

/// 统一处理普通 HTTP 下载、`data:` URL 和 `blob:` Base64 导出，
/// 通过原生 MediaStore 写入手机系统 Downloads 目录。
class DownloadService {
  DownloadService._();

  static const MethodChannel _channel =
      MethodChannel('com.swarmunity.swarmunity_app/downloads');

  /// 保存原始字节数组到手机系统 Downloads 目录（如原生 Token 小票 PNG 导出）。
  static Future<DownloadResult> saveBytes({
    required Uint8List bytes,
    required String fileName,
    String mimeType = 'application/octet-stream',
  }) {
    final safeName = _ensureFileName(fileName, mimeType);
    return _saveBytesToDownloads(
      bytes: bytes,
      fileName: safeName,
      mimeType: mimeType,
    );
  }

  /// 保存来自 WebView JS 桥接或 `data:` 解析的 Base64 文件字节。
  static Future<DownloadResult> saveBase64({
    required String base64Payload,
    String? suggestedFileName,
    String? mimeType,
  }) async {
    try {
      var cleanPayload = base64Payload.trim();
      var resolvedMime = (mimeType ?? '').trim();

      if (cleanPayload.startsWith('data:')) {
        return await saveDataUrl(
          cleanPayload,
          suggestedFileName: suggestedFileName,
        );
      }

      cleanPayload = cleanPayload.replaceAll(RegExp(r'\s+'), '');
      final bytes = base64Decode(cleanPayload);
      if (resolvedMime.isEmpty) {
        resolvedMime = _guessMimeFromFileName(suggestedFileName) ??
            'application/octet-stream';
      }
      final fileName = _ensureFileName(suggestedFileName, resolvedMime);
      return await _saveBytesToDownloads(
        bytes: bytes,
        fileName: fileName,
        mimeType: resolvedMime,
      );
    } catch (e) {
      return DownloadResult(success: false, message: '文件解码失败：$e');
    }
  }

  /// 保存 `data:...` URL（如 Token 小票 PNG 导出）。
  static Future<DownloadResult> saveDataUrl(
    String dataUrl, {
    String? suggestedFileName,
  }) async {
    try {
      final commaIdx = dataUrl.indexOf(',');
      if (!dataUrl.startsWith('data:') || commaIdx < 0) {
        return const DownloadResult(success: false, message: '无效的 data 链接');
      }

      final meta = dataUrl.substring(5, commaIdx);
      final payload = dataUrl.substring(commaIdx + 1);
      final isBase64 = meta.toLowerCase().contains(';base64');
      final mime = meta.split(';').first.trim().isNotEmpty
          ? meta.split(';').first.trim()
          : 'application/octet-stream';

      final Uint8List bytes;
      if (isBase64) {
        bytes = base64Decode(payload.replaceAll(RegExp(r'\s+'), ''));
      } else {
        bytes = Uint8List.fromList(utf8.encode(Uri.decodeComponent(payload)));
      }

      final fileName = _ensureFileName(suggestedFileName, mime);
      return await _saveBytesToDownloads(
        bytes: bytes,
        fileName: fileName,
        mimeType: mime,
      );
    } catch (e) {
      return DownloadResult(success: false, message: '保存 data 文件失败：$e');
    }
  }

  /// 下载普通 HTTP/HTTPS 附件（自动携带当前 WebView Cookie）。
  static Future<DownloadResult> downloadHttpUrl({
    required String url,
    String? suggestedFileName,
    String? mimeType,
    String? cookieHeader,
    String? userAgent,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      return const DownloadResult(success: false, message: '下载地址无效');
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(uri).timeout(
            const Duration(seconds: 20),
          );
      if (cookieHeader != null && cookieHeader.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, cookieHeader);
      }
      if (userAgent != null && userAgent.isNotEmpty) {
        request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      }

      final response = await request.close().timeout(
            const Duration(seconds: 60),
          );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return DownloadResult(
          success: false,
          message: '下载失败（HTTP ${response.statusCode}）',
        );
      }

      final chunks = <int>[];
      await for (final chunk in response) {
        chunks.addAll(chunk);
      }

      final responseMime = response.headers.contentType?.mimeType;
      final resolvedMime = (responseMime != null && responseMime.isNotEmpty)
          ? responseMime
          : (mimeType?.isNotEmpty == true
              ? mimeType!
              : (_guessMimeFromFileName(suggestedFileName) ??
                  'application/octet-stream'));

      final disposition = response.headers.value('content-disposition');
      final fromDisposition = _extractFileNameFromDisposition(disposition);
      final fromUrl = uri.pathSegments.isNotEmpty
          ? Uri.decodeComponent(uri.pathSegments.last)
          : null;

      final fileName = _ensureFileName(
        fromDisposition ?? suggestedFileName ?? fromUrl,
        resolvedMime,
      );

      return await _saveBytesToDownloads(
        bytes: Uint8List.fromList(chunks),
        fileName: fileName,
        mimeType: resolvedMime,
      );
    } on TimeoutException {
      return const DownloadResult(success: false, message: '文件下载超时');
    } catch (e) {
      return DownloadResult(success: false, message: '下载失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  static Future<DownloadResult> _saveBytesToDownloads({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'saveToDownloads',
        <String, dynamic>{
          'fileName': fileName,
          'mimeType': mimeType,
          'bytes': bytes,
        },
      );
      final savedName = (result?['fileName'] as String?) ?? fileName;
      return DownloadResult(
        success: true,
        fileName: savedName,
        message: '已保存到下载目录：$savedName',
      );
    } on PlatformException catch (e) {
      return DownloadResult(
        success: false,
        message: '保存到下载目录失败：${e.message ?? e.code}',
      );
    } catch (e) {
      return DownloadResult(success: false, message: '保存文件失败：$e');
    }
  }

  static String? _extractFileNameFromDisposition(String? disposition) {
    if (disposition == null || disposition.isEmpty) return null;
    final utf8Match = RegExp(
      r"filename\*\s*=\s*(?:UTF-8|utf-8)''([^;\s]+)",
    ).firstMatch(disposition);
    if (utf8Match != null) {
      return Uri.decodeComponent(utf8Match.group(1)!);
    }
    final quotedMatch = RegExp(
      r'filename\s*=\s*"([^"]+)"',
      caseSensitive: false,
    ).firstMatch(disposition);
    if (quotedMatch != null) {
      return quotedMatch.group(1);
    }
    final plainMatch = RegExp(
      r'filename\s*=\s*([^;\s]+)',
      caseSensitive: false,
    ).firstMatch(disposition);
    return plainMatch?.group(1);
  }

  static String _ensureFileName(String? rawName, String mimeType) {
    final cleaned = (rawName ?? '')
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ');

    final ext = _extensionFromMime(mimeType);
    if (cleaned.isEmpty || cleaned == '_' || cleaned == '.') {
      final ts = DateTime.now().millisecondsSinceEpoch;
      return 'swarmunity_$ts$ext';
    }
    if (!cleaned.contains('.') && ext.isNotEmpty) {
      return '$cleaned$ext';
    }
    return cleaned;
  }

  static String _extensionFromMime(String mimeType) {
    final lower = mimeType.toLowerCase().split(';').first.trim();
    return switch (lower) {
      'image/png' => '.png',
      'image/jpeg' || 'image/jpg' => '.jpg',
      'image/webp' => '.webp',
      'image/gif' => '.gif',
      'image/svg+xml' => '.svg',
      'audio/mpeg' => '.mp3',
      'audio/wav' || 'audio/x-wav' => '.wav',
      'audio/ogg' => '.ogg',
      'audio/webm' => '.webm',
      'audio/mp4' || 'audio/m4a' => '.m4a',
      'application/pdf' => '.pdf',
      'application/json' => '.json',
      'text/plain' => '.txt',
      'text/markdown' => '.md',
      'text/csv' => '.csv',
      'application/zip' => '.zip',
      _ => '.bin',
    };
  }

  static String? _guessMimeFromFileName(String? name) {
    if (name == null) return null;
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.mp3')) return 'audio/mpeg';
    if (lower.endsWith('.wav')) return 'audio/wav';
    if (lower.endsWith('.ogg')) return 'audio/ogg';
    if (lower.endsWith('.m4a')) return 'audio/mp4';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.json')) return 'application/json';
    if (lower.endsWith('.txt')) return 'text/plain';
    if (lower.endsWith('.md')) return 'text/markdown';
    return null;
  }
}
