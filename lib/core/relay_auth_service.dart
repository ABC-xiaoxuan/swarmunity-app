import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/node_config.dart';
import 'cookie_parser.dart';
import 'platform_env.dart';
import 'url_utils.dart';

class RelayAuthResult {
  const RelayAuthResult({
    required this.ok,
    this.cookies = const <ParsedCookie>[],
    this.resolvedUrl,
    this.nodeOnline = true,
    this.hostname = '',
    this.statusCode,
    this.errorMessage,
  });

  final bool ok;
  final List<ParsedCookie> cookies;
  /// Plus SSO 登录后解析得到的最终工作台基址（如 `https://r1.smucloud.com`）。
  final String? resolvedUrl;
  final bool nodeOnline;
  final String hostname;
  final int? statusCode;
  final String? errorMessage;
}

class _JarEntry {
  const _JarEntry({
    required this.cookie,
    required this.domain,
    required this.hostOnly,
    required this.path,
  });

  final ParsedCookie cookie;
  final String domain;
  final bool hostOnly;
  final String path;
}

/// 按 RFC 6265 作用域（域名 + 路径 + Secure）管理多跳重定向中的 Cookie，绝不向日志输出 Cookie 明文。
class _DomainCookieJar {
  final Map<String, _JarEntry> _entries = <String, _JarEntry>{};

  static String _normalizeDomain(String raw) {
    var d = raw.trim().toLowerCase();
    while (d.startsWith('.')) {
      d = d.substring(1);
    }
    return d;
  }

  static String _normalizePath(String raw) {
    final p = raw.trim();
    if (p.isEmpty || !p.startsWith('/')) return '/';
    return p;
  }

  void storeFromHeaders(Uri requestUri, List<String> rawSetCookies) {
    if (rawSetCookies.isEmpty) return;
    final parsed = CookieParser.parseHeaders(rawSetCookies, defaultPath: '/');
    final reqHost = requestUri.host.toLowerCase();
    final nowUtc = DateTime.now().toUtc();

    for (final c in parsed) {
      final hasDomainAttr = c.domain != null && c.domain!.trim().isNotEmpty;
      final domain =
          hasDomainAttr ? _normalizeDomain(c.domain!) : reqHost;
      if (domain.isEmpty) continue;
      // 防止跨无关顶级域注入
      if (hasDomainAttr && reqHost != domain && !reqHost.endsWith('.$domain')) {
        continue;
      }
      final hostOnly = !hasDomainAttr;
      final path = _normalizePath(c.path);
      final key = '$domain|$hostOnly|$path|${c.name}';

      final expired = (c.maxAge != null && c.maxAge! <= 0) ||
          (c.expires != null && c.expires!.toUtc().isBefore(nowUtc));
      if (expired) {
        _entries.remove(key);
        continue;
      }

      _entries[key] = _JarEntry(
        cookie: c,
        domain: domain,
        hostOnly: hostOnly,
        path: path,
      );
    }
  }

  bool _matches(_JarEntry entry, Uri targetUri) {
    final targetHost = targetUri.host.toLowerCase();
    final domainMatches = entry.hostOnly
        ? targetHost == entry.domain
        : (targetHost == entry.domain ||
            targetHost.endsWith('.${entry.domain}'));
    if (!domainMatches) return false;

    if (entry.cookie.isSecure && targetUri.scheme.toLowerCase() != 'https') {
      return false;
    }

    final targetPath = targetUri.path.isEmpty ? '/' : targetUri.path;
    if (entry.path == '/') return true;
    if (targetPath == entry.path) return true;
    final prefix = entry.path.endsWith('/') ? entry.path : '${entry.path}/';
    return targetPath.startsWith(prefix);
  }

  List<ParsedCookie> cookiesForUri(Uri targetUri) {
    final byName = <String, _JarEntry>{};
    for (final entry in _entries.values) {
      if (!_matches(entry, targetUri)) continue;
      final prev = byName[entry.cookie.name];
      // 更具体路径/hostOnly 优先覆盖父域同名 Cookie
      if (prev == null ||
          entry.path.length > prev.path.length ||
          (entry.path.length == prev.path.length && entry.hostOnly)) {
        byName[entry.cookie.name] = entry;
      }
    }
    return byName.values.map((e) => e.cookie).toList();
  }

  String cookieHeaderForUri(Uri targetUri) {
    final matched = cookiesForUri(targetUri);
    if (matched.isEmpty) return '';
    return matched.map((c) => '${c.name}=${c.value}').join('; ');
  }
}

class RelayAuthService {
  RelayAuthService({
    this.timeout = const Duration(seconds: 15),
  });

  final Duration timeout;

  static const int _maxPlusRedirects = 8;

  /// 统一登录入口：根据节点模式自动分发至 Swarmunity Plus SSO 或自建公网中继登录。
  Future<RelayAuthResult> login(NodeConfig node) {
    if (node.isPlus) {
      return loginPlus(node);
    }
    return _loginSelfHostedRelay(node);
  }

  /// Swarmunity Plus（`smucloud.com`）官网统一账号 SSO 免登：
  /// 1) `POST <portal>/api/auth/login` 携带 `{email, password, next_url}`；
  /// 2) 按域名维护 CookieJar 逐跳手动跟踪 `/go-workbench` 的 302 重定向（最多 8 跳）；
  /// 3) 提取最终工作台 origin 与对应域名 Cookie，调用 `<finalOrigin>/api/auth/me` 校验会话。
  Future<RelayAuthResult> loginPlus(NodeConfig node) async {
    final email = node.nodeId.trim();
    if (email.isEmpty || node.password.isEmpty) {
      return const RelayAuthResult(
        ok: false,
        errorMessage: '请填写完整的 Swarmunity Plus 官网账号与密码',
      );
    }

    late final Uri rawPortalUri;
    try {
      rawPortalUri = Uri.parse(node.portalBaseUrl);
    } on FormatException catch (e) {
      return RelayAuthResult(ok: false, errorMessage: e.message);
    }

    // 若用户误填了 r1.smucloud.com / v.smucloud.com / smucloud.com，自动归位到官网登录域 www.smucloud.com
    final rawHost = rawPortalUri.host.toLowerCase();
    final Uri portalUri;
    if (rawHost == 'smucloud.com' ||
        (rawHost.endsWith('.smucloud.com') && rawHost != 'www.smucloud.com')) {
      portalUri = Uri.parse(NodeConfig.defaultPlusPortalUrl);
    } else {
      portalUri = rawPortalUri;
    }

    final portalOrigin = _extractOrigin(portalUri);
    final loginUri = Uri.parse('$portalOrigin/api/auth/login');
    final jar = _DomainCookieJar();

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      // Step 1: 官网账号登录
      final loginReq = await client.postUrl(loginUri).timeout(timeout);
      loginReq.followRedirects = false;
      loginReq.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      loginReq.headers.set(HttpHeaders.acceptHeader, 'application/json');
      loginReq.headers.set('Origin', portalOrigin);
      loginReq.headers.set(HttpHeaders.refererHeader, '$portalOrigin/login');
      loginReq.add(
        utf8.encode(
          jsonEncode(<String, String>{
            'email': email,
            'password': node.password,
            'next_url': '/go-workbench?next=%2F',
          }),
        ),
      );

      final loginResp = await loginReq.close().timeout(timeout);
      final loginBody =
          await loginResp.transform(utf8.decoder).join().timeout(timeout);
      final loginStatus = loginResp.statusCode;
      jar.storeFromHeaders(
        loginUri,
        loginResp.headers['set-cookie'] ?? const <String>[],
      );

      Map<String, dynamic> loginJson = <String, dynamic>{};
      try {
        final dynamic decoded = jsonDecode(loginBody);
        if (decoded is Map) {
          loginJson = decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}

      if (loginStatus < 200 || loginStatus >= 400) {
        final detail = _extractServerMessage(loginJson);
        return RelayAuthResult(
          ok: false,
          statusCode: loginStatus,
          errorMessage: _friendlyPlusLoginError(loginStatus, detail),
        );
      }

      if (loginJson['ok'] == false) {
        final detail = _extractServerMessage(loginJson);
        return RelayAuthResult(
          ok: false,
          statusCode: loginStatus,
          errorMessage: detail.isNotEmpty ? detail : '官网账号或密码不正确',
        );
      }

      var redirectTarget = ((loginJson['redirect'] ??
                  loginJson['redirect_url'] ??
                  loginJson['next_url']) as String?)
              ?.trim() ??
          '';
      if (redirectTarget.isEmpty) {
        final loc = loginResp.headers.value(HttpHeaders.locationHeader)?.trim();
        redirectTarget = (loc != null && loc.isNotEmpty)
            ? loc
            : '/go-workbench?next=%2F';
      }

      // Step 2: 逐跳手动跟踪 /go-workbench 302 跳转并按域收集 Cookie
      var currentUri = loginUri.resolve(redirectTarget);
      String finalBody = '';
      var finalStatus = 200;
      var hops = 0;

      while (hops < _maxPlusRedirects) {
        final scheme = currentUri.scheme.toLowerCase();
        if (scheme != 'http' && scheme != 'https') {
          return const RelayAuthResult(
            ok: false,
            errorMessage: '工作台跳转地址协议不受支持，请检查官网入口配置',
          );
        }

        final req = await client.getUrl(currentUri).timeout(timeout);
        req.followRedirects = false;
        req.headers.set(
          HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8',
        );
        final hdr = jar.cookieHeaderForUri(currentUri);
        if (hdr.isNotEmpty) {
          req.headers.set(HttpHeaders.cookieHeader, hdr);
        }

        final resp = await req.close().timeout(timeout);
        jar.storeFromHeaders(
          currentUri,
          resp.headers['set-cookie'] ?? const <String>[],
        );
        finalStatus = resp.statusCode;

        if (finalStatus >= 300 && finalStatus < 400) {
          final loc = resp.headers.value(HttpHeaders.locationHeader)?.trim();
          await resp.drain<void>().timeout(timeout);
          if (loc == null || loc.isEmpty) {
            return RelayAuthResult(
              ok: false,
              statusCode: finalStatus,
              errorMessage: '工作台重定向缺少目标地址（HTTP $finalStatus）',
            );
          }
          currentUri = currentUri.resolve(loc);
          hops++;
          continue;
        }

        finalBody = await resp.transform(utf8.decoder).join().timeout(timeout);

        // 兼容极少数通过 HTML meta refresh 跳转的页面
        final metaUrl = _extractMetaRefreshUrl(finalBody);
        if (metaUrl != null && metaUrl.isNotEmpty) {
          currentUri = currentUri.resolve(metaUrl);
          hops++;
          continue;
        }
        break;
      }

      if (hops >= _maxPlusRedirects) {
        return const RelayAuthResult(
          ok: false,
          errorMessage: '工作台免登重定向次数过多（超过 8 跳），请稍后重试或检查官网节点状态',
        );
      }

      final lowerPath = currentUri.path.toLowerCase();
      if (lowerPath == '/login' || lowerPath.endsWith('/login')) {
        return const RelayAuthResult(
          ok: false,
          statusCode: 401,
          errorMessage:
              '官网账号登录成功，但工作台跳转被退回登录页，请确认该账号已在电脑端完成 Swarmunity Plus 节点绑定',
        );
      }

      final finalOrigin = _extractOrigin(currentUri);
      final workbenchBaseUri = Uri.parse('$finalOrigin/');

      // Step 3: 调用 <finalOrigin>/api/auth/me 校验免登会话是否真正生效
      final meUri = Uri.parse('$finalOrigin/api/auth/me');
      final meReq = await client.getUrl(meUri).timeout(timeout);
      meReq.followRedirects = false;
      meReq.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final meCookieHdr = jar.cookieHeaderForUri(meUri);
      if (meCookieHdr.isNotEmpty) {
        meReq.headers.set(HttpHeaders.cookieHeader, meCookieHdr);
      }

      final meResp = await meReq.close().timeout(timeout);
      final meBody =
          await meResp.transform(utf8.decoder).join().timeout(timeout);
      final meStatus = meResp.statusCode;
      jar.storeFromHeaders(
        meUri,
        meResp.headers['set-cookie'] ?? const <String>[],
      );

      Map<String, dynamic> meJson = <String, dynamic>{};
      try {
        final dynamic decoded = jsonDecode(meBody);
        if (decoded is Map) {
          meJson = decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}

      final workbenchCookies = jar.cookiesForUri(workbenchBaseUri);
      final isAuthenticated = meStatus >= 200 &&
          meStatus < 300 &&
          (meJson['authenticated'] == true ||
              meJson['ok'] == true ||
              meJson['user'] != null ||
              (meJson['email'] is String &&
                  (meJson['email'] as String).isNotEmpty));

      if (isAuthenticated) {
        final nodeOnline = meJson['node_online'] as bool? ?? true;
        final hostname = ((meJson['hostname'] ??
                    meJson['node_id'] ??
                    meJson['email']) as String?)
                ?.trim() ??
            '';
        return RelayAuthResult(
          ok: true,
          cookies: workbenchCookies,
          resolvedUrl: finalOrigin,
          nodeOnline: nodeOnline,
          hostname: hostname,
          statusCode: meStatus,
        );
      }

      // 若落地页仍停留在官网域名且返回 HTML（如多节点选择页或未绑定提示页），给出明确中文诊断
      if (currentUri.host.toLowerCase() == portalUri.host.toLowerCase() &&
          finalBody.toLowerCase().contains('<html')) {
        return RelayAuthResult(
          ok: false,
          statusCode: finalStatus,
          errorMessage:
              '官网账号已通过校验，但未能自动跳转到工作台域名（当前停留在 ${currentUri.host}${currentUri.path}）。请确认账号下有唯一在线节点或在官网先进入一次工作台',
        );
      }

      final meDetail = _extractServerMessage(meJson);
      return RelayAuthResult(
        ok: false,
        statusCode: meStatus,
        errorMessage: meDetail.isNotEmpty
            ? '工作台免登校验未通过：$meDetail'
            : '工作台免登校验未通过（${currentUri.host}，HTTP $meStatus），请确认节点已在线绑定',
      );
    } on TimeoutException {
      return const RelayAuthResult(
        ok: false,
        errorMessage: '连接 Swarmunity Plus 超时，请检查手机网络后重试',
      );
    } on HandshakeException {
      return const RelayAuthResult(
        ok: false,
        errorMessage: 'HTTPS 证书验证失败，请检查网络环境或官网地址',
      );
    } on SocketException catch (e) {
      return RelayAuthResult(
        ok: false,
        errorMessage: '无法连接到 Swarmunity Plus 服务器（${e.message}）',
      );
    } catch (e) {
      return RelayAuthResult(
        ok: false,
        errorMessage: 'Plus 登录发生异常：$e',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 旧版自建公网中继：向 `<baseUrl>/api/auth/login` 发送 `{node_id, password}` 并解析 Cookie。
  Future<RelayAuthResult> _loginSelfHostedRelay(NodeConfig node) async {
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

  /// 将登录得到的 Cookie 写入原生 WebView CookieManager（兼容 Plus 工作台域名与子路径 path）。
  Future<void> injectCookies(
    NodeConfig node,
    List<ParsedCookie> cookies, {
    String? targetUrl,
  }) async {
    if (isHarmonyOS) return;
    final cookieManager = CookieManager.instance();
    final resolvedEntry = (targetUrl != null && targetUrl.trim().isNotEmpty)
        ? UrlUtils.buildEntryUrl(targetUrl)
        : node.entryUrl;
    final entryUri = WebUri(resolvedEntry);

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

  static String _extractOrigin(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
    final isDefaultPort = !uri.hasPort ||
        (scheme == 'http' && uri.port == 80) ||
        (scheme == 'https' && uri.port == 443);
    return isDefaultPort ? '$scheme://$host' : '$scheme://$host:${uri.port}';
  }

  static String _extractServerMessage(Map<String, dynamic> map) {
    for (final key in const <String>['detail', 'error', 'message']) {
      final val = map[key];
      if (val is String && val.trim().isNotEmpty) {
        return val.trim();
      }
    }
    return '';
  }

  static String? _extractMetaRefreshUrl(String html) {
    if (html.isEmpty || html.length > 64 * 1024) return null;
    final match = RegExp(
      r'''<meta[^>]+http-equiv\s*=\s*["']?refresh["']?[^>]+content\s*=\s*["'][^"']*url\s*=\s*([^"';\s>]+)''',
      caseSensitive: false,
    ).firstMatch(html);
    return match?.group(1)?.trim();
  }

  static String _friendlyPlusLoginError(int statusCode, String serverDetail) {
    if (serverDetail.isNotEmpty) {
      if (statusCode == 429) return '$serverDetail（429）';
      return serverDetail;
    }
    return switch (statusCode) {
      400 || 401 => 'Swarmunity Plus 官网账号或密码错误（HTTP $statusCode）',
      403 => '账号暂不可登录，请检查 Plus 账号状态（403）',
      404 => '未找到 Plus 登录接口，请确认官网地址为 https://www.smucloud.com（404）',
      429 => '登录尝试过于频繁，请稍后再试（429）',
      502 || 503 || 504 => 'Swarmunity Plus 服务暂时不可用，请稍后重试（HTTP $statusCode）',
      _ => 'Plus 官网登录失败（HTTP $statusCode）',
    };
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
