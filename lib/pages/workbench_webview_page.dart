import 'dart:async';
import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/download_service.dart';
import '../core/node_storage.dart';
import '../core/notification_service.dart';
import '../core/platform_env.dart';
import '../core/relay_auth_service.dart';
import '../models/node_config.dart';

class WorkbenchWebViewPage extends StatefulWidget {
  const WorkbenchWebViewPage({
    super.key,
    required this.node,
    required this.authService,
    required this.storage,
    this.initialUrl,
  });

  final NodeConfig node;
  final RelayAuthService authService;
  final NodeStorage storage;
  final String? initialUrl;

  @override
  State<WorkbenchWebViewPage> createState() => _WorkbenchWebViewPageState();
}

class _WorkbenchWebViewPageState extends State<WorkbenchWebViewPage> {
  static const double _ballSize = 44;
  static const double _edgeMargin = 10;

  InAppWebViewController? _webController;
  double _progress = 0;
  bool _hasLoadError = false;
  String _errorMessage = '';
  bool _reauthenticating = false;
  bool _attemptedAutoRelogin = false;
  bool _bgNotificationsEnabled = true;
  DateTime? _lastBackPressAt;

  // 悬浮球位置（按屏幕坐标动态初始化）
  Offset? _ballOffset;
  bool _isDraggingBall = false;

  /// 在文档加载前注入原生 `window.Notification` 兼容层，让网页内所有桌面通知直接调用安卓系统级通知。
  static const String _notificationPolyfillScript = r'''
(function() {
  if (window.__swarmunityNotifyBridgeInstalled) return;
  window.__swarmunityNotifyBridgeInstalled = true;

  function NativeNotification(title, options) {
    this.title = String(title || 'Swarmunity 提醒');
    this.body = (options && options.body) ? String(options.body) : '';
    this.tag = (options && options.tag) ? String(options.tag) : '';
    try {
      if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
        window.flutter_inappwebview.callHandler('swarmunityNotify', {
          title: this.title,
          body: this.body,
          tag: this.tag
        });
      }
    } catch (_) {}
  }
  NativeNotification.permission = 'granted';
  NativeNotification.requestPermission = function(cb) {
    if (typeof cb === 'function') {
      try { cb('granted'); } catch (_) {}
    }
    return Promise.resolve('granted');
  };
  NativeNotification.prototype.close = function() {};

  try {
    Object.defineProperty(window, 'Notification', {
      value: NativeNotification,
      writable: true,
      configurable: true
    });
  } catch (_) {
    window.Notification = NativeNotification;
  }
})();
''';

  /// 注入前端的轻量下载桥接脚本：拦截 `<a download href="blob:...">` 与 `data:` 导出（如 Token 小票 PNG）。
  static const String _downloadBridgeScript = r'''
(function() {
  if (window.__swarmunityDownloadBridgeInstalled) return;
  window.__swarmunityDownloadBridgeInstalled = true;

  function sendToNative(dataUrl, fileName, mimeType) {
    if (window.flutter_inappwebview && window.flutter_inappwebview.callHandler) {
      window.flutter_inappwebview.callHandler('swarmunityDownload', {
        dataUrl: dataUrl || '',
        fileName: fileName || '',
        mimeType: mimeType || ''
      });
    }
  }

  function interceptHref(href, downloadName) {
    if (!href) return false;
    if (href.startsWith('data:')) {
      sendToNative(href, downloadName || '', '');
      return true;
    }
    if (href.startsWith('blob:')) {
      fetch(href)
        .then(function(res) { return res.blob(); })
        .then(function(blob) {
          var reader = new FileReader();
          reader.onloadend = function() {
            if (typeof reader.result === 'string') {
              sendToNative(reader.result, downloadName || '', blob.type || '');
            }
          };
          reader.readAsDataURL(blob);
        })
        .catch(function() {});
      return true;
    }
    return false;
  }

  var origClick = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function() {
    var href = this.getAttribute('href') || this.href || '';
    var hasDownload = this.hasAttribute('download');
    if ((hasDownload || href.startsWith('data:') || href.startsWith('blob:')) &&
        interceptHref(href, this.getAttribute('download') || '')) {
      return;
    }
    return origClick.apply(this, arguments);
  };

  document.addEventListener('click', function(ev) {
    var target = ev.target;
    while (target && target !== document) {
      if (target.tagName === 'A') {
        var href = target.getAttribute('href') || target.href || '';
        if ((target.hasAttribute('download') || href.startsWith('data:') || href.startsWith('blob:')) &&
            interceptHref(href, target.getAttribute('download') || '')) {
          ev.preventDefault();
          ev.stopPropagation();
          return;
        }
        break;
      }
      target = target.parentElement;
    }
  }, true);
})();
''';

  @override
  void initState() {
    super.initState();
    _initNotificationMonitor();
  }

  Future<void> _initNotificationMonitor() async {
    final enabled = await widget.storage.getBackgroundNotificationsEnabled();
    if (!mounted) return;
    setState(() {
      _bgNotificationsEnabled = enabled;
    });

    final granted = await NotificationService.ensurePermission();
    if (!mounted) return;
    if (enabled && granted) {
      await _syncBackgroundMonitor();
    } else if (!enabled) {
      await NotificationService.stopBackgroundMonitor();
    }
  }

  Future<String> _collectCurrentCookieHeader() async {
    try {
      final cookies = await CookieManager.instance().getCookies(
        url: WebUri(widget.node.entryUrl),
      );
      if (cookies.isEmpty) return '';
      final map = <String, String>{};
      for (final c in cookies) {
        map[c.name] = '${c.value ?? ''}';
      }
      return NotificationService.buildCookieHeader(map);
    } catch (_) {
      return '';
    }
  }

  Future<void> _syncBackgroundMonitor() async {
    if (!_bgNotificationsEnabled) return;
    final cookieHeader = await _collectCurrentCookieHeader();
    await NotificationService.startBackgroundMonitor(
      node: widget.node,
      cookieHeader: cookieHeader,
    );
  }

  Future<void> _toggleBackgroundMonitor(bool enable) async {
    if (enable) {
      final granted = await NotificationService.ensurePermission();
      if (!granted) {
        _showSnack('未获得通知权限，请在系统设置中开启通知权限', isError: true);
        return;
      }
    }

    await widget.storage.setBackgroundNotificationsEnabled(enable);
    if (!mounted) return;
    setState(() {
      _bgNotificationsEnabled = enable;
    });

    if (enable) {
      await _syncBackgroundMonitor();
      _showSnack('已开启后台保活通知，锁屏也可接收提醒');
    } else {
      await NotificationService.stopBackgroundMonitor();
      _showSnack('已关闭后台保活通知（前台仍会弹系统通知）');
    }
  }

  Future<void> _handleJsBridgeNotification(List<dynamic> args) async {
    if (args.isEmpty) return;
    final dynamic payload = args.first;
    if (payload is! Map) return;

    final title = (payload['title'] as String?)?.trim() ?? 'Swarmunity 提醒';
    final body = (payload['body'] as String?)?.trim() ?? '';
    final tag = (payload['tag'] as String?)?.trim();

    await NotificationService.showSystemNotification(
      title: title,
      body: body,
      dedupKey: (tag != null && tag.isNotEmpty) ? tag : null,
    );
  }

  Future<void> _handleBackPressed() async {
    final controller = _webController;
    if (!_hasLoadError && controller != null) {
      final canGoBack = await controller.canGoBack();
      if (canGoBack) {
        await controller.goBack();
        return;
      }
    }

    final now = DateTime.now();
    if (_lastBackPressAt != null &&
        now.difference(_lastBackPressAt!) < const Duration(seconds: 2)) {
      if (mounted) {
        Navigator.of(context).pop();
      }
      return;
    }

    _lastBackPressAt = now;
    _showSnack('再按一次返回节点列表');
  }

  Future<PermissionResponse?> _handlePermissionRequest(
    InAppWebViewController controller,
    PermissionRequest request,
  ) async {
    final grantedResources = <PermissionResourceType>[];
    var permanentlyDenied = false;

    for (final resource in request.resources) {
      if (resource == PermissionResourceType.MICROPHONE) {
        final status = await Permission.microphone.request();
        if (status.isGranted) {
          grantedResources.add(resource);
        } else if (status.isPermanentlyDenied) {
          permanentlyDenied = true;
        }
      } else if (resource == PermissionResourceType.CAMERA) {
        final status = await Permission.camera.request();
        if (status.isGranted) {
          grantedResources.add(resource);
        } else if (status.isPermanentlyDenied) {
          permanentlyDenied = true;
        }
      } else if (resource == PermissionResourceType.CAMERA_AND_MICROPHONE) {
        final results = await <Permission>[
          Permission.camera,
          Permission.microphone,
        ].request();
        final camOk = results[Permission.camera]?.isGranted ?? false;
        final micOk = results[Permission.microphone]?.isGranted ?? false;
        if (camOk && micOk) {
          grantedResources.add(resource);
        }
        if ((results[Permission.camera]?.isPermanentlyDenied ?? false) ||
            (results[Permission.microphone]?.isPermanentlyDenied ?? false)) {
          permanentlyDenied = true;
        }
      } else {
        grantedResources.add(resource);
      }
    }

    if (permanentlyDenied && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('麦克风或相机权限已被拒绝，请前往系统设置开启'),
            backgroundColor: const Color(0xFFB33A3A),
            behavior: SnackBarBehavior.floating,
            action: SnackBarAction(
              label: '去设置',
              textColor: const Color(0xFFF2A93B),
              onPressed: openAppSettings,
            ),
          ),
        );
    }

    if (grantedResources.isEmpty) {
      return PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      );
    }
    return PermissionResponse(
      resources: grantedResources,
      action: PermissionResponseAction.GRANT,
    );
  }

  Future<DownloadStartResponse?> _handleDownloadStart(
    InAppWebViewController controller,
    DownloadStartRequest downloadRequest,
  ) async {
    final url = downloadRequest.url.toString();
    final suggestedName = downloadRequest.suggestedFilename;
    final mimeType = downloadRequest.mimeType;

    _showSnack('正在保存文件…');

    if (url.startsWith('data:')) {
      final result = await DownloadService.saveDataUrl(
        url,
        suggestedFileName: suggestedName,
      );
      _showSnack(result.message, isError: !result.success);
      return null;
    }

    if (url.startsWith('blob:')) {
      try {
        final jsResult = await controller.callAsyncJavaScript(
          functionBody: '''
            const res = await fetch(blobUrl);
            const blob = await res.blob();
            const dataUrl = await new Promise((resolve, reject) => {
              const reader = new FileReader();
              reader.onloadend = () => resolve(reader.result);
              reader.onerror = () => reject('read error');
              reader.readAsDataURL(blob);
            });
            return { dataUrl, mimeType: blob.type || '' };
          ''',
          arguments: <String, dynamic>{'blobUrl': url},
        );
        final value = jsResult?.value;
        if (value is Map && value['dataUrl'] is String) {
          final result = await DownloadService.saveDataUrl(
            value['dataUrl'] as String,
            suggestedFileName: suggestedName,
          );
          _showSnack(result.message, isError: !result.success);
          return null;
        }
      } catch (_) {
        // 走下方失败提示
      }
      _showSnack('无法读取页面导出文件，请重试', isError: true);
      return null;
    }

    // 普通 HTTP/HTTPS 附件，自动附带当前 Cookie
    String? cookieHeader;
    try {
      final cookies =
          await CookieManager.instance().getCookies(url: downloadRequest.url);
      if (cookies.isNotEmpty) {
        cookieHeader =
            cookies.map((c) => '${c.name}=${c.value}').join('; ');
      }
    } catch (_) {}

    final result = await DownloadService.downloadHttpUrl(
      url: url,
      suggestedFileName: suggestedName,
      mimeType: mimeType,
      cookieHeader: cookieHeader,
      userAgent: downloadRequest.userAgent,
    );
    _showSnack(result.message, isError: !result.success);
    return null;
  }

  Future<void> _handleJsBridgeDownload(List<dynamic> args) async {
    if (args.isEmpty) return;
    final dynamic payload = args.first;
    if (payload is! Map) return;

    final dataUrl = (payload['dataUrl'] as String?) ?? '';
    final fileName = (payload['fileName'] as String?) ?? '';
    final mimeType = (payload['mimeType'] as String?) ?? '';

    if (dataUrl.isEmpty) return;
    final result = dataUrl.startsWith('data:')
        ? await DownloadService.saveDataUrl(
            dataUrl,
            suggestedFileName: fileName.isEmpty ? null : fileName,
          )
        : await DownloadService.saveBase64(
            base64Payload: dataUrl,
            suggestedFileName: fileName.isEmpty ? null : fileName,
            mimeType: mimeType.isEmpty ? null : mimeType,
          );
    _showSnack(result.message, isError: !result.success);
  }

  Future<void> _reloadPage() async {
    setState(() {
      _hasLoadError = false;
      _errorMessage = '';
    });
    final controller = _webController;
    if (controller == null) return;
    final currentUrl = await controller.getUrl();
    if (currentUrl == null || currentUrl.toString() == 'about:blank') {
      await controller.loadUrl(
        urlRequest: URLRequest(
          url: WebUri(widget.initialUrl ?? widget.node.entryUrl),
        ),
      );
    } else {
      await controller.reload();
    }
  }

  Future<void> _clearCacheAndRelogin() async {
    if (_reauthenticating) return;
    setState(() {
      _reauthenticating = true;
      _hasLoadError = false;
      _errorMessage = '';
    });

    try {
      await InAppWebViewController.clearAllCache();
      await CookieManager.instance().deleteAllCookies();

      if (widget.node.requiresAuth) {
        final auth = await widget.authService.login(widget.node);
        if (!mounted) return;
        if (!auth.ok) {
          setState(() {
            _reauthenticating = false;
            _hasLoadError = true;
            _errorMessage = auth.errorMessage ?? '重新登录失败，请检查网络或节点配置';
          });
          return;
        }
        final targetUrl = (auth.resolvedUrl != null &&
                auth.resolvedUrl!.trim().isNotEmpty)
            ? '${auth.resolvedUrl!}/'
            : widget.node.entryUrl;
        await widget.authService.injectCookies(
          widget.node,
          auth.cookies,
          targetUrl: targetUrl,
        );
        _attemptedAutoRelogin = false;
        await _webController?.loadUrl(
          urlRequest: URLRequest(url: WebUri(targetUrl)),
        );
        await _syncBackgroundMonitor();
        _showSnack('已清除缓存并重新加载');
        return;
      }

      _attemptedAutoRelogin = false;
      await _webController?.loadUrl(
        urlRequest: URLRequest(url: WebUri(widget.node.entryUrl)),
      );
      await _syncBackgroundMonitor();
      _showSnack('已清除缓存并重新加载');
    } catch (e) {
      _showSnack('重登失败：$e', isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _reauthenticating = false;
        });
      }
    }
  }

  Future<void> _openInExternalBrowser() async {
    final currentUrl = await _webController?.getUrl();
    final target = Uri.tryParse(currentUrl?.toString() ?? widget.node.entryUrl);
    if (target == null) {
      _showSnack('无法解析当前页面地址', isError: true);
      return;
    }
    final ok = await launchUrl(target, mode: LaunchMode.externalApplication);
    if (!ok) {
      _showSnack('未找到可用的系统浏览器', isError: true);
    }
  }

  Future<void> _maybeAutoReloginOnLoginRedirect(WebUri? url) async {
    if (!widget.node.requiresAuth ||
        _attemptedAutoRelogin ||
        _reauthenticating) {
      return;
    }
    if (url == null) return;
    final path = url.path.toLowerCase();
    if (path.endsWith('/login') || path.endsWith('/login.html')) {
      _attemptedAutoRelogin = true;
      final auth = await widget.authService.login(widget.node);
      if (!mounted) return;
      if (auth.ok && auth.cookies.isNotEmpty) {
        final targetUrl = (auth.resolvedUrl != null &&
                auth.resolvedUrl!.trim().isNotEmpty)
            ? '${auth.resolvedUrl!}/'
            : widget.node.entryUrl;
        await widget.authService.injectCookies(
          widget.node,
          auth.cookies,
          targetUrl: targetUrl,
        );
        await _webController?.loadUrl(
          urlRequest: URLRequest(url: WebUri(targetUrl)),
        );
        await _syncBackgroundMonitor();
      }
    }
  }

  Future<void> _sendTestNotification() async {
    final ok = await NotificationService.showSystemNotification(
      title: 'Swarmunity 通知测试',
      body: '节点「${widget.node.name}」系统级通知已正常工作，点击通知可直接回到工作台。',
      dedupKey: 'test-${DateTime.now().millisecondsSinceEpoch}',
    );
    if (!ok) {
      _showSnack('系统通知未弹出，请确认已在手机设置中允许通知权限', isError: true);
    }
  }

  void _openControlMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF181C24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.hub_rounded,
                      color: Color(0xFFF2A93B),
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.node.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFE6EDF3),
                            ),
                          ),
                          Text(
                            '${widget.node.mode.label} · ${widget.node.normalizedBaseUrl}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF8B949E),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1, color: Color(0xFF283040)),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  leading: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFF232936),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.notifications_active_outlined,
                      size: 19,
                      color: Color(0xFFF2A93B),
                    ),
                  ),
                  title: const Text(
                    '后台保活系统通知',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFE6EDF3),
                    ),
                  ),
                  subtitle: const Text(
                    '锁屏或切后台时保持节点提醒连接',
                    style: TextStyle(fontSize: 12, color: Color(0xFF8B949E)),
                  ),
                  trailing: Switch(
                    value: _bgNotificationsEnabled,
                    activeColor: const Color(0xFF14161D),
                    activeTrackColor: const Color(0xFFF2A93B),
                    onChanged: (v) async {
                      await _toggleBackgroundMonitor(v);
                      setSheetState(() {});
                    },
                  ),
                ),
                _MenuActionTile(
                  icon: Icons.notification_add_outlined,
                  title: '测试系统通知',
                  subtitle: '立即发送一条系统通知栏横幅检查效果',
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _sendTestNotification();
                  },
                ),
                _MenuActionTile(
                  icon: Icons.swap_horiz_rounded,
                  title: '切换节点',
                  subtitle: '返回节点管理页选择其他主机',
                  onTap: () {
                    Navigator.of(ctx).pop();
                    Navigator.of(context).pop();
                  },
                ),
                _MenuActionTile(
                  icon: Icons.refresh_rounded,
                  title: '刷新页面',
                  subtitle: '重新加载当前工作台',
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _reloadPage();
                  },
                ),
                _MenuActionTile(
                  icon: Icons.cleaning_services_outlined,
                  title: '清除缓存并重登',
                  subtitle: widget.node.isPlus
                      ? '清理缓存与 Cookie 后重新执行 Plus 账号免登'
                      : (widget.node.isRelay
                          ? '清理缓存与 Cookie 后自动重新登录中继'
                          : '清理 WebView 缓存后重新加载'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _clearCacheAndRelogin();
                  },
                ),
                _MenuActionTile(
                  icon: Icons.open_in_browser_rounded,
                  title: '在浏览器打开',
                  subtitle: '调用系统默认浏览器访问当前地址',
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _openInExternalBrowser();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor:
              isError ? const Color(0xFFB33A3A) : const Color(0xFF262D3B),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    if (isHarmonyOS) {
      final target = widget.initialUrl ?? widget.node.entryUrl;
      return Scaffold(
        backgroundColor: const Color(0xFFF2F2F7),
        appBar: AppBar(
          backgroundColor: const Color(0xFFF2F2F7),
          elevation: 0,
          title: Text(
            widget.node.name,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.public_rounded,
                    size: 44,
                    color: Color(0xFF007AFF),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '鸿蒙初版暂用系统浏览器打开网页',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1C1C1E),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    target,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF6E6E73),
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _openInExternalBrowser,
                      icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                      label: const Text('在系统浏览器中打开'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('返回原生工作台'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackPressed();
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Color(0xFF0F1117),
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: Color(0xFF0F1117),
          systemNavigationBarIconBrightness: Brightness.light,
        ),
        child: Scaffold(
          backgroundColor: const Color(0xFF0F1117),
          resizeToAvoidBottomInset: true,
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxX =
                    (constraints.maxWidth - _ballSize - _edgeMargin)
                        .clamp(_edgeMargin, double.infinity);
                final maxY =
                    (constraints.maxHeight - _ballSize - _edgeMargin)
                        .clamp(_edgeMargin, double.infinity);

                _ballOffset ??= Offset(
                  maxX,
                  (constraints.maxHeight * 0.72).clamp(_edgeMargin, maxY),
                );
                final currentOffset = Offset(
                  _ballOffset!.dx.clamp(_edgeMargin, maxX),
                  _ballOffset!.dy.clamp(_edgeMargin, maxY),
                );

                return Stack(
                  children: [
                    InAppWebView(
                      initialUrlRequest: URLRequest(
                        url: WebUri(widget.initialUrl ?? widget.node.entryUrl),
                      ),
                      initialUserScripts: UnmodifiableListView<UserScript>([
                        UserScript(
                          source: _notificationPolyfillScript,
                          injectionTime:
                              UserScriptInjectionTime.AT_DOCUMENT_START,
                        ),
                      ]),
                      initialSettings: InAppWebViewSettings(
                        javaScriptEnabled: true,
                        domStorageEnabled: true,
                        databaseEnabled: true,
                        mediaPlaybackRequiresUserGesture: false,
                        allowsInlineMediaPlayback: true,
                        useOnDownloadStart: true,
                        allowFileAccess: true,
                        allowContentAccess: true,
                        allowFileAccessFromFileURLs: true,
                        allowUniversalAccessFromFileURLs: true,
                        thirdPartyCookiesEnabled: true,
                        mixedContentMode:
                            MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                        supportZoom: false,
                        builtInZoomControls: false,
                        displayZoomControls: false,
                        transparentBackground: true,
                        hardwareAcceleration: true,
                        useHybridComposition: true,
                      ),
                      onWebViewCreated: (controller) {
                        _webController = controller;
                        controller.addJavaScriptHandler(
                          handlerName: 'swarmunityDownload',
                          callback: _handleJsBridgeDownload,
                        );
                        controller.addJavaScriptHandler(
                          handlerName: 'swarmunityNotify',
                          callback: _handleJsBridgeNotification,
                        );
                      },
                      onProgressChanged: (_, progress) {
                        if (!mounted) return;
                        setState(() {
                          _progress = progress / 100.0;
                        });
                      },
                      onLoadStart: (_, url) {
                        if (!mounted) return;
                        setState(() {
                          _hasLoadError = false;
                        });
                      },
                      onLoadStop: (controller, url) async {
                        await controller.evaluateJavascript(
                          source: _notificationPolyfillScript,
                        );
                        await controller.evaluateJavascript(
                          source: _downloadBridgeScript,
                        );
                        await _maybeAutoReloginOnLoginRedirect(url);
                      },
                      onPermissionRequest: _handlePermissionRequest,
                      onDownloadStarting: _handleDownloadStart,
                      onReceivedError: (_, request, error) {
                        if (request.isForMainFrame != true) return;
                        if (error.type == WebResourceErrorType.CANCELLED) {
                          return;
                        }
                        if (!mounted) return;
                        setState(() {
                          _hasLoadError = true;
                          _errorMessage =
                              _friendlyWebError(error.description, error.type);
                        });
                      },
                      onReceivedHttpError: (_, request, errorResponse) {
                        if (request.isForMainFrame != true) return;
                        final code = errorResponse.statusCode ?? 0;
                        if (code >= 500) {
                          if (!mounted) return;
                          setState(() {
                            _hasLoadError = true;
                            _errorMessage =
                                '节点或中继服务暂时不可用（HTTP $code），请稍后重试';
                          });
                        }
                      },
                    ),
                    if (_progress > 0 && _progress < 1 && !_hasLoadError)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: LinearProgressIndicator(
                          value: _progress,
                          minHeight: 2.2,
                          backgroundColor: Colors.transparent,
                          color: const Color(0xFFF2A93B),
                        ),
                      ),
                    if (_hasLoadError) _buildErrorOverlay(),
                    if (_reauthenticating)
                      Positioned.fill(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.65),
                          child: const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(
                                  color: Color(0xFFF2A93B),
                                ),
                                SizedBox(height: 12),
                                Text(
                                  '正在清除缓存并重新连接…',
                                  style: TextStyle(color: Color(0xFFE6EDF3)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      left: currentOffset.dx,
                      top: currentOffset.dy,
                      child: GestureDetector(
                        onTap: _openControlMenu,
                        onPanStart: (_) {
                          setState(() => _isDraggingBall = true);
                        },
                        onPanUpdate: (details) {
                          setState(() {
                            final next = currentOffset + details.delta;
                            _ballOffset = Offset(
                              next.dx.clamp(_edgeMargin, maxX),
                              next.dy.clamp(_edgeMargin, maxY),
                            );
                          });
                        },
                        onPanEnd: (_) {
                          final midX = constraints.maxWidth / 2;
                          final snappedX =
                              (currentOffset.dx + _ballSize / 2) < midX
                                  ? _edgeMargin
                                  : maxX;
                          setState(() {
                            _isDraggingBall = false;
                            _ballOffset = Offset(snappedX, currentOffset.dy);
                          });
                        },
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 180),
                          opacity: _isDraggingBall ? 1.0 : 0.68,
                          child: Container(
                            width: _ballSize,
                            height: _ballSize,
                            decoration: BoxDecoration(
                              color: const Color(0xFF1D222D),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFFF2A93B)
                                    .withValues(alpha: 0.7),
                                width: 1.4,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.hub_rounded,
                              color: Color(0xFFF2A93B),
                              size: 21,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorOverlay() {
    return Positioned.fill(
      child: Container(
        color: const Color(0xFF0F1117),
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xFF1D222D),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFF2E3748)),
                ),
                child: const Icon(
                  Icons.wifi_off_rounded,
                  size: 32,
                  color: Color(0xFFFF7B72),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '工作台暂时无法连接',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFE6EDF3),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage.isEmpty ? '请检查手机网络或目标节点是否在线' : _errorMessage,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: Color(0xFF8B949E),
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.node.normalizedBaseUrl,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF6E7681),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _reloadPage,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重试加载'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFF2A93B),
                      foregroundColor: const Color(0xFF14161D),
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: const Text('切换节点'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _clearCacheAndRelogin,
                child: const Text('清除缓存并重新登录'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _friendlyWebError(String description, WebResourceErrorType type) {
    final desc = description.toLowerCase();
    if (desc.contains('err_internet_disconnected') ||
        desc.contains('err_network_changed')) {
      return '当前设备未连接网络，请检查 Wi-Fi 或移动数据';
    }
    if (desc.contains('err_name_not_resolved')) {
      return '域名无法解析，请检查节点地址是否正确';
    }
    if (desc.contains('err_connection_refused')) {
      return '目标端口拒绝连接，请确认 Swarmunity 服务已启动';
    }
    if (desc.contains('err_timed_out') ||
        type == WebResourceErrorType.TIMEOUT) {
      return '连接超时，请检查局域网或中继服务器网络';
    }
    if (desc.contains('err_cleartext_not_permitted')) {
      return '明文 HTTP 连接被拦截，请检查节点协议';
    }
    return '页面加载失败：$description';
  }
}

class _MenuActionTile extends StatelessWidget {
  const _MenuActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: const Color(0xFF232936),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 19, color: const Color(0xFFF2A93B)),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFFE6EDF3),
        ),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(fontSize: 12, color: Color(0xFF8B949E)),
      ),
      onTap: onTap,
    );
  }
}
