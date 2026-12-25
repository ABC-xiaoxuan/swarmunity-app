import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/node_config.dart';
import 'cookie_parser.dart';

class RelayAuthResult {
  const RelayAuthResult({
    required this.ok,
    this.cookies = const <ParsedCookie>[],
    this.nodeOnline = true,
    this.hostname = '',
    this.statusCode,
    this.errorMessage,
  });

  final bool ok;
  final List<ParsedCookie> cookies;
  final bool nodeOnline;
  final String hostname;
  final int? statusCode;
  final String? errorMessage;
}

class RelayAuthService {
  RelayAuthService({
    this.timeout = const Duration(seconds: 15),
  });

  final Duration timeout;

  /// 向 `<baseUrl>/api/auth/login` 发起中继登录请求并解析返回 Cookie。
  Future<RelayAuthResult> login(NodeConfig node) async {
    if (node.nodeId.trim().isEmpty || node.password.isEmpty) {
      return const RelayAuthResult(
        ok: false,
        errorMessage: '请填写完整的主机识别码与访问密码',
      );
    }

    late final Uri loginUri;
    try {
      loginUri = Uri.parse(node.loginUrl);
    } on FormatException catch (e) {
      return RelayAuthResult(ok: false, errorMessage: e.message);
    }

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(loginUri).timeout(timeout);
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final payload = utf8.encode(
        jsonEncode(<String, String>{
          'node_id': node.nodeId.trim(),
          'password': node.password,
        }),
      );
      request.add(payload);

      final response = await request.close().timeout(timeout);
      final bodyText =
          await response.transform(utf8.decoder).join().timeout(timeout);
      final statusCode = response.statusCode;

      Map<String, dynamic> bodyMap = <String, dynamic>{};
      try {
        final dynamic decoded = jsonDecode(bodyText);
        if (decoded is Map<String, dynamic>) {
          bodyMap = decoded;
        }
      } catch (_) {
        // 非 JSON 响应（如 Nginx 502/404 HTML 页）
      }

      final detail = (bodyMap['detail'] as String?)?.trim();

      if (statusCode >= 200 && statusCode < 300) {
        final rawSetCookies = response.headers['set-cookie'] ?? <String>[];
        final parsedCookies = CookieParser.parseHeaders(
          rawSetCookies,
          defaultPath: node.cookiePathPrefix,
        );
        final nodeOnline = bodyMap['node_online'] as bool? ?? true;
        final hostname = (bodyMap['hostname'] as String?)?.trim() ?? '';

        return RelayAuthResult(
          ok: true,
          cookies: parsedCookies,
          nodeOnline: nodeOnline,
          hostname: hostname,
          statusCode: statusCode,
        );
      }

      return RelayAuthResult(
        ok: false,
        statusCode: statusCode,
        errorMessage: _friendlyHttpError(statusCode, detail),
      );
    } on TimeoutException {
      return const RelayAuthResult(
        ok: false,
        errorMessage: '连接超时，请检查网络状态或中继地址是否可达',
      );
    } on HandshakeException {
      return const RelayAuthResult(
        ok: false,
        errorMessage: 'HTTPS 证书验证失败，请确认中继服务器证书有效',
      );
    } on SocketException catch (e) {
      return RelayAuthResult(
        ok: false,
        errorMessage: '无法连接到服务器，请检查网络或地址（${e.message}）',
      );
    } catch (e) {
      return RelayAuthResult(
        ok: false,
        errorMessage: '登录发生异常：$e',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 将登录得到的 Cookie 写入原生 WebView CookieManager（兼容子路径 path）。
  Future<void> injectCookies(NodeConfig node, List<ParsedCookie> cookies) async {
    final cookieManager = CookieManager.instance();
    final entryUri = WebUri(node.entryUrl);

    for (final cookie in cookies) {
      final expiresDate = cookie.expires?.millisecondsSinceEpoch;
      final sameSite = switch (cookie.sameSite) {
        CookieSameSite.lax => HTTPCookieSameSitePolicy.LAX,
        CookieSameSite.strict => HTTPCookieSameSitePolicy.STRICT,
        CookieSameSite.none => HTTPCookieSameSitePolicy.NONE,
        null => HTTPCookieSameSitePolicy.LAX,
      };

      await cookieManager.setCookie(
        url: entryUri,
        name: cookie.name,
        value: cookie.value,
        path: cookie.path,
        domain: cookie.domain,
        maxAge: cookie.maxAge,
        expiresDate: expiresDate,
        isSecure: cookie.isSecure,
        isHttpOnly: cookie.isHttpOnly,
        sameSite: sameSite,
      );
    }
  }

  static String _friendlyHttpError(int statusCode, String? serverDetail) {
    if (serverDetail != null && serverDetail.isNotEmpty) {
      if (statusCode == 429) {
        return '$serverDetail（429）';
      }
      return serverDetail;
    }
    return switch (statusCode) {
      401 => '主机识别码或访问密码错误（401）',
      403 => '访问被拒绝，请检查节点权限（403）',
      404 => '未找到登录接口，请检查中继地址与子路径是否正确（404）',
      429 => '登录尝试过于频繁，请 5 分钟后再试（429）',
      502 || 503 || 504 => '中继服务或目标节点离线，请稍后重试（HTTP $statusCode）',
      _ => '登录失败（HTTP $statusCode）',
    };
  }
}
