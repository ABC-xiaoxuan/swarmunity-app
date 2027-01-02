import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../models/collab_models.dart';
import '../models/node_config.dart';
import '../models/pet_models.dart';
import '../models/style_mirror_models.dart';
import '../models/swarm_models.dart';
import '../models/token_receipt_models.dart';
import '../models/v170_models.dart';
import '../models/v180_models.dart';
import '../models/voice_call_models.dart';
import 'cookie_parser.dart';
import 'json_decode_helper.dart';
import 'notification_service.dart';
import 'relay_auth_service.dart';
import 'url_utils.dart';

class SwarmApiException implements Exception {
  const SwarmApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Swarmunity 原生 HTTP 接口客户端（支持子路径 `/zl`、局域网明文与中继 Cookie 自动续期）。
class SwarmApiClient {
  SwarmApiClient({
    required this.node,
    required this.authService,
    List<ParsedCookie> initialCookies = const <ParsedCookie>[],
    this.timeout = const Duration(seconds: 20),
    this.onResolvedUrlUpdated,
  }) {
    _storeCookies(initialCookies);
    if (node.isPlus && node.resolvedWorkbenchUrl.trim().isNotEmpty) {
      _resolvedBaseUrlOverride =
          UrlUtils.normalizeBaseUrl(node.resolvedWorkbenchUrl);
    }
  }

  final NodeConfig node;
  final RelayAuthService authService;
  final Duration timeout;
  final void Function(String resolvedUrl)? onResolvedUrlUpdated;

  final Map<String, String> _cookies = <String, String>{};
  final Map<String, String> _etagCache = <String, String>{};
  String? _resolvedBaseUrlOverride;
  Completer<bool>? _reloginInFlight;
  HttpClient? _httpClient;
  bool _disposed = false;

  HttpClient _getClient() {
    if (_disposed) {
      return HttpClient()
        ..connectionTimeout = timeout
        ..idleTimeout = const Duration(seconds: 25)
        ..maxConnectionsPerHost = 6;
    }
    return _httpClient ??= HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 30)
      ..maxConnectionsPerHost = 6;
  }

  /// 网络切换（Wi-Fi ↔ 5G）或手动重连时重置底层 TCP 连接池与条件缓存。
  void resetConnections() {
    _httpClient?.close(force: true);
    _httpClient = null;
    _etagCache.clear();
  }

  /// 退出节点时统一关闭复用连接池，防止底层 Socket 泄漏。
  void dispose() {
    _disposed = true;
    _httpClient?.close(force: true);
    _httpClient = null;
  }

  /// 将当前内存中的中继 / Plus Cookie 同步到内置 WebView CookieManager，保证内嵌 HTML/PDF/视频子资源不 401。
  Future<void> syncCookiesToWebView() async {
    if (_cookies.isEmpty) return;
    final currentPrefix = UrlUtils.extractCookiePathPrefix(baseUrl);
    final list = _cookies.entries
        .map(
          (e) => ParsedCookie(
            name: e.key,
            value: e.value,
            path: currentPrefix,
          ),
        )
        .toList();
    try {
      await authService.injectCookies(
        node,
        list,
        targetUrl: '$baseUrl/',
      );
    } catch (_) {}
  }

  String get baseUrl => _resolvedBaseUrlOverride ?? node.normalizedBaseUrl;

  String get cookieHeader => NotificationService.buildCookieHeader(_cookies);

  Map<String, String> get imageAuthHeaders {
    final hdr = cookieHeader;
    if (hdr.isEmpty) return const <String, String>{};
    return <String, String>{HttpHeaders.cookieHeader: hdr};
  }

  void updateCookies(List<ParsedCookie> cookies) {
    _storeCookies(cookies);
  }

  void _storeCookies(List<ParsedCookie> cookies) {
    for (final c in cookies) {
      if (c.name.trim().isNotEmpty) {
        _cookies[c.name.trim()] = c.value;
      }
    }
  }

  /// 将相对路径（如 `/api/uploads/xxx.png`）拼接到当前节点地址（兼容 `/zl` 子路径）。
  String resolveUrl(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return baseUrl;
    if (trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('data:')) {
      return trimmed;
    }
    final cleanPath = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    return '$baseUrl$cleanPath';
  }

  /// 在公网中继或 Swarmunity Plus 模式下主动刷新登录 Cookie 并同步回 WebView CookieManager。
  Future<bool> reloginRelay() async {
    if (!node.requiresAuth) return false;
    if (_reloginInFlight != null) {
      return _reloginInFlight!.future;
    }
    final completer = Completer<bool>();
    _reloginInFlight = completer;
    try {
      final res = await authService.login(node);
      if (res.ok) {
        if (res.resolvedUrl != null && res.resolvedUrl!.trim().isNotEmpty) {
          final normalized = UrlUtils.normalizeBaseUrl(res.resolvedUrl!);
          if (_resolvedBaseUrlOverride != normalized) {
            _resolvedBaseUrlOverride = normalized;
            resetConnections();
            onResolvedUrlUpdated?.call(normalized);
          }
        }
        if (node.isPlus) {
          _cookies.clear();
        }
        _storeCookies(res.cookies);
        try {
          await authService.injectCookies(
            node,
            res.cookies,
            targetUrl: '$baseUrl/',
          );
        } catch (_) {}
        completer.complete(true);
        return true;
      }
      completer.complete(false);
      return false;
    } catch (_) {
      completer.complete(false);
      return false;
    } finally {
      _reloginInFlight = null;
    }
  }

  Future<DashboardSnapshot> fetchSnapshot() async {
    final data = await _requestJson('GET', '/api/snapshot');
    return DashboardSnapshot.fromJson(data);
  }

  // ── 多人协作 Session & 群聊室（/api/collab/* & /api/room/* & /api/chatgroup） ──

  /// 获取本机开启协作的会话映射与已加入的外部协作房间列表。
  Future<CollabOverview> fetchCollabOverview() async {
    try {
      final data = await _requestJson('GET', '/api/collab/sessions');
      return CollabOverview.fromJson(data);
    } catch (_) {
      return const CollabOverview();
    }
  }

  /// 获取多 Agent × 多人群聊室列表（未启用或不支持时返回空列表）。
  Future<List<ChatgroupRoom>> fetchChatgroupRooms() async {
    try {
      final data = await _requestJson(
        'POST',
        '/api/chatgroup',
        body: const <String, dynamic>{'op': 'list'},
      );
      final raw = data['rooms'];
      if (raw is! List) return const <ChatgroupRoom>[];
      final out = <ChatgroupRoom>[];
      for (final item in raw) {
        if (item is Map) {
          final room = ChatgroupRoom.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (room.token.isNotEmpty) out.add(room);
        }
      }
      return out;
    } catch (_) {
      return const <ChatgroupRoom>[];
    }
  }

  /// 移出外部协作房间卡片。
  Future<void> removeJoinedCollabRoom(String token) async {
    await _requestJson(
      'DELETE',
      '/api/collab/joined/${Uri.encodeComponent(token)}',
    );
  }

  /// 切换本机会话的普通/协作模式（`mode`: `'collab'` 或 `'solo'`）。
  Future<CollabSessionInfo?> setSessionCollabMode(
    String workId, {
    required String mode,
    String hostName = '',
    List<String> allowedNodes = const <String>[],
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/collab',
      body: <String, dynamic>{
        'mode': mode,
        'host_name': hostName.trim(),
        'allowed_nodes': allowedNodes,
      },
    );
    final raw = data['collab'];
    if (raw is Map) {
      return CollabSessionInfo.fromJson(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  /// 拉取外部协作房间实时状态与消息记录（房主切回普通模式时抛出 statusCode 404/410）。
  Future<CollabRoomState> fetchCollabRoomState(
    String token, {
    int limit = 120,
  }) async {
    final data = await _requestJson(
      'GET',
      '/api/room/${Uri.encodeComponent(token)}/state?limit=$limit',
      customTimeout: const Duration(seconds: 22),
    );
    return CollabRoomState.fromJson(data);
  }

  /// 在外部协作房间内以指定署名发送消息。
  Future<void> sendCollabRoomMessage(
    String token, {
    required String prompt,
    required String sender,
  }) async {
    await _requestJson(
      'POST',
      '/api/room/${Uri.encodeComponent(token)}/send',
      body: <String, dynamic>{
        'prompt': prompt,
        'sender': sender,
      },
      customTimeout: const Duration(seconds: 30),
    );
  }

  /// 拉取节点 `/api/brand` 品牌与助理名称配置；失败时返回 `null`（不覆盖已有缓存）。
  Future<BrandInfo?> fetchBrand() async {
    try {
      final data = await _requestJson('GET', '/api/brand');
      if (data.isEmpty) return null;
      return BrandInfo.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  // ── 大肥鱼动态灵宠插件（/api/plugin-api/dafeiyu-pet/*） ──

  /// 查询节点是否启用大肥鱼灵宠插件并获取完整状态；未安装（404）返回 `null`。
  Future<PetState?> fetchPetState() async {
    try {
      final data = await _requestJson('GET', '/api/plugin-api/dafeiyu-pet/state');
      if (data['ok'] != true) return null;
      return PetState.fromJson(data);
    } on SwarmApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// 获取灵宠插件实时天气（免费 Open-Meteo / wttr 后端缓存）。
  Future<PetWeather?> fetchPetWeather({
    bool force = false,
    String city = '',
  }) async {
    try {
      final params = <String>[
        if (force) 'force=true',
        if (city.trim().isNotEmpty)
          'city=${Uri.encodeQueryComponent(city.trim())}',
      ];
      final q = params.isNotEmpty ? '?${params.join('&')}' : '';
      final data = await _requestJson(
        'GET',
        '/api/plugin-api/dafeiyu-pet/weather$q',
        customTimeout: const Duration(seconds: 20),
      );
      return PetWeather.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  /// 执行灵宠互动动作（feed / drink_water / pat / play / stretch_done / sleep / wake / task_completed）。
  Future<PetState?> performPetAction(
    String action, {
    String text = '',
    String source = 'mobile_app',
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/plugin-api/dafeiyu-pet/action',
      body: <String, dynamic>{
        'action': action,
        'text': text,
        'source': source,
      },
    );
    return PetState.fromJson(data);
  }

  /// 更新灵宠配置（节日装扮 festival_theme、喝水目标、久坐/喝水提醒间隔、天气城市、生日等）。
  Future<PetState?> patchPetConfig(Map<String, dynamic> patch) async {
    final data = await _requestJson(
      'PATCH',
      '/api/plugin-api/dafeiyu-pet/config',
      body: patch,
    );
    return PetState.fromJson(data);
  }

  /// 新增灵宠自定义定时提醒。
  Future<PetState?> addPetReminder({
    required String label,
    required String kind,
    String time = '',
    int everyMinutes = 0,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/plugin-api/dafeiyu-pet/reminders',
      body: <String, dynamic>{
        'label': label,
        'kind': kind,
        'time': time,
        'every_minutes': everyMinutes,
      },
    );
    return PetState.fromJson(data);
  }

  /// 开关或标记已触发某条灵宠定时提醒。
  Future<PetState?> patchPetReminder(
    String rid, {
    bool? enabled,
    String? lastFiredKey,
  }) async {
    final data = await _requestJson(
      'PATCH',
      '/api/plugin-api/dafeiyu-pet/reminders/${Uri.encodeComponent(rid)}',
      body: <String, dynamic>{
        'enabled': ?enabled,
        'last_fired_key': ?lastFiredKey,
      },
    );
    return PetState.fromJson(data);
  }

  /// 删除灵宠定时提醒。
  Future<PetState?> deletePetReminder(String rid) async {
    final data = await _requestJson(
      'DELETE',
      '/api/plugin-api/dafeiyu-pet/reminders/${Uri.encodeComponent(rid)}',
    );
    return PetState.fromJson(data);
  }

  /// 拉取灵宠今日小结。
  Future<PetDailyRecap?> fetchPetRecap() async {
    try {
      final data = await _requestJson('GET', '/api/plugin-api/dafeiyu-pet/recap');
      return PetDailyRecap.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  /// 按需下载节点静态插件二进制资源（例如开源 `whale-girl` PNG 精灵图），自动带中继 Cookie 与 401 续期。
  Future<Uint8List?> fetchPluginAssetBytes(
    String path, {
    bool allowRetryAuth = true,
  }) async {
    final uri = Uri.parse(resolveUrl(path));
    final client = _getClient();
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      if (cookieHeader.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, cookieHeader);
      }
      final resp = await req.close().timeout(const Duration(seconds: 20));
      if (resp.statusCode == 401 && allowRetryAuth && node.requiresAuth) {
        await resp.drain<void>();
        final refreshed = await reloginRelay();
        if (refreshed) {
          return await fetchPluginAssetBytes(path, allowRetryAuth: false);
        }
        return null;
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await resp.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(const Duration(seconds: 25))) {
        builder.add(chunk);
        if (builder.length > 4 * 1024 * 1024) break;
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    }
  }

  /// 优先请求 `token-receipt` 插件的多引擎精细额度接口；若关闭插件或节点未安装则自动退回 `/api/usage`。
  Future<DetailedQuotaOverview> fetchDetailedQuota({
    bool forceRefresh = false,
    bool usePlugin = true,
  }) async {
    if (usePlugin) {
      try {
        final data = await _requestJson(
          forceRefresh ? 'POST' : 'GET',
          forceRefresh
              ? '/api/plugin-api/token-receipt/quota/refresh'
              : '/api/plugin-api/token-receipt/quota',
          customTimeout: const Duration(seconds: 25),
        );
        return DetailedQuotaOverview.fromJson(data, fromPlugin: true);
      } on SwarmApiException catch (e) {
        if (e.statusCode != 404) rethrow;
      }
    }
    final fallback = await _requestJson(
      forceRefresh ? 'POST' : 'GET',
      forceRefresh ? '/api/usage/refresh' : '/api/usage',
      customTimeout: const Duration(seconds: 25),
    );
    return DetailedQuotaOverview.fromJson(fallback, fromPlugin: false);
  }

  // ── 节点插件管理（/api/plugins/*） ──

  List<PluginRecord> _parsePluginList(Map<String, dynamic> data) {
    final raw = data['plugins'];
    final out = <PluginRecord>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          out.add(
            PluginRecord.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }
    return out;
  }

  /// 获取电脑节点上已安装的 Swarmunity 插件列表。
  Future<List<PluginRecord>> fetchPlugins() async {
    final data = await _requestJson('GET', '/api/plugins');
    return _parsePluginList(data);
  }

  /// 远程启停电脑节点上的指定插件。
  Future<List<PluginRecord>> toggleNodePlugin(
    String pluginId, {
    required bool enabled,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/plugins/${Uri.encodeComponent(pluginId)}/toggle',
      body: <String, dynamic>{'enabled': enabled},
    );
    return _parsePluginList(data);
  }

  /// 触发电脑节点热重载插件列表。
  Future<List<PluginRecord>> reloadNodePlugins() async {
    final data = await _requestJson('POST', '/api/plugins/reload');
    return _parsePluginList(data);
  }

  /// 将 `.swarmplugin.zip` 原始字节上传到电脑节点并立即热安装/覆盖升级。
  Future<List<PluginRecord>> importNodePluginZip(Uint8List zipBytes) async {
    final data = await _requestRawUpload(
      path: '/api/plugins/import',
      bytes: zipBytes,
      mimeType: 'application/zip',
    );
    return _parsePluginList(data);
  }

  /// 远程卸载电脑节点上的指定插件（立即生效，不重启 3722）。
  Future<List<PluginRecord>> uninstallNodePlugin(String pluginId) async {
    final data = await _requestJson(
      'DELETE',
      '/api/plugins/${Uri.encodeComponent(pluginId)}',
    );
    return _parsePluginList(data);
  }

  /// 拉取 `token-receipt` 插件生成的 Token 小票明细。
  Future<TokenReceiptData> fetchTokenReceipt({
    String range = 'today',
    String engine = 'all',
    bool force = false,
  }) async {
    final qs = <String>[
      'range=${Uri.encodeQueryComponent(range)}',
      'engine=${Uri.encodeQueryComponent(engine)}',
      if (force) 'force=1',
    ].join('&');
    final data = await _requestJson(
      'GET',
      '/api/plugin-api/token-receipt/receipt?$qs',
      customTimeout: const Duration(seconds: 30),
    );
    return TokenReceiptData.fromJson(data);
  }

  /// 查看节点本机文件/目录元信息（对齐 Web ResultViewerModal 的 `/api/media/inspect`）。
  Future<Map<String, dynamic>> inspectMedia(String path) async {
    final encoded = Uri.encodeQueryComponent(path);
    return _requestJson(
      'GET',
      '/api/media/inspect?path=$encoded',
      customTimeout: const Duration(seconds: 25),
    );
  }

  /// 生成 `/api/media/raw` 访问地址（自动适配中继子路径）。
  String mediaRawUrl(String path, {bool download = false}) {
    final encoded = Uri.encodeQueryComponent(path);
    return resolveUrl(
      '/api/media/raw?path=$encoded${download ? '&download=1' : ''}',
    );
  }

  /// 生成 `/api/media/render` 渲染地址（适配 EXR/HDR 及缩略图）。
  String mediaRenderUrl(
    String path, {
    int maxDim = 1600,
    String tm = 'none',
  }) {
    final encoded = Uri.encodeQueryComponent(path);
    return resolveUrl(
      '/api/media/render?path=$encoded&max_dim=$maxDim&tm=${Uri.encodeQueryComponent(tm)}',
    );
  }

  /// 拉取文本文件内容（带中继 Cookie 与 401 自动续期，最多截断至 220 KB 避免移动端卡顿）。
  Future<String> fetchMediaText(
    String path, {
    int maxChars = 220000,
    bool allowRetryAuth = true,
  }) async {
    final uri = Uri.parse(mediaRawUrl(path));
    final client = _getClient();
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      if (cookieHeader.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, cookieHeader);
      }
      final res = await req.close().timeout(const Duration(seconds: 25));
      if (res.statusCode == 401 && allowRetryAuth && node.requiresAuth) {
        await res.drain<void>().catchError((_) {});
        final ok = await reloginRelay();
        if (ok) {
          return await fetchMediaText(
            path,
            maxChars: maxChars,
            allowRetryAuth: false,
          );
        }
        throw const SwarmApiException('登录已失效，请重新连接节点', statusCode: 401);
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw SwarmApiException(
          '无法读取文件内容（HTTP ${res.statusCode}）',
          statusCode: res.statusCode,
        );
      }
      final bytesBuilder = BytesBuilder(copy: false);
      const maxBytes = 512 * 1024;
      await for (final chunk in res) {
        if (bytesBuilder.length + chunk.length >= maxBytes) {
          final remain = maxBytes - bytesBuilder.length;
          if (remain > 0) {
            bytesBuilder.add(chunk.sublist(0, remain));
          }
          break;
        }
        bytesBuilder.add(chunk);
      }
      final text = utf8.decode(bytesBuilder.takeBytes(), allowMalformed: true);
      if (text.length > maxChars) {
        return '${text.substring(0, maxChars)}\n\n…（文件较大，已截断预览；可点击右上角下载完整文件）';
      }
      return text;
    } on SwarmApiException {
      rethrow;
    } on TimeoutException {
      throw const SwarmApiException('读取文件超时，请重试');
    } on SocketException catch (e) {
      resetConnections();
      throw SwarmApiException('无法连接到节点（${e.message}）');
    }
  }

  Future<SessionMessagesPageData> fetchMessages(
    String workId, {
    int limit = 80,
  }) async {
    final q = limit > 0 ? '?limit=$limit' : '';
    final data = await _requestJson(
      'GET',
      '/api/managed/${Uri.encodeComponent(workId)}/messages$q',
    );
    return SessionMessagesPageData.fromJson(data);
  }

  Future<void> sendManagedMessage(
    String workId, {
    required String prompt,
    List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
    List<Map<String, dynamic>> files = const <Map<String, dynamic>>[],
    String? ideaId,
  }) async {
    await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/send',
      body: <String, dynamic>{
        'prompt': prompt,
        if (images.isNotEmpty) 'images': images,
        if (files.isNotEmpty) 'files': files,
        if (ideaId != null && ideaId.isNotEmpty) 'idea_id': ideaId,
      },
      customTimeout: const Duration(seconds: 35),
    );
  }

  Future<Map<String, dynamic>> uploadGeneralFile({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    final path =
        '/api/uploads/file?filename=${Uri.encodeQueryComponent(fileName)}';
    final data = await _requestRawUpload(
      path: path,
      bytes: bytes,
      mimeType: mimeType,
    );
    final file = data['file'];
    if (file is Map) {
      return file.map((k, v) => MapEntry(k.toString(), v));
    }
    throw const SwarmApiException('服务端未返回附件信息');
  }

  Future<void> wakeSession(String workId) async {
    await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/wake',
      customTimeout: const Duration(seconds: 30),
    );
  }

  Future<void> hibernateSession(String workId) async {
    await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/hibernate',
    );
  }

  Future<void> cancelSession(String workId) async {
    await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/cancel',
    );
  }

  Future<void> resolvePermission(
    String workId, {
    required String permId,
    required String optionId,
  }) async {
    await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/permission',
      body: <String, dynamic>{
        'perm_id': permId,
        'option_id': optionId,
      },
    );
  }

  Future<void> deleteSession(String workId) async {
    await _requestJson(
      'DELETE',
      '/api/managed/${Uri.encodeComponent(workId)}',
    );
  }

  Future<void> patchSessionMemory(
    String workId, {
    String? title,
    String? project,
    String? priority,
    String? model,
    String? mode,
    String? reasoningEffort,
    bool? autoApprove,
    String? userStage,
    String? recapOneLine,
    String? currentStatusNote,
    String? suggestedNext,
  }) async {
    final body = <String, dynamic>{};
    if (title != null) body['title'] = title;
    if (project != null) body['project'] = project;
    if (priority != null) body['priority'] = priority;
    if (model != null) body['model'] = model;
    if (mode != null) body['mode'] = mode;
    if (reasoningEffort != null) body['reasoning_effort'] = reasoningEffort;
    if (autoApprove != null) body['auto_approve'] = autoApprove;
    if (userStage != null) body['user_stage'] = userStage;
    if (recapOneLine != null) body['recap_one_line'] = recapOneLine;
    if (currentStatusNote != null) {
      body['current_status_note'] = currentStatusNote;
    }
    if (suggestedNext != null) body['suggested_next'] = suggestedNext;
    if (body.isEmpty) return;
    await _requestJson(
      'PATCH',
      '/api/managed/${Uri.encodeComponent(workId)}/memory',
      body: body,
    );
  }

  Future<void> patchSessionIdeaStatus(
    String workId,
    String ideaId, {
    required String status,
  }) async {
    await _requestJson(
      'PATCH',
      '/api/managed/${Uri.encodeComponent(workId)}/ideas/${Uri.encodeComponent(ideaId)}',
      body: <String, dynamic>{'status': status},
    );
  }

  Future<void> addSessionIdea(
    String workId, {
    required String text,
    String status = 'draft',
  }) async {
    await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/ideas',
      body: <String, dynamic>{
        'text': text,
        'status': status,
      },
    );
  }

  Future<void> deleteSessionIdea(String workId, String ideaId) async {
    await _requestJson(
      'DELETE',
      '/api/managed/${Uri.encodeComponent(workId)}/ideas/${Uri.encodeComponent(ideaId)}',
    );
  }

  Future<List<DiscoveredSessionItem>> discoverSessions({
    String engine = 'all',
    int limit = 40,
  }) async {
    final data = await _requestJson(
      'GET',
      '/api/discover/sessions?engine=${Uri.encodeQueryComponent(engine)}&limit=$limit',
    );
    final raw = data['sessions'];
    final list = <DiscoveredSessionItem>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          list.add(
            DiscoveredSessionItem.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }
    return list;
  }

  Future<String> adoptSession(DiscoveredSessionItem session) async {
    final data = await _requestJson(
      'POST',
      '/api/managed/adopt',
      body: <String, dynamic>{
        'session_id': session.sessionId,
        'engine': session.engine,
        'cwd': session.cwd,
        'title': session.title,
        'project': session.project,
        'mode': 'auto',
        'auto_approve': true,
      },
      customTimeout: const Duration(seconds: 35),
    );
    return (data['work_id'] as String?) ?? '';
  }

  Future<String> transcribeAudio({
    required Uint8List bytes,
    String fileName = 'speech.m4a',
    String mimeType = 'audio/mp4',
  }) async {
    final path =
        '/api/voice/stt?filename=${Uri.encodeQueryComponent(fileName)}';
    final data = await _requestRawUpload(
      path: path,
      bytes: bytes,
      mimeType: mimeType,
    );
    return (data['text'] as String?)?.trim() ?? '';
  }

  Future<UsageOverview> fetchUsage({bool forceRefresh = false}) async {
    final data = forceRefresh
        ? await _requestJson(
            'POST',
            '/api/usage/refresh',
            customTimeout: const Duration(seconds: 30),
          )
        : await _requestJson(
            'GET',
            '/api/usage',
            customTimeout: const Duration(seconds: 25),
          );
    return UsageOverview.fromJson(data);
  }

  Future<A2AStateOverview> fetchA2AState({bool slim = false}) async {
    final path = slim ? '/api/a2a/state?slim=1' : '/api/a2a/state';
    final data = await _requestJson('GET', path);
    return A2AStateOverview.fromJson(data);
  }

  /// 轻量拉取站内信未读计数与最近入站摘要（用于前台 15 秒角标轮询，支持 ETag 304 零字节跳过）。
  Future<A2ASummaryOverview> fetchA2ASummary() async {
    final data = await _requestJson(
      'GET',
      '/api/a2a/state?summary_only=1',
      customTimeout: const Duration(seconds: 10),
    );
    return A2ASummaryOverview.fromJson(data);
  }

  Future<A2ASummaryOverview?> fetchA2ASummaryConditional({
    bool force = false,
  }) async {
    final data = await _requestJsonConditional(
      '/api/a2a/state?summary_only=1',
      customTimeout: const Duration(seconds: 10),
      force: force,
    );
    if (data == null) return null;
    return A2ASummaryOverview.fromJson(data);
  }

  Future<A2AThreadItem> fetchA2AThread(
    String threadId, {
    int limit = 60,
  }) async {
    final data = await _requestJson(
      'GET',
      '/api/a2a/threads/${Uri.encodeComponent(threadId)}?limit=$limit',
    );
    return A2AThreadItem.fromJson(data);
  }

  Future<void> syncA2A() async {
    await _requestJson('POST', '/api/a2a/sync');
    _etagCache.remove('/api/a2a/state?summary_only=1');
  }

  Future<void> markA2AThreadRead(String threadId) async {
    await _requestJson(
      'POST',
      '/api/a2a/threads/${Uri.encodeComponent(threadId)}/read',
    );
    _etagCache.remove('/api/a2a/state?summary_only=1');
  }

  Future<A2AAttachmentItem> stageA2AAttachment({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    final data = await _requestRawUpload(
      path:
          '/api/a2a/attachments/stage?name=${Uri.encodeQueryComponent(fileName)}',
      bytes: bytes,
      mimeType: mimeType,
    );
    final raw = data['attachment'];
    if (raw is Map) {
      return A2AAttachmentItem.fromJson(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    throw const SwarmApiException('服务端未返回站内信附件信息');
  }

  Future<void> sendA2AMessage({
    required String to,
    required String body,
    String summary = '',
    String kind = 'reply',
    String? threadId,
    String? replyTo,
    bool expectReply = true,
    List<String> attachments = const <String>[],
  }) async {
    await _requestJson(
      'POST',
      '/api/a2a/send',
      body: <String, dynamic>{
        'to': to.trim(),
        'summary': summary.trim().isNotEmpty
            ? summary.trim()
            : body.trim().split('\n').first,
        'body': body.trim(),
        'kind': kind,
        if (threadId != null && threadId.isNotEmpty) 'thread_id': threadId,
        if (replyTo != null && replyTo.isNotEmpty) 'reply_to': replyTo,
        'expect_reply': expectReply,
        if (attachments.isNotEmpty) 'attachments': attachments,
        'source': 'user',
      },
    );
    _etagCache.remove('/api/a2a/state?summary_only=1');
  }

  /// 指挥常驻助理按自然语言指令代写并发送站内信。
  Future<void> instructA2AMail({
    required String to,
    required String instruction,
    String kind = 'request',
    String? threadId,
    String? replyTo,
    bool expectReply = true,
    List<String> attachments = const <String>[],
  }) async {
    await _requestJson(
      'POST',
      '/api/a2a/instruct',
      body: <String, dynamic>{
        'to': to.trim(),
        'instruction': instruction.trim(),
        'kind': kind,
        if (threadId != null && threadId.isNotEmpty) 'thread_id': threadId,
        if (replyTo != null && replyTo.isNotEmpty) 'reply_to': replyTo,
        'expect_reply': expectReply,
        if (attachments.isNotEmpty) 'attachments': attachments,
      },
      customTimeout: const Duration(seconds: 25),
    );
  }

  /// 将收到的站内信一键转交给常驻助理处理。
  Future<void> handoffA2AMessage({
    required String msgId,
    String instruction = '',
  }) async {
    await _requestJson(
      'POST',
      '/api/a2a/handoff',
      body: <String, dynamic>{
        'msg_id': msgId,
        'instruction': instruction.trim(),
      },
      customTimeout: const Duration(seconds: 25),
    );
  }

  Future<void> deleteA2AThread(String threadId) async {
    await _requestJson(
      'DELETE',
      '/api/a2a/threads/${Uri.encodeComponent(threadId)}',
    );
    _etagCache.remove('/api/a2a/state?summary_only=1');
  }

  Future<void> deleteA2AMessage(String msgId) async {
    await _requestJson(
      'DELETE',
      '/api/a2a/messages/${Uri.encodeComponent(msgId)}',
    );
    _etagCache.remove('/api/a2a/state?summary_only=1');
  }

  Future<A2AContactItem?> createA2AContact({
    required String address,
    String alias = '',
    String note = '',
    String replyMode = 'notify',
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/a2a/contacts',
      body: <String, dynamic>{
        'address': address.trim(),
        'alias': alias.trim(),
        'note': note.trim(),
        'reply_mode': replyMode,
      },
    );
    final raw = data['contact'];
    if (raw is Map) {
      return A2AContactItem.fromJson(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  Future<A2AContactItem?> updateA2AContact(
    String contactKey, {
    String? alias,
    String? note,
    String? replyMode,
    String? allowRule,
  }) async {
    final data = await _requestJson(
      'PATCH',
      '/api/a2a/contacts/${Uri.encodeComponent(contactKey)}',
      body: <String, dynamic>{
        if (alias != null) 'alias': alias.trim(),
        if (note != null) 'note': note.trim(),
        'reply_mode': ?replyMode,
        'allow_rule': ?allowRule,
      },
    );
    final raw = data['contact'];
    if (raw is Map) {
      return A2AContactItem.fromJson(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  Future<void> deleteA2AContact(String contactKey) async {
    await _requestJson(
      'DELETE',
      '/api/a2a/contacts/${Uri.encodeComponent(contactKey)}',
    );
  }

  Future<void> acceptA2AContactCard(String contactKey) async {
    await _requestJson(
      'POST',
      '/api/a2a/contacts/${Uri.encodeComponent(contactKey)}/accept-card',
    );
  }

  Future<void> dismissA2AContactCard(String contactKey) async {
    await _requestJson(
      'POST',
      '/api/a2a/contacts/${Uri.encodeComponent(contactKey)}/dismiss-card',
    );
  }

  Future<String> createManagedSession({
    required String engine,
    required String cwd,
    String title = '',
    String project = '',
    String? model,
    String mode = 'auto',
    String? reasoningEffort,
    String? prompt,
    bool autoApprove = true,
  }) async {
    final cleanModel = model?.trim() ?? '';
    final cleanEffort = reasoningEffort?.trim() ?? '';
    final cleanPrompt = prompt?.trim() ?? '';
    final cleanTitle = title.trim().isNotEmpty
        ? title.trim()
        : (cleanPrompt.isNotEmpty
            ? cleanPrompt.split(RegExp(r'\r?\n')).first.trim()
            : '');
    final truncatedTitle =
        cleanTitle.length > 24 ? cleanTitle.substring(0, 24) : cleanTitle;
    final data = await _requestJson(
      'POST',
      '/api/managed/new',
      body: <String, dynamic>{
        'engine': engine,
        'cwd': cwd,
        'title': truncatedTitle,
        'project': project,
        'model': cleanModel.isNotEmpty ? cleanModel : null,
        'mode': mode.trim().isNotEmpty ? mode.trim() : 'auto',
        'reasoning_effort':
            engine == 'codex' && cleanEffort.isNotEmpty ? cleanEffort : null,
        'auto_approve': autoApprove,
        if (cleanPrompt.isNotEmpty) 'prompt': cleanPrompt,
      },
      customTimeout: const Duration(seconds: 35),
    );
    return (data['work_id'] as String?) ?? '';
  }

  Future<List<String>> listRecentDirs({String path = ''}) async {
    try {
      final q = path.isNotEmpty ? '?path=${Uri.encodeQueryComponent(path)}' : '';
      final data = await _requestJson('GET', '/api/fs/dirs$q');
      final dirs = <String>[];
      final current = (data['current'] as String?)?.trim() ?? '';
      if (current.isNotEmpty) dirs.add(current);
      final rawEntries = data['dirs'] ?? data['entries'];
      if (rawEntries is List) {
        for (final item in rawEntries) {
          if (item is String && item.trim().isNotEmpty) {
            dirs.add(item.trim());
          } else if (item is Map) {
            final p = (item['path'] as String?)?.trim() ?? '';
            if (p.isNotEmpty) dirs.add(p);
          }
        }
      }
      return dirs.toSet().toList();
    } catch (_) {
      return const <String>[];
    }
  }

  Future<AssistantState> fetchAssistantState() async {
    final data = await _requestJson('GET', '/api/chat');
    return AssistantState.fromJson(data);
  }

  /// 支持 ETag 304 零字节跳过与 `stream_only=1` 流式轻拉取的助理轮询接口。
  /// 返回 `null` 表示服务端返回 `304 Not Modified`，内容无任何变化。
  Future<AssistantState?> fetchAssistantStateConditional({
    bool streamOnly = false,
    bool force = false,
  }) async {
    final path = streamOnly ? '/api/chat?stream_only=1' : '/api/chat';
    final data = await _requestJsonConditional(path, force: force);
    if (data == null) return null;
    return AssistantState.fromJson(data);
  }

  /// 提交或取消常驻助理的交互式提问卡片（`ask_question`）。
  Future<AssistantState> answerAssistantQuestion({
    required String text,
    Map<String, List<String>> answers = const <String, List<String>>{},
    String? messageId,
    bool cancel = false,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/chat/ask-answer',
      body: <String, dynamic>{
        'text': text,
        'answers': answers,
        if (messageId != null && messageId.isNotEmpty) 'message_id': messageId,
        'cancel': cancel,
      },
      customTimeout: const Duration(seconds: 25),
    );
    _etagCache.remove('/api/chat');
    _etagCache.remove('/api/chat?stream_only=1');
    return AssistantState.fromJson(data);
  }

  /// 移出助理排队消息。
  Future<AssistantState> removeAssistantQueuedMessage(String queueId) async {
    final data = await _requestJson(
      'DELETE',
      '/api/chat/queue/${Uri.encodeComponent(queueId)}',
    );
    _etagCache.remove('/api/chat');
    _etagCache.remove('/api/chat?stream_only=1');
    return AssistantState.fromJson(data);
  }

  /// 将排队消息立即插话进助理当前轮次。
  Future<AssistantState> steerAssistantQueuedMessage(String queueId) async {
    final data = await _requestJson(
      'POST',
      '/api/chat/queue/${Uri.encodeComponent(queueId)}/steer',
    );
    _etagCache.remove('/api/chat');
    _etagCache.remove('/api/chat?stream_only=1');
    return AssistantState.fromJson(data);
  }

  /// 一键压缩瘦身常驻助理上下文（下轮自动用摘要锚点续聊）。
  Future<AssistantState> slimAssistantContext() async {
    final data = await _requestJson(
      'POST',
      '/api/chat/slim',
      customTimeout: const Duration(seconds: 25),
    );
    _etagCache.remove('/api/chat');
    _etagCache.remove('/api/chat?stream_only=1');
    return AssistantState.fromJson(data);
  }

  Future<AssistantState> sendAssistantMessage({
    required String message,
    List<Map<String, dynamic>> attachments = const <Map<String, dynamic>>[],
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/chat',
      body: <String, dynamic>{
        'message': message,
        'attachments': attachments,
      },
      customTimeout: const Duration(seconds: 35),
    );
    return AssistantState.fromJson(data);
  }

  Future<void> cancelAssistant() async {
    await _requestJson('POST', '/api/chat/cancel');
  }

  Future<void> clearAssistant() async {
    await _requestJson('DELETE', '/api/chat');
  }

  Future<void> runBriefing() async {
    await _requestJson(
      'POST',
      '/api/briefing',
      body: const <String, dynamic>{},
      customTimeout: const Duration(seconds: 35),
    );
  }

  Future<void> patchAssistantEngine(String engine) async {
    await _requestJson(
      'PATCH',
      '/api/chat/config',
      body: <String, dynamic>{'engine': engine},
    );
  }

  Future<RadarOverview> fetchRadar() async {
    final data = await _requestJson('GET', '/api/radar');
    return RadarOverview.fromJson(data);
  }

  Future<void> triggerRadarScan() async {
    await _requestJson(
      'POST',
      '/api/radar/scan',
      body: const <String, dynamic>{},
    );
  }

  Future<void> cancelRadarScan() async {
    await _requestJson('POST', '/api/radar/cancel');
  }

  Future<void> dismissRadarItem(String itemId) async {
    await _requestJson(
      'PATCH',
      '/api/radar/items/${Uri.encodeComponent(itemId)}',
      body: const <String, dynamic>{'status': 'dismissed'},
    );
  }

  Future<void> deleteRadarItem(String itemId) async {
    await _requestJson(
      'DELETE',
      '/api/radar/items/${Uri.encodeComponent(itemId)}',
    );
  }

  Future<Map<String, SessionPrediction>> fetchPredictions() async {
    try {
      final data = await _requestJson('GET', '/api/style/predictions');
      return _parsePredictionsMap(data['predictions']);
    } catch (_) {
      return const <String, SessionPrediction>{};
    }
  }

  Map<String, SessionPrediction> _parsePredictionsMap(dynamic raw) {
    final map = <String, SessionPrediction>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v is Map) {
          map[k.toString()] = SessionPrediction.fromJson(
            v.map((ek, ev) => MapEntry(ek.toString(), ev)),
          );
        }
      });
    }
    return map;
  }

  Future<Map<String, SessionPrediction>> refreshPrediction(
    String workId,
  ) async {
    final data = await _requestJson(
      'POST',
      '/api/style/predict/${Uri.encodeComponent(workId)}',
      body: const <String, dynamic>{},
      customTimeout: const Duration(seconds: 35),
    );
    return _parsePredictionsMap(data['predictions']);
  }

  Future<Map<String, SessionPrediction>> submitStyleFeedback(
    String workId, {
    required String outcome,
    String? chosenText,
    String? actualUserText,
    String? title,
    String? project,
  }) async {
    final body = <String, dynamic>{
      'work_id': workId,
      'outcome': outcome,
      'chosen_text': ?chosenText,
      'actual_user_text': ?actualUserText,
      if (title != null && title.isNotEmpty) 'title': title,
      if (project != null && project.isNotEmpty) 'project': project,
    };
    final data = await _requestJson(
      'POST',
      '/api/style/feedback',
      body: body,
    );
    final preds = data['predictions'];
    if (preds is Map && preds['predictions'] is Map) {
      return _parsePredictionsMap(preds['predictions']);
    }
    return _parsePredictionsMap(preds);
  }

  Future<StyleMirrorState> fetchStyleMirror() async {
    final data = await _requestJson('GET', '/api/style');
    return StyleMirrorState.fromJson(data);
  }

  Future<PaginatedStyleReviews> fetchStyleReviews({
    int limit = 25,
    int offset = 0,
  }) async {
    final data = await _requestJson(
      'GET',
      '/api/style/reviews?limit=$limit&offset=$offset',
    );
    return PaginatedStyleReviews.fromJson(data);
  }

  Future<PaginatedStyleFeedback> fetchStyleFeedback({
    String outcome = '',
    String query = '',
    int limit = 40,
    int offset = 0,
  }) async {
    final qs = <String>[
      'outcome=${Uri.encodeQueryComponent(outcome)}',
      'q=${Uri.encodeQueryComponent(query.trim())}',
      'limit=$limit',
      'offset=$offset',
    ].join('&');
    final data = await _requestJson('GET', '/api/style/feedback?$qs');
    return PaginatedStyleFeedback.fromJson(data);
  }

  Future<StyleMirrorState> triggerStyleLearn({bool forceFull = false}) async {
    final data = await _requestJson(
      'POST',
      '/api/style/learn',
      body: <String, dynamic>{'force_full': forceFull},
    );
    return StyleMirrorState.fromJson(data);
  }

  Future<StyleMirrorState> triggerStyleRollup() async {
    final data = await _requestJson(
      'POST',
      '/api/style/rollup',
      body: const <String, dynamic>{},
    );
    return StyleMirrorState.fromJson(data);
  }

  Future<StyleMirrorState> saveStyleSummary({
    String? text,
    bool? locked,
  }) async {
    final body = <String, dynamic>{
      'text': ?text,
      'locked': ?locked,
    };
    final data = await _requestJson(
      'PATCH',
      '/api/style/summary',
      body: body,
    );
    return StyleMirrorState.fromJson(data);
  }

  Future<StyleMirrorState> saveStyleConfig({
    bool? autoPredict,
    bool? autoLearn,
    int? learnIntervalHours,
    String? predictModel,
  }) async {
    final body = <String, dynamic>{
      'auto_predict': ?autoPredict,
      'auto_learn': ?autoLearn,
      'learn_interval_hours': ?learnIntervalHours,
      'predict_model': ?predictModel,
    };
    final data = await _requestJson(
      'PATCH',
      '/api/style/config',
      body: body,
    );
    return StyleMirrorState.fromJson(data);
  }

  Future<StyleMirrorState?> addStyleRule({
    required String category,
    required String trigger,
    required String pattern,
    bool locked = true,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/style/rules',
      body: <String, dynamic>{
        'category': category,
        'trigger': trigger,
        'pattern': pattern,
        'locked': locked,
      },
    );
    final style = data['style'];
    if (style is Map) {
      return StyleMirrorState.fromJson(
        style.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  Future<StyleMirrorState?> updateStyleRule(
    String ruleId, {
    bool? locked,
    String? category,
    String? trigger,
    String? pattern,
  }) async {
    final body = <String, dynamic>{
      'locked': ?locked,
      'category': ?category,
      'trigger': ?trigger,
      'pattern': ?pattern,
    };
    final data = await _requestJson(
      'PATCH',
      '/api/style/rules/${Uri.encodeComponent(ruleId)}',
      body: body,
    );
    final style = data['style'];
    if (style is Map) {
      return StyleMirrorState.fromJson(
        style.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  Future<StyleMirrorState?> restoreStyleRule(String ruleId) async {
    final data = await _requestJson(
      'POST',
      '/api/style/rules/${Uri.encodeComponent(ruleId)}/restore',
      body: const <String, dynamic>{},
    );
    final style = data['style'];
    if (style is Map) {
      return StyleMirrorState.fromJson(
        style.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  Future<StyleMirrorState?> deleteStyleRule(String ruleId) async {
    final data = await _requestJson(
      'DELETE',
      '/api/style/rules/${Uri.encodeComponent(ruleId)}',
    );
    final style = data['style'];
    if (style is Map) {
      return StyleMirrorState.fromJson(
        style.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  Future<StyleMirrorState?> deleteStyleExemplar(String exId) async {
    final data = await _requestJson(
      'DELETE',
      '/api/style/exemplars/${Uri.encodeComponent(exId)}',
    );
    final style = data['style'];
    if (style is Map) {
      return StyleMirrorState.fromJson(
        style.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return null;
  }

  // ── 助理语音通话专线（/api/voice/*） ──

  Future<VoiceConfig> fetchVoiceConfig() async {
    final data = await _requestJson('GET', '/api/voice/config');
    return VoiceConfig.fromJson(data);
  }

  Future<VoiceConfig> patchVoiceConfig(Map<String, dynamic> patch) async {
    final data = await _requestJson(
      'PATCH',
      '/api/voice/config',
      body: patch,
    );
    return VoiceConfig.fromJson(data);
  }

  Future<void> warmVoiceSession() async {
    try {
      await _requestJson(
        'POST',
        '/api/voice/warm',
        customTimeout: const Duration(seconds: 25),
      );
    } catch (_) {}
  }

  Future<VoiceLiveState> fetchVoiceState() async {
    final data = await _requestJson(
      'GET',
      '/api/voice/state',
      customTimeout: const Duration(seconds: 12),
    );
    return VoiceLiveState.fromJson(data);
  }

  Future<VoiceLiveState> cancelVoiceTurn() async {
    final data = await _requestJson('POST', '/api/voice/cancel');
    return VoiceLiveState.fromJson(data);
  }

  Future<Map<String, dynamic>> endVoiceCall() async {
    return _requestJson(
      'POST',
      '/api/voice/end',
      customTimeout: const Duration(seconds: 25),
    );
  }

  Future<VoiceLiveState> sendVoiceTurnAudio(
    Uint8List wavBytes, {
    String fileName = 'speech.wav',
  }) async {
    final data = await _requestRawUpload(
      path: '/api/voice/turn?filename=${Uri.encodeQueryComponent(fileName)}',
      bytes: wavBytes,
      mimeType: 'audio/wav',
    );
    return VoiceLiveState.fromJson(data);
  }

  Future<VoiceLiveState> sendVoiceTurnText(String text) async {
    final data = await _requestJson(
      'POST',
      '/api/voice/turn',
      body: <String, dynamic>{'text': text},
    );
    return VoiceLiveState.fromJson(data);
  }

  Future<Uint8List> synthesizeVoiceTts({
    required String text,
    String? voice,
    String? rate,
    String? pitch,
    bool allowRetryAuth = true,
  }) async {
    final uri = Uri.parse(resolveUrl('/api/voice/tts'));
    const ttsTimeout = Duration(seconds: 25);
    final client = _getClient();
    try {
      final request = await client.postUrl(uri).timeout(ttsTimeout);
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'audio/mpeg, */*');
      if (cookieHeader.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, cookieHeader);
      }
      final body = <String, dynamic>{
        'text': text,
        if (voice != null && voice.trim().isNotEmpty) 'voice': voice.trim(),
        if (rate != null && rate.trim().isNotEmpty) 'rate': rate.trim(),
        if (pitch != null && pitch.trim().isNotEmpty) 'pitch': pitch.trim(),
      };
      request.add(utf8.encode(jsonEncode(body)));

      final response = await request.close().timeout(ttsTimeout);
      final chunks = BytesBuilder(copy: false);
      await for (final part in response.timeout(ttsTimeout)) {
        chunks.add(part);
      }
      final rawBytes = chunks.takeBytes();

      if (response.statusCode == 401 && allowRetryAuth && node.requiresAuth) {
        final refreshed = await reloginRelay();
        if (refreshed) {
          return await synthesizeVoiceTts(
            text: text,
            voice: voice,
            rate: rate,
            pitch: pitch,
            allowRetryAuth: false,
          );
        }
        throw const SwarmApiException('登录已失效，语音合成失败', statusCode: 401);
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        var detail = '语音合成失败（HTTP ${response.statusCode}）';
        try {
          final decoded = jsonDecode(utf8.decode(rawBytes));
          if (decoded is Map && decoded['detail'] != null) {
            final msg = decoded['detail'].toString().trim();
            if (msg.isNotEmpty) detail = msg;
          }
        } catch (_) {}
        throw SwarmApiException(detail, statusCode: response.statusCode);
      }
      return rawBytes;
    } on SwarmApiException {
      rethrow;
    } on TimeoutException {
      throw const SwarmApiException('语音合成超时，请检查网络连接');
    } on SocketException catch (e) {
      resetConnections();
      throw SwarmApiException('语音合成中断（${e.message}）');
    }
  }

  Future<Map<String, dynamic>> uploadAssistantMedia({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    final path =
        '/api/chat/upload?filename=${Uri.encodeQueryComponent(fileName)}';
    final data = await _requestRawUpload(
      path: path,
      bytes: bytes,
      mimeType: mimeType,
    );
    final att = data['attachment'];
    if (att is Map) {
      return att.map((k, v) => MapEntry(k.toString(), v));
    }
    throw const SwarmApiException('服务端未返回附件信息');
  }

  // ── v1.17.0 新增：多引擎设置 & OpenCode 自定义接口商 ────────────────────

  Future<EngineSettingsOverview> fetchEngineSettings({
    bool probe = false,
  }) async {
    final q = probe ? '?probe=1' : '';
    final data = await _requestJson(
      'GET',
      '/api/engines/settings$q',
      customTimeout: const Duration(seconds: 25),
    );
    return EngineSettingsOverview.fromJson(data);
  }

  Future<EngineSettingsOverview> patchEngineSettings(
    Map<String, dynamic> enginesPatch,
  ) async {
    final data = await _requestJson(
      'PATCH',
      '/api/engines/settings',
      body: <String, dynamic>{'engines': enginesPatch},
      customTimeout: const Duration(seconds: 25),
    );
    return EngineSettingsOverview.fromJson(data);
  }

  Future<Map<String, dynamic>> dispatchEngineInstallAssist(
    String engineId,
  ) async {
    return _requestJson(
      'POST',
      '/api/engines/install-assist',
      body: <String, dynamic>{
        'engine_id': engineId.trim().toLowerCase(),
        'lang': 'zh',
        'confirm': true,
      },
    );
  }

  Future<OpenCodeProvidersOverview> fetchOpenCodeProviders() async {
    final data = await _requestJson('GET', '/api/engines/opencode/providers');
    return OpenCodeProvidersOverview.fromJson(data);
  }

  Future<Map<String, dynamic>> upsertOpenCodeProvider(
    Map<String, dynamic> payload,
  ) async {
    return _requestJson(
      'POST',
      '/api/engines/opencode/providers',
      body: payload,
      customTimeout: const Duration(seconds: 30),
    );
  }

  Future<Map<String, dynamic>> patchOpenCodeProvider(
    String providerId,
    Map<String, dynamic> patch,
  ) async {
    return _requestJson(
      'PATCH',
      '/api/engines/opencode/providers/${Uri.encodeComponent(providerId)}',
      body: patch,
      customTimeout: const Duration(seconds: 30),
    );
  }

  Future<Map<String, dynamic>> deleteOpenCodeProvider(
    String providerId,
  ) async {
    return _requestJson(
      'DELETE',
      '/api/engines/opencode/providers/${Uri.encodeComponent(providerId)}',
      customTimeout: const Duration(seconds: 25),
    );
  }

  Future<OpenCodeProviderTestResult> testOpenCodeProvider(
    Map<String, dynamic> payload,
  ) async {
    final data = await _requestJson(
      'POST',
      '/api/engines/opencode/providers/test',
      body: payload,
      customTimeout: const Duration(seconds: 25),
    );
    return OpenCodeProviderTestResult.fromJson(data);
  }

  Future<Map<String, dynamic>> reloadOpenCodeProviders() async {
    return _requestJson(
      'POST',
      '/api/engines/opencode/providers/reload',
      body: const <String, dynamic>{},
      customTimeout: const Duration(seconds: 30),
    );
  }

  // ── v1.17.0 新增：会话进阶控制（Fork / Handoff / Rollback / Steer / Goal）──

  Future<String> forkManagedSession({
    required String sessionId,
    required String engine,
    String cwd = '',
    String title = '',
    String project = '',
    String mode = 'auto',
    bool autoApprove = true,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/managed/fork',
      body: <String, dynamic>{
        'session_id': sessionId,
        'engine': engine,
        if (cwd.isNotEmpty) 'cwd': cwd,
        if (title.isNotEmpty) 'title': title,
        if (project.isNotEmpty) 'project': project,
        'mode': mode,
        'auto_approve': autoApprove,
      },
      customTimeout: const Duration(seconds: 30),
    );
    return (data['work_id'] as String?)?.trim() ?? '';
  }

  Future<HandoffJobState> startManagedHandoff({
    required String workId,
    String nextFocus = '',
    String newTitle = '',
    bool hibernateOld = true,
    String targetEngine = '',
    String targetModel = '',
    String targetEffort = '',
    bool directFallback = false,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/handoff',
      body: <String, dynamic>{
        'next_focus': nextFocus,
        'new_title': newTitle,
        'hibernate_old': hibernateOld,
        'target_engine': targetEngine,
        'target_model': targetModel,
        if (targetEffort.isNotEmpty) 'target_effort': targetEffort,
        'direct_fallback': directFallback,
      },
      customTimeout: const Duration(seconds: 30),
    );
    return HandoffJobState.fromJson(data);
  }

  Future<HandoffJobState> fetchHandoffJob(String jobId) async {
    final data = await _requestJson(
      'GET',
      '/api/handoff/jobs/${Uri.encodeComponent(jobId)}',
    );
    return HandoffJobState.fromJson(data);
  }

  Future<Map<String, dynamic>> rollbackManagedSession({
    required String workId,
    String messageId = '',
    String turnId = '',
    String mode = 'before',
    bool inPlace = true,
    String title = '',
  }) async {
    return _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/rollback',
      body: <String, dynamic>{
        'message_id': messageId,
        'turn_id': turnId,
        'mode': mode,
        'in_place': inPlace,
        if (title.isNotEmpty) 'title': title,
      },
      customTimeout: const Duration(seconds: 30),
    );
  }

  Future<void> steerManagedSession({
    required String workId,
    String? ideaId,
    String prompt = '',
  }) async {
    await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/steer',
      body: <String, dynamic>{
        if (ideaId != null && ideaId.isNotEmpty) 'idea_id': ideaId,
        'prompt': prompt,
      },
      customTimeout: const Duration(seconds: 25),
    );
  }

  Future<CodexGoalState?> fetchManagedGoal(String workId) async {
    final data = await _requestJson(
      'GET',
      '/api/managed/${Uri.encodeComponent(workId)}/goal',
    );
    final raw = data['goal'];
    if (raw is Map) {
      final g = CodexGoalState.fromJson(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
      if (g.objective.isNotEmpty) return g;
    }
    return null;
  }

  Future<CodexGoalState?> setManagedGoal({
    required String workId,
    String? objective,
    String? status,
    int? tokenBudget,
    bool clearTokenBudget = false,
  }) async {
    final body = <String, dynamic>{
      'objective': ?objective,
      'status': ?status,
      'token_budget': ?tokenBudget,
      if (clearTokenBudget) 'clear_token_budget': true,
    };
    final data = await _requestJson(
      'POST',
      '/api/managed/${Uri.encodeComponent(workId)}/goal',
      body: body,
    );
    final raw = data['goal'];
    if (raw is Map) {
      final g = CodexGoalState.fromJson(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
      if (g.objective.isNotEmpty) return g;
    }
    return null;
  }

  Future<void> deleteManagedGoal(String workId) async {
    await _requestJson(
      'DELETE',
      '/api/managed/${Uri.encodeComponent(workId)}/goal',
    );
  }

  // ── v1.17.0 新增：电脑端服务运维（OTA / Drain / UI 重载 / 会话瘦身）──────

  Future<ServerUpdateStatus> fetchServerUpdateStatus() async {
    final data = await _requestJson('GET', '/api/update/status');
    return ServerUpdateStatus.fromJson(data);
  }

  Future<ServerUpdateStatus> checkServerUpdate() async {
    final data = await _requestJson(
      'POST',
      '/api/update/check',
      body: const <String, dynamic>{},
      customTimeout: const Duration(seconds: 25),
    );
    return ServerUpdateStatus.fromJson(data);
  }

  Future<Map<String, dynamic>> applyServerUpdate({bool force = false}) async {
    return _requestJson(
      'POST',
      '/api/update/apply',
      body: <String, dynamic>{'force': force},
      customTimeout: const Duration(seconds: 60),
    );
  }

  Future<Map<String, dynamic>> reloadServerUi() async {
    return _requestJson(
      'POST',
      '/api/ui/reload',
      body: const <String, dynamic>{},
    );
  }

  Future<DaemonDrainState> fetchDaemonDrain() async {
    final data = await _requestJson('GET', '/api/daemon/drain');
    return DaemonDrainState.fromJson(data);
  }

  Future<DaemonDrainState> armDaemonDrain({double? quietWindowSec}) async {
    final data = await _requestJson(
      'POST',
      '/api/daemon/drain/arm',
      body: <String, dynamic>{
        'quiet_window_sec': ?quietWindowSec,
      },
    );
    return DaemonDrainState.fromJson(data);
  }

  Future<DaemonDrainState> cancelDaemonDrain() async {
    final data = await _requestJson(
      'POST',
      '/api/daemon/drain/cancel',
      body: const <String, dynamic>{},
    );
    return DaemonDrainState.fromJson(data);
  }

  Future<BloatedScanReport> scanBloatedSessions({
    bool includeHibernated = false,
  }) async {
    final q = includeHibernated ? '?include_hibernated=1' : '';
    final data = await _requestJson(
      'GET',
      '/api/sessions/bloated$q',
      customTimeout: const Duration(seconds: 30),
    );
    return BloatedScanReport.fromJson(data);
  }

  Future<BatchCompactJobState> startBatchCompact({
    List<String>? workIds,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/sessions/compact-batch',
      body: <String, dynamic>{
        if (workIds != null && workIds.isNotEmpty) 'work_ids': workIds,
      },
      customTimeout: const Duration(seconds: 30),
    );
    return BatchCompactJobState.fromJson(data);
  }

  Future<BatchCompactJobState> fetchCompactBatchJob(String batchId) async {
    final data = await _requestJson(
      'GET',
      '/api/sessions/compact-batch/${Uri.encodeComponent(batchId)}',
    );
    return BatchCompactJobState.fromJson(data);
  }

  // ── v1.17.0 新增：定时提醒（Routines）& 任务完成监听（Watchers）──────────

  Future<RoutinesState> fetchRoutines({bool includeDone = true}) async {
    final q = includeDone ? '?include_done=1' : '?include_done=0';
    final data = await _requestJson('GET', '/api/routines$q');
    return RoutinesState.fromJson(data);
  }

  Future<RoutinesState> createRoutine({
    required String kind, // once | recurring
    required String text,
    String title = '',
    String actionMode = 'notify', // notify | assistant_prompt
    String runAt = '',
    String delay = '',
    String scheduleType = '',
    String timeOfDay = '',
    int intervalMinutes = 0,
    bool enabled = true,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/routines',
      body: <String, dynamic>{
        'kind': kind,
        'title': title,
        'text': text,
        'action_mode': actionMode,
        if (runAt.isNotEmpty) 'run_at': runAt,
        if (delay.isNotEmpty) 'delay': delay,
        if (scheduleType.isNotEmpty) 'schedule_type': scheduleType,
        if (timeOfDay.isNotEmpty) 'time_of_day': timeOfDay,
        if (intervalMinutes > 0) 'interval_minutes': intervalMinutes,
        'enabled': enabled,
      },
    );
    return RoutinesState.fromJson(data);
  }

  Future<RoutinesState> patchRoutine(
    String routineId,
    Map<String, dynamic> patch,
  ) async {
    final data = await _requestJson(
      'PATCH',
      '/api/routines/${Uri.encodeComponent(routineId)}',
      body: patch,
    );
    return RoutinesState.fromJson(data);
  }

  Future<RoutinesState> deleteRoutine(String routineId) async {
    final data = await _requestJson(
      'DELETE',
      '/api/routines/${Uri.encodeComponent(routineId)}',
    );
    return RoutinesState.fromJson(data);
  }

  Future<RoutinesState> pauseAllRoutines(bool paused) async {
    final data = await _requestJson(
      'POST',
      '/api/routines/pause-all',
      body: <String, dynamic>{'paused': paused},
    );
    return RoutinesState.fromJson(data);
  }

  Future<Map<String, dynamic>> runRoutineNow(String routineId) async {
    return _requestJson(
      'POST',
      '/api/routines/${Uri.encodeComponent(routineId)}/run-now',
      body: const <String, dynamic>{},
    );
  }

  Future<List<WatcherItem>> fetchWatchers({bool includeDone = false}) async {
    final q = includeDone ? '?include_done=1' : '';
    final data = await _requestJson('GET', '/api/watchers$q');
    final raw = data['watchers'];
    final out = <WatcherItem>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) {
          final parsed = WatcherItem.fromJson(
            e.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (parsed.id.isNotEmpty) out.add(parsed);
        }
      }
    }
    return out;
  }

  Future<void> cancelWatcher(String watcherId) async {
    await _requestJson(
      'DELETE',
      '/api/watchers/${Uri.encodeComponent(watcherId)}',
    );
  }

  Future<WatcherItem> createWatcher({
    required String sourceWorkId,
    String targetWorkId = '',
    bool notifyAssistant = false,
    String prompt = '',
    String note = '',
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/watchers',
      body: <String, dynamic>{
        'source_work_id': sourceWorkId,
        'target_work_id': targetWorkId,
        'notify_assistant': notifyAssistant,
        'prompt': prompt,
        'note': note,
      },
    );
    final raw = data['watcher'];
    if (raw is Map) {
      return WatcherItem.fromJson(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
    }
    return WatcherItem(
      id: '',
      sourceWorkId: sourceWorkId,
      targetWorkId: targetWorkId,
      notifyAssistant: notifyAssistant,
      prompt: prompt,
      note: note,
    );
  }

  // ── v1.18.0 新增：智能分片上传、知识记忆库、人设/角色包、工具详情、手动卡、预览删除与批量接力 ──

  /// 智能文件上传：<= 2 MB 直接单次上传；> 2 MB 自动切 1 MB 分片上传（带进度回调与取消清理）。
  Future<Map<String, dynamic>> uploadFileSmart({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    bool forAssistant = false,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    const chunkThresholdBytes = 2 * 1024 * 1024;
    if (bytes.length <= chunkThresholdBytes) {
      onProgress?.call(0.35);
      final meta = forAssistant
          ? await uploadAssistantMedia(
              bytes: bytes,
              fileName: fileName,
              mimeType: mimeType,
            )
          : await uploadGeneralFile(
              bytes: bytes,
              fileName: fileName,
              mimeType: mimeType,
            );
      onProgress?.call(1.0);
      return meta;
    }

    String uploadId = '';
    try {
      final startRes = await _requestJson(
        'POST',
        '/api/chat/upload/start',
        body: <String, dynamic>{
          'filename': fileName,
          'size': bytes.length,
          'mime_type': mimeType,
        },
        customTimeout: const Duration(seconds: 25),
      );
      uploadId = (startRes['upload_id'] as String?)?.trim() ?? '';
      if (uploadId.isEmpty) {
        throw const SwarmApiException('服务端未返回分片上传编号');
      }
      final srvChunk = (startRes['chunk_size'] as num?)?.toInt() ?? (1024 * 1024);
      final chunkSize = srvChunk.clamp(256 * 1024, 2 * 1024 * 1024);

      var offset = 0;
      var index = 0;
      while (offset < bytes.length) {
        if (isCancelled != null && isCancelled()) {
          await abortChunkUpload(uploadId);
          throw const SwarmApiException('已取消文件上传');
        }
        final end = (offset + chunkSize).clamp(0, bytes.length);
        final slice = Uint8List.sublistView(bytes, offset, end);
        await _requestRawUpload(
          path:
              '/api/chat/upload/chunk?upload_id=${Uri.encodeQueryComponent(uploadId)}&index=$index&offset=$offset',
          bytes: slice,
          mimeType: 'application/octet-stream',
        );
        offset = end;
        index++;
        onProgress?.call((offset / bytes.length).clamp(0.05, 0.94));
      }

      final digest = crypto.sha256.convert(bytes).toString();
      final fin = await _requestJson(
        'POST',
        '/api/chat/upload/finish',
        body: <String, dynamic>{
          'upload_id': uploadId,
          'sha256': digest,
        },
        customTimeout: const Duration(seconds: 40),
      );
      onProgress?.call(1.0);
      final raw = forAssistant
          ? (fin['attachment'] ?? fin['file'])
          : (fin['file'] ?? fin['attachment']);
      if (raw is Map) {
        return raw.map((k, v) => MapEntry(k.toString(), v));
      }
      throw const SwarmApiException('分片合并完成但未返回附件元信息');
    } catch (e) {
      if (uploadId.isNotEmpty) {
        unawaited(abortChunkUpload(uploadId));
      }
      rethrow;
    }
  }

  Future<void> abortChunkUpload(String uploadId) async {
    if (uploadId.trim().isEmpty) return;
    try {
      await _requestJson(
        'POST',
        '/api/chat/upload/abort',
        body: <String, dynamic>{'upload_id': uploadId},
      );
    } catch (_) {}
  }

  // ── 长期知识记忆库（/api/memory/*） ──

  Future<KnowledgeMemoryOverview> fetchKnowledgeMemory() async {
    final data = await _requestJson('GET', '/api/memory');
    return KnowledgeMemoryOverview.fromJson(data);
  }

  Future<KnowledgeMemoryPageDetail> fetchKnowledgeMemoryPage(String path) async {
    final data = await _requestJson(
      'GET',
      '/api/memory/page?path=${Uri.encodeQueryComponent(path)}',
    );
    return KnowledgeMemoryPageDetail.fromJson(data);
  }

  Future<(KnowledgeMemoryPageDetail, KnowledgeMemoryOverview)>
      upsertKnowledgeMemoryPage({
    required String path,
    String? title,
    String? summary,
    String? body,
    bool? enabled,
    bool? locked,
    String? scope,
    List<String>? tags,
  }) async {
    final data = await _requestJson(
      'PUT',
      '/api/memory/page',
      body: <String, dynamic>{
        'path': path,
        'title': ?title,
        'summary': ?summary,
        'body': ?body,
        'enabled': ?enabled,
        'locked': ?locked,
        'scope': ?scope,
        'tags': ?tags,
      },
    );
    return (
      KnowledgeMemoryPageDetail.fromJson(data),
      KnowledgeMemoryOverview.fromJson(data),
    );
  }

  Future<KnowledgeMemoryOverview> archiveKnowledgeMemoryPage(
    String path, {
    String reason = 'manual archive',
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/memory/page/archive',
      body: <String, dynamic>{'path': path, 'reason': reason},
    );
    return KnowledgeMemoryOverview.fromJson(data);
  }

  Future<KnowledgeMemoryOverview> deleteKnowledgeMemoryPage(String path) async {
    final data = await _requestJson(
      'DELETE',
      '/api/memory/page?path=${Uri.encodeQueryComponent(path)}',
    );
    return KnowledgeMemoryOverview.fromJson(data);
  }

  Future<List<KnowledgeMemorySearchHit>> searchKnowledgeMemory(
    String query, {
    bool includeArchive = false,
    int limit = 15,
  }) async {
    final data = await _requestJson(
      'GET',
      '/api/memory/search?q=${Uri.encodeQueryComponent(query)}&archive=${includeArchive ? '1' : '0'}&limit=$limit',
    );
    final raw = data['results'];
    final hits = <KnowledgeMemorySearchHit>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) {
          hits.add(
            KnowledgeMemorySearchHit.fromJson(
              e.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }
    return hits;
  }

  Future<void> patchKnowledgeMemoryConfig({
    bool? autoHydrate,
    int? hydrateIntervalHours,
  }) async {
    await _requestJson(
      'PATCH',
      '/api/memory/config',
      body: <String, dynamic>{
        'auto_hydrate': ?autoHydrate,
        'hydrate_interval_hours': ?hydrateIntervalHours,
      },
    );
  }

  Future<Map<String, dynamic>> triggerKnowledgeMemoryHydrate({
    bool force = true,
  }) async {
    return _requestJson(
      'POST',
      '/api/memory/hydrate',
      body: <String, dynamic>{'force': force, 'sync': false},
      customTimeout: const Duration(seconds: 30),
    );
  }

  Future<KnowledgeMemoryOverview> restoreKnowledgeMemorySnapshot(
    String snapId,
  ) async {
    final data = await _requestJson(
      'POST',
      '/api/memory/snapshots/${Uri.encodeComponent(snapId)}/restore',
      body: const <String, dynamic>{},
      customTimeout: const Duration(seconds: 30),
    );
    return KnowledgeMemoryOverview.fromJson(data);
  }

  // ── 助理人设、品牌形象与角色包（/api/persona, /api/brand, /api/character-pack） ──

  Future<PersonaProfile> fetchPersona() async {
    final data = await _requestJson('GET', '/api/persona');
    return PersonaProfile.fromJson(data);
  }

  Future<PersonaProfile> savePersona({
    bool? enabled,
    String? summary,
    String? addressUser,
    List<String>? toneRules,
    List<String>? catchphrases,
    List<String>? avoidRules,
  }) async {
    final data = await _requestJson(
      'PUT',
      '/api/persona',
      body: <String, dynamic>{
        'enabled': ?enabled,
        'summary': ?summary,
        'address_user': ?addressUser,
        'tone_rules': ?toneRules,
        'catchphrases': ?catchphrases,
        'avoid_rules': ?avoidRules,
      },
    );
    return PersonaProfile.fromJson(data);
  }

  Future<PersonaProfile> resetPersona() async {
    final data = await _requestJson(
      'POST',
      '/api/persona/reset',
      body: const <String, dynamic>{},
    );
    return PersonaProfile.fromJson(data);
  }

  Future<BrandInfo> patchBrand({
    String? name,
    String? assistantName,
    String? shortTab,
  }) async {
    final data = await _requestJson(
      'PATCH',
      '/api/brand',
      body: <String, dynamic>{
        'name': ?name,
        'assistant_name': ?assistantName,
        'short_tab': ?shortTab,
      },
    );
    return BrandInfo.fromJson(data);
  }

  Future<BrandInfo> uploadBrandImage({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String slot = 'avatar',
    bool removeBg = false,
    bool autoAvatar = true,
  }) async {
    final path =
        '/api/brand/upload?slot=${Uri.encodeQueryComponent(slot)}&filename=${Uri.encodeQueryComponent(fileName)}&remove_bg=${removeBg ? '1' : '0'}&auto_avatar=${autoAvatar ? '1' : '0'}';
    final data = await _requestRawUpload(
      path: path,
      bytes: bytes,
      mimeType: mimeType,
    );
    return BrandInfo.fromJson(data);
  }

  Future<BrandInfo> resetBrand() async {
    final data = await _requestJson(
      'POST',
      '/api/brand/reset',
      body: const <String, dynamic>{},
    );
    return BrandInfo.fromJson(data);
  }

  String characterPackExportUrl() => resolveUrl('/api/character-pack/export');

  Future<Map<String, dynamic>> importCharacterPack(Uint8List zipBytes) async {
    return _requestRawUpload(
      path: '/api/character-pack/import',
      bytes: zipBytes,
      mimeType: 'application/zip',
    );
  }

  Future<Map<String, dynamic>> resetCharacterPack() async {
    return _requestJson(
      'POST',
      '/api/character-pack/reset',
      body: const <String, dynamic>{},
    );
  }

  // ── 工具详情、未托管会话预览与删除、手动任务卡、批量接力 ──

  Future<String> fetchManagedToolDetail(String workId, String toolId) async {
    final data = await _requestJson(
      'GET',
      '/api/managed/${Uri.encodeComponent(workId)}/tool-detail?tool_id=${Uri.encodeQueryComponent(toolId)}',
    );
    return (data['text'] as String?) ?? '';
  }

  Future<SessionPreviewData> previewDiscoveredSession(
    String sessionId, {
    String engine = '',
    int limit = 24,
  }) async {
    final qs = <String>[
      if (engine.isNotEmpty) 'engine=${Uri.encodeQueryComponent(engine)}',
      'limit=$limit',
    ].join('&');
    final data = await _requestJson(
      'GET',
      '/api/sessions/${Uri.encodeComponent(sessionId)}/preview?$qs',
      customTimeout: const Duration(seconds: 25),
    );
    return SessionPreviewData.fromJson(sessionId, data);
  }

  Future<void> deleteDiscoveredSessionPermanently(
    String sessionId, {
    String engine = '',
  }) async {
    final q = engine.isNotEmpty
        ? '?engine=${Uri.encodeQueryComponent(engine)}'
        : '';
    await _requestJson(
      'DELETE',
      '/api/sessions/${Uri.encodeComponent(sessionId)}$q',
      customTimeout: const Duration(seconds: 25),
    );
  }

  Future<String> createManualTask({
    required String title,
    String project = '个人计划',
    String currentStatusNote = '',
    String firstIdea = '',
    String priority = 'normal',
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/manual-tasks',
      body: <String, dynamic>{
        'title': title,
        'project': project.trim().isNotEmpty ? project.trim() : '个人计划',
        'current_status_note': currentStatusNote,
        'first_idea': firstIdea,
        'priority': priority,
      },
    );
    return (data['work_id'] as String?)?.trim() ?? '';
  }

  Future<BatchCompactJobState> startBatchHandoff({
    List<String>? workIds,
    bool hibernateOld = true,
    bool directFallback = false,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/handoff/batch',
      body: <String, dynamic>{
        if (workIds != null && workIds.isNotEmpty) 'work_ids': workIds,
        'hibernate_old': hibernateOld,
        'direct_fallback': directFallback,
      },
      customTimeout: const Duration(seconds: 30),
    );
    return BatchCompactJobState.fromJson(data);
  }

  Future<BatchCompactJobState> fetchHandoffBatchJob(String batchId) async {
    final data = await _requestJson(
      'GET',
      '/api/handoff/batch/${Uri.encodeComponent(batchId)}',
    );
    return BatchCompactJobState.fromJson(data);
  }

  // ── v1.17.0 新增：站内信名片、存储统计、清理策略与直读文本兜底 ──────────

  Future<A2AProfileInfo> fetchA2AProfile() async {
    final data = await _requestJson('GET', '/api/a2a/profile');
    return A2AProfileInfo.fromJson(data);
  }

  Future<A2AProfileInfo> patchA2AProfile({
    String? displayName,
    String? bio,
  }) async {
    final data = await _requestJson(
      'PATCH',
      '/api/a2a/profile',
      body: <String, dynamic>{
        'display_name': ?displayName,
        'bio': ?bio,
      },
    );
    return A2AProfileInfo.fromJson(data);
  }

  Future<A2AProfileInfo> uploadA2AProfileAvatar({
    required Uint8List bytes,
    String mimeType = 'image/jpeg',
  }) async {
    final data = await _requestRawUpload(
      path: '/api/a2a/profile/avatar',
      bytes: bytes,
      mimeType: mimeType,
    );
    return A2AProfileInfo.fromJson(data);
  }

  Future<A2AProfileInfo> useAssistantAvatarForA2AProfile() async {
    final data = await _requestJson(
      'POST',
      '/api/a2a/profile/avatar/from-assistant',
      body: const <String, dynamic>{},
    );
    return A2AProfileInfo.fromJson(data);
  }

  Future<A2AProfileInfo> clearA2AProfileAvatar() async {
    final data = await _requestJson('DELETE', '/api/a2a/profile/avatar');
    return A2AProfileInfo.fromJson(data);
  }

  Future<A2AStorageStats> fetchA2AStorage() async {
    final data = await _requestJson('GET', '/api/a2a/storage');
    return A2AStorageStats.fromJson(data);
  }

  Future<void> patchA2ARetention({
    int? autoCleanupDays,
    int? attachmentRetentionDays,
  }) async {
    await _requestJson(
      'PATCH',
      '/api/a2a/retention',
      body: <String, dynamic>{
        'auto_cleanup_days': ?autoCleanupDays,
        'attachment_retention_days': ?attachmentRetentionDays,
      },
    );
  }

  Future<A2ACleanupResult> cleanupA2AMail({
    String mode = 'old_read',
    int? olderThanDays,
    String peer = '',
    bool includeUnread = false,
    bool dryRun = true,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/a2a/cleanup',
      body: <String, dynamic>{
        'mode': mode,
        'older_than_days': ?olderThanDays,
        if (peer.isNotEmpty) 'peer': peer,
        'include_unread': includeUnread,
        'dry_run': dryRun,
        'actor': 'user',
      },
    );
    return A2ACleanupResult.fromJson(data);
  }

  /// 直接以 UTF-8 拉取节点内附件文本（用于旧版服务端尚未支持 `a2a://` 协议时的兜底预览）。
  Future<String> fetchDirectText(
    String relOrAbsUrl, {
    bool allowRetryAuth = true,
  }) async {
    final uri = Uri.parse(resolveUrl(relOrAbsUrl));
    final client = _getClient();
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      if (cookieHeader.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, cookieHeader);
      }
      final res = await req.close().timeout(timeout);
      if (res.statusCode == 401 && allowRetryAuth && node.requiresAuth) {
        await res.drain<void>().catchError((_) {});
        final refreshed = await reloginRelay();
        if (refreshed) {
          return await fetchDirectText(relOrAbsUrl, allowRetryAuth: false);
        }
        throw const SwarmApiException('登录已失效，无法读取附件文本', statusCode: 401);
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await res.drain<void>().catchError((_) {});
        throw SwarmApiException('附件读取失败（HTTP ${res.statusCode}）',
            statusCode: res.statusCode);
      }
      final bytesBuilder = BytesBuilder(copy: false);
      var total = 0;
      const maxPreviewBytes = 2 * 1024 * 1024;
      await for (final chunk in res) {
        if (total + chunk.length > maxPreviewBytes) {
          final remain = maxPreviewBytes - total;
          if (remain > 0) bytesBuilder.add(chunk.sublist(0, remain));
          break;
        }
        bytesBuilder.add(chunk);
        total += chunk.length;
      }
      return utf8.decode(bytesBuilder.takeBytes(), allowMalformed: true);
    } on SwarmApiException {
      rethrow;
    } on TimeoutException {
      throw const SwarmApiException('附件读取超时');
    } on SocketException catch (e) {
      resetConnections();
      throw SwarmApiException('网络异常（${e.message}）');
    }
  }

  /// 带 `If-None-Match` 条件缓存的 GET 请求：服务端未变化时返回 304（0 字节），直接返回 `null`。
  Future<Map<String, dynamic>?> _requestJsonConditional(
    String path, {
    Duration? customTimeout,
    bool force = false,
    bool allowRetryAuth = true,
  }) async {
    final uri = Uri.parse(resolveUrl(path));
    final effTimeout = customTimeout ?? timeout;
    final client = _getClient();
    final cachedEtag = force ? null : _etagCache[path];
    try {
      final request = await client.getUrl(uri).timeout(effTimeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (cookieHeader.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, cookieHeader);
      }
      if (cachedEtag != null && cachedEtag.isNotEmpty) {
        request.headers.set(HttpHeaders.ifNoneMatchHeader, cachedEtag);
      }

      final response = await request.close().timeout(effTimeout);
      if (response.statusCode == 304) {
        await response.drain<void>().timeout(effTimeout);
        final newTag = response.headers.value(HttpHeaders.etagHeader)?.trim();
        if (newTag != null && newTag.isNotEmpty) {
          _etagCache[path] = newTag;
        }
        return null;
      }

      final rawText =
          await response.transform(utf8.decoder).join().timeout(effTimeout);

      final setCookies = response.headers['set-cookie'];
      if (setCookies != null && setCookies.isNotEmpty) {
        _storeCookies(
          CookieParser.parseHeaders(
            setCookies,
            defaultPath: UrlUtils.extractCookiePathPrefix(baseUrl),
          ),
        );
      }

      if (response.statusCode == 401 && allowRetryAuth && node.requiresAuth) {
        final refreshed = await reloginRelay();
        if (refreshed) {
          return await _requestJsonConditional(
            path,
            customTimeout: customTimeout,
            force: force,
            allowRetryAuth: false,
          );
        }
        throw const SwarmApiException('登录已失效，请检查密码或重新连接节点', statusCode: 401);
      }

      final newTag = response.headers.value(HttpHeaders.etagHeader)?.trim();
      if (newTag != null && newTag.isNotEmpty) {
        _etagCache[path] = newTag;
      }

      final Map<String, dynamic> decodedMap = rawText.trim().isNotEmpty
          ? await decodeJsonMapAsync(rawText)
          : <String, dynamic>{};

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = (decodedMap['detail'] as String?)?.trim();
        throw SwarmApiException(
          (detail != null && detail.isNotEmpty)
              ? detail
              : '请求失败（HTTP ${response.statusCode}）',
          statusCode: response.statusCode,
        );
      }
      return decodedMap;
    } on SwarmApiException {
      rethrow;
    } on TimeoutException {
      throw const SwarmApiException('请求超时，请检查网络连接');
    } on SocketException catch (e) {
      resetConnections();
      throw SwarmApiException('无法连接到节点（${e.message}）');
    }
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration? customTimeout,
    bool allowRetryAuth = true,
  }) async {
    final uri = Uri.parse(resolveUrl(path));
    final effTimeout = customTimeout ?? timeout;
    final client = _getClient();
    try {
      final request = await client.openUrl(method, uri).timeout(effTimeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (cookieHeader.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, cookieHeader);
      }
      if (body != null) {
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        request.add(utf8.encode(jsonEncode(body)));
      }

      final response = await request.close().timeout(effTimeout);
      final rawText =
          await response.transform(utf8.decoder).join().timeout(effTimeout);

      // 捕获服务端刷新的 Cookie
      final setCookies = response.headers['set-cookie'];
      if (setCookies != null && setCookies.isNotEmpty) {
        _storeCookies(
          CookieParser.parseHeaders(
            setCookies,
            defaultPath: UrlUtils.extractCookiePathPrefix(baseUrl),
          ),
        );
      }

      if (response.statusCode == 401 && allowRetryAuth && node.requiresAuth) {
        final refreshed = await reloginRelay();
        if (refreshed) {
          return await _requestJson(
            method,
            path,
            body: body,
            customTimeout: customTimeout,
            allowRetryAuth: false,
          );
        }
        throw const SwarmApiException('登录已失效，请检查密码或重新连接节点', statusCode: 401);
      }

      final Map<String, dynamic> decodedMap = rawText.trim().isNotEmpty
          ? await decodeJsonMapAsync(rawText)
          : <String, dynamic>{};

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = (decodedMap['detail'] as String?)?.trim();
        throw SwarmApiException(
          (detail != null && detail.isNotEmpty)
              ? detail
              : '请求失败（HTTP ${response.statusCode}）',
          statusCode: response.statusCode,
        );
      }
      return decodedMap;
    } on SwarmApiException {
      rethrow;
    } on TimeoutException {
      throw const SwarmApiException('请求超时，请检查网络连接');
    } on SocketException catch (e) {
      resetConnections();
      throw SwarmApiException('无法连接到节点（${e.message}）');
    }
  }

  Future<Map<String, dynamic>> _requestRawUpload({
    required String path,
    required Uint8List bytes,
    required String mimeType,
    bool allowRetryAuth = true,
  }) async {
    final uri = Uri.parse(resolveUrl(path));
    const uploadTimeout = Duration(seconds: 45);
    final client = _getClient();
    try {
      final request = await client.postUrl(uri).timeout(uploadTimeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(
        HttpHeaders.contentTypeHeader,
        mimeType.isNotEmpty ? mimeType : 'application/octet-stream',
      );
      if (cookieHeader.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, cookieHeader);
      }
      request.add(bytes);

      final response = await request.close().timeout(uploadTimeout);
      final rawText =
          await response.transform(utf8.decoder).join().timeout(uploadTimeout);

      if (response.statusCode == 401 && allowRetryAuth && node.requiresAuth) {
        final refreshed = await reloginRelay();
        if (refreshed) {
          return await _requestRawUpload(
            path: path,
            bytes: bytes,
            mimeType: mimeType,
            allowRetryAuth: false,
          );
        }
        throw const SwarmApiException('登录已失效，上传失败', statusCode: 401);
      }

      Map<String, dynamic> decodedMap = <String, dynamic>{};
      try {
        final dynamic decoded = jsonDecode(rawText);
        if (decoded is Map) {
          decodedMap = decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = (decodedMap['detail'] as String?)?.trim();
        throw SwarmApiException(
          (detail != null && detail.isNotEmpty)
              ? detail
              : '上传失败（HTTP ${response.statusCode}）',
          statusCode: response.statusCode,
        );
      }
      return decodedMap;
    } on SwarmApiException {
      rethrow;
    } on TimeoutException {
      throw const SwarmApiException('上传超时，请稍后重试');
    } on SocketException catch (e) {
      resetConnections();
      throw SwarmApiException('上传中断（${e.message}）');
    }
  }
}
