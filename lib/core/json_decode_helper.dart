import 'dart:convert';
import 'dart:isolate';

/// 超过该字符长度（约 24 KB）的 JSON 载荷交给后台 Isolate 解析，避免阻塞 Flutter UI 线程掉帧。
const int kBackgroundJsonDecodeThreshold = 24 * 1024;

Map<String, dynamic> _decodeJsonMapSync(String rawText) {
  final trimmed = rawText.trim();
  if (trimmed.isEmpty) return <String, dynamic>{};
  try {
    final dynamic decoded = jsonDecode(trimmed);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    }
  } catch (_) {}
  return <String, dynamic>{};
}

/// 智能 JSON 解析：小载荷直接同步解码（零 Isolate 通信开销），大载荷自动丢入后台 Isolate 解码。
Future<Map<String, dynamic>> decodeJsonMapAsync(String rawText) async {
  if (rawText.isEmpty) return <String, dynamic>{};
  if (rawText.length < kBackgroundJsonDecodeThreshold) {
    return _decodeJsonMapSync(rawText);
  }
  try {
    return await Isolate.run(() => _decodeJsonMapSync(rawText));
  } catch (_) {
    // 某些受限测试环境不支持 Isolate.run 时自动无缝回退同步解析
    return _decodeJsonMapSync(rawText);
  }
}
