class UrlUtils {
  UrlUtils._();

  static final RegExp _schemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+\-.]*://');
  static final RegExp _ipv4Pattern = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

  /// 判断主机是否为局域网/本机地址（缺省协议时自动补 http://）。
  static bool isLocalHost(String host) {
    final lower = host.trim().toLowerCase();
    if (lower.isEmpty) return false;
    if (lower == 'localhost' ||
        lower == '::1' ||
        lower.endsWith('.local') ||
        lower.endsWith('.lan') ||
        lower.endsWith('.internal')) {
      return true;
    }
    final match = _ipv4Pattern.firstMatch(lower);
    if (match != null) {
      final a = int.tryParse(match.group(1)!) ?? -1;
      final b = int.tryParse(match.group(2)!) ?? -1;
      if (a == 127 || a == 10) return true;
      if (a == 192 && b == 168) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 100 && b >= 64 && b <= 127) return true; // Tailscale / CGNAT
    }
    return false;
  }

  /// 规范化节点 Base URL：
  /// - 去除首尾空白、末尾多余斜杠、查询参数与锚点
  /// - 未填写协议时按主机类型自动补齐 `http://`（局域网/IP）或 `https://`（公网域名）
  /// - 保留子路径（例如 `https://example.com/zl`）
  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('请输入节点地址');
    }

    if (!_schemePattern.hasMatch(trimmed)) {
      final hostPart = trimmed.split('/').first.split(':').first;
      final scheme = isLocalHost(hostPart) ? 'http' : 'https';
      trimmed = '$scheme://$trimmed';
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const FormatException('节点地址格式不正确');
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw const FormatException('仅支持 http:// 或 https:// 地址');
    }

    final cleanedPath = _cleanPath(uri.path);
    final isDefaultPort = !uri.hasPort ||
        (scheme == 'http' && uri.port == 80) ||
        (scheme == 'https' && uri.port == 443);

    final buffer = StringBuffer()
      ..write(scheme)
      ..write('://')
      ..write(uri.host.contains(':') ? '[${uri.host}]' : uri.host);

    if (!isDefaultPort) {
      buffer
        ..write(':')
        ..write(uri.port);
    }
    if (cleanedPath.isNotEmpty) {
      buffer.write(cleanedPath);
    }
    return buffer.toString();
  }

  /// 返回带末尾斜杠的工作台入口 URL（确保子路径 `/zl/` 下相对路径正确解析）。
  static String buildEntryUrl(String rawBaseUrl) {
    final normalized = normalizeBaseUrl(rawBaseUrl);
    return '$normalized/';
  }

  /// 返回中继登录接口 URL：`<baseUrl>/api/auth/login`。
  static String buildLoginUrl(String rawBaseUrl) {
    final normalized = normalizeBaseUrl(rawBaseUrl);
    return '$normalized/api/auth/login';
  }

  /// 返回节点对应的默认 Cookie Path 前缀（根路径为 `/`，子路径如 `/zl/`）。
  static String extractCookiePathPrefix(String rawBaseUrl) {
    final normalized = normalizeBaseUrl(rawBaseUrl);
    final uri = Uri.parse(normalized);
    if (uri.path.isEmpty || uri.path == '/') {
      return '/';
    }
    return '${uri.path}/';
  }

  /// 校验节点地址是否合法。
  static bool isValidNodeUrl(String raw) {
    try {
      normalizeBaseUrl(raw);
      return true;
    } on FormatException {
      return false;
    }
  }

  static String _cleanPath(String rawPath) {
    if (rawPath.isEmpty || rawPath == '/') return '';
    final segments = rawPath.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return '';
    return '/${segments.join('/')}';
  }
}
