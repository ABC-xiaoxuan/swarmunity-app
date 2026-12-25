import 'dart:io';

enum CookieSameSite { lax, strict, none }

class ParsedCookie {
  const ParsedCookie({
    required this.name,
    required this.value,
    this.path = '/',
    this.domain,
    this.maxAge,
    this.expires,
    this.isSecure = false,
    this.isHttpOnly = false,
    this.sameSite,
  });

  final String name;
  final String value;
  final String path;
  final String? domain;
  final int? maxAge;
  final DateTime? expires;
  final bool isSecure;
  final bool isHttpOnly;
  final CookieSameSite? sameSite;

  @override
  String toString() =>
      'ParsedCookie($name, path=$path, domain=$domain, maxAge=$maxAge, secure=$isSecure, httpOnly=$isHttpOnly, sameSite=$sameSite)';
}

/// 兼容多条及逗号合并的 RFC 6265 `Set-Cookie` 响应头解析器。
class CookieParser {
  CookieParser._();

  /// 将被某些代理或 HTTP 客户端用逗号拼接的多条 `Set-Cookie` 拆分为单条，
  /// 同时避免误切 `Expires=Wed, 23 Dec 2026 15:00:00 GMT` 中的逗号。
  static List<String> splitCombinedHeader(String header) {
    final results = <String>[];
    if (header.trim().isEmpty) return results;

    final buffer = StringBuffer();
    var inExpiresValue = false;
    var currentSegment = StringBuffer();

    for (var i = 0; i < header.length; i++) {
      final ch = header[i];

      if (ch == ';') {
        inExpiresValue = false;
        currentSegment.clear();
        buffer.write(ch);
        continue;
      }

      if (ch == ',' && !inExpiresValue) {
        final candidate = buffer.toString().trim();
        if (candidate.isNotEmpty) {
          results.add(candidate);
        }
        buffer.clear();
        currentSegment.clear();
        continue;
      }

      buffer.write(ch);
      currentSegment.write(ch);

      if (ch == '=') {
        final attrName = currentSegment.toString().trim().toLowerCase();
        if (attrName == 'expires=') {
          inExpiresValue = true;
        }
      }
    }

    final tail = buffer.toString().trim();
    if (tail.isNotEmpty) {
      results.add(tail);
    }
    return results;
  }

  /// 解析单条 `Set-Cookie` 响应头。
  static ParsedCookie? parseSingle(String raw, {String defaultPath = '/'}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final parts = trimmed.split(';');
    final first = parts.first.trim();
    final eqIdx = first.indexOf('=');
    if (eqIdx <= 0) return null;

    final name = first.substring(0, eqIdx).trim();
    final value = first.substring(eqIdx + 1).trim();
    if (name.isEmpty) return null;

    var path = defaultPath.isEmpty ? '/' : defaultPath;
    String? domain;
    int? maxAge;
    DateTime? expires;
    var isSecure = false;
    var isHttpOnly = false;
    CookieSameSite? sameSite;

    for (var i = 1; i < parts.length; i++) {
      final attr = parts[i].trim();
      if (attr.isEmpty) continue;

      final attrEq = attr.indexOf('=');
      if (attrEq == -1) {
        final flag = attr.toLowerCase();
        if (flag == 'secure') {
          isSecure = true;
        } else if (flag == 'httponly') {
          isHttpOnly = true;
        }
        continue;
      }

      final key = attr.substring(0, attrEq).trim().toLowerCase();
      final val = attr.substring(attrEq + 1).trim();
      switch (key) {
        case 'path':
          if (val.isNotEmpty) {
            path = val.startsWith('/') ? val : '/$val';
          }
          break;
        case 'domain':
          if (val.isNotEmpty) {
            domain = val;
          }
          break;
        case 'max-age':
          maxAge = int.tryParse(val);
          break;
        case 'expires':
          try {
            expires = HttpDate.parse(val);
          } catch (_) {
            // 忽略非标准日期格式
          }
          break;
        case 'samesite':
          switch (val.toLowerCase()) {
            case 'lax':
              sameSite = CookieSameSite.lax;
              break;
            case 'strict':
              sameSite = CookieSameSite.strict;
              break;
            case 'none':
              sameSite = CookieSameSite.none;
              break;
          }
          break;
      }
    }

    return ParsedCookie(
      name: name,
      value: value,
      path: path,
      domain: domain,
      maxAge: maxAge,
      expires: expires,
      isSecure: isSecure,
      isHttpOnly: isHttpOnly,
      sameSite: sameSite,
    );
  }

  /// 解析多条 `Set-Cookie` 响应头列表。
  static List<ParsedCookie> parseHeaders(
    List<String> rawHeaders, {
    String defaultPath = '/',
  }) {
    final parsed = <ParsedCookie>[];
    for (final raw in rawHeaders) {
      for (final single in splitCombinedHeader(raw)) {
        final cookie = parseSingle(single, defaultPath: defaultPath);
        if (cookie != null) {
          parsed.add(cookie);
        }
      }
    }
    return parsed;
  }
}
