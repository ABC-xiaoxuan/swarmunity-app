import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/download_service.dart';
import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../widgets/top_toast.dart';

/// 单插件独立宿主容器页（对接 Swarmunity 上游 `/?plugin_only=<id>&theme=light|dark`）。
///
/// 相比整站兜底页（`WorkbenchWebViewPage`）：
/// - 原生 Apple 风格顶栏（返回、插件名、版本、刷新、系统浏览器打开）；
/// - 无悬浮控制球，不遮挡插件交互；
/// - 背景色、状态栏图标与 Web `&theme=` 参数完全同步，零黑底闪烁。
class PluginStandalonePage extends StatefulWidget {
  const PluginStandalonePage({
    super.key,
    required this.plugin,
    required this.api,
  });

  final PluginRecord plugin;
  final SwarmApiClient api;

  static String buildStandaloneUrl({
    required String baseUrl,
    required String pluginId,
    required bool isDark,
  }) {
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final theme = isDark ? 'dark' : 'light';
    return '$cleanBase/?plugin_only=${Uri.encodeComponent(pluginId)}&theme=$theme';
  }

  @override
  State<PluginStandalonePage> createState() => _PluginStandalonePageState();
}

class _PluginStandalonePageState extends State<PluginStandalonePage> {
  InAppWebViewController? _controller;
  double _progress = 0.0;
  bool _cookiesReady = false;
  bool _initialLoaded = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    if (!widget.api.node.requiresAuth) {
      _cookiesReady = true;
    } else {
      unawaited(_prepareCookies());
    }
  }

  Future<void> _prepareCookies() async {
    try {
      if (widget.api.cookieHeader.isEmpty) {
        await widget.api.reloginRelay();
      }
      await widget.api.syncCookiesToWebView();
    } catch (_) {}
    if (mounted) {
      setState(() => _cookiesReady = true);
    }
  }

  String get _targetUrl => PluginStandalonePage.buildStandaloneUrl(
        baseUrl: widget.api.baseUrl,
        pluginId: widget.plugin.id,
        isDark: MobileTheme.isDark,
      );

  Future<void> _reload() async {
    HapticFeedback.selectionClick();
    final hadError = _loadError != null;
    setState(() {
      _loadError = null;
      _progress = 0.0;
    });
    if (widget.api.node.requiresAuth) {
      if (widget.api.cookieHeader.isEmpty) {
        await widget.api.reloginRelay();
      }
      await widget.api.syncCookiesToWebView();
    }
    if (!mounted) return;
    if (!_cookiesReady) {
      setState(() => _cookiesReady = true);
      return;
    }
    final ctrl = _controller;
    if (ctrl != null) {
      final current = await ctrl.getUrl();
      final curStr = current?.toString() ?? '';
      if (hadError || curStr.isEmpty || curStr == 'about:blank') {
        final headers = widget.api.imageAuthHeaders;
        await ctrl.loadUrl(
          urlRequest: URLRequest(
            url: WebUri(_targetUrl),
            headers: headers.isNotEmpty ? headers : null,
          ),
        );
      } else {
        await ctrl.reload();
      }
    }
  }

  Future<void> _openExternal() async {
    final uri = Uri.tryParse(_targetUrl);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      TopToast.show(context, '无法调起系统浏览器', isError: true);
    }
  }

  Future<void> _handleBack() async {
    final ctrl = _controller;
    if (ctrl != null && await ctrl.canGoBack()) {
      await ctrl.goBack();
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _handleDownload(DownloadStartRequest req) async {
    final url = req.url.toString();
    final filename = (req.suggestedFilename?.trim().isNotEmpty == true)
        ? req.suggestedFilename!.trim()
        : '${widget.plugin.id}_export';
    final DownloadResult result;
    if (url.startsWith('data:')) {
      result = await DownloadService.saveDataUrl(
        url,
        suggestedFileName: filename,
      );
    } else {
      result = await DownloadService.downloadHttpUrl(
        url: url,
        suggestedFileName: filename,
        mimeType: req.mimeType,
        cookieHeader: widget.api.cookieHeader,
      );
    }
    if (mounted) {
      TopToast.show(
        context,
        result.success
            ? '已保存 ${result.fileName ?? filename}'
            : result.message,
        isError: !result.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final isDark = MobileTheme.isDark;
    final bgColor = MobileTheme.bg;
    final headers = widget.api.imageAuthHeaders;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleBack());
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: bgColor,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        ),
        child: Scaffold(
          backgroundColor: bgColor,
          appBar: AppBar(
            backgroundColor: bgColor,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            titleSpacing: 0,
            leading: IconButton(
              tooltip: '返回',
              icon: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 19,
                color: MobileTheme.text,
              ),
              onPressed: () => unawaited(_handleBack()),
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.plugin.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.text,
                        ),
                      ),
                    ),
                    if (widget.plugin.version.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5.5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: MobileTheme.bgSubtle,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          'v${widget.plugin.version}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (widget.plugin.isDesktopOnly)
                  Text(
                    '桌面宽屏插件 · 双指可缩放预览',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: MobileTheme.amber,
                    ),
                  ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: '刷新插件',
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 20,
                  color: MobileTheme.accent,
                ),
                onPressed: _reload,
              ),
              IconButton(
                tooltip: '在浏览器打开',
                icon: Icon(
                  Icons.open_in_browser_rounded,
                  size: 20,
                  color: MobileTheme.textSoft,
                ),
                onPressed: _openExternal,
              ),
            ],
            bottom: _progress > 0 && _progress < 1
                ? PreferredSize(
                    preferredSize: const Size.fromHeight(2),
                    child: LinearProgressIndicator(
                      value: _progress,
                      minHeight: 2,
                      color: MobileTheme.accent,
                      backgroundColor: Colors.transparent,
                    ),
                  )
                : null,
          ),
          body: Stack(
            children: [
              if (_cookiesReady)
                InAppWebView(
                initialUrlRequest: URLRequest(
                  url: WebUri(_targetUrl),
                  headers: headers.isNotEmpty ? headers : null,
                ),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  databaseEnabled: true,
                  transparentBackground: true,
                  thirdPartyCookiesEnabled: true,
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                  useOnDownloadStart: true,
                  allowFileAccess: true,
                  allowContentAccess: true,
                  supportZoom: widget.plugin.isDesktopOnly,
                  builtInZoomControls: widget.plugin.isDesktopOnly,
                  displayZoomControls: false,
                  useWideViewPort: widget.plugin.isDesktopOnly,
                  loadWithOverviewMode: widget.plugin.isDesktopOnly,
                  hardwareAcceleration: true,
                  useHybridComposition: true,
                ),
                onWebViewCreated: (ctrl) {
                  _controller = ctrl;
                },
                onProgressChanged: (_, p) {
                  if (!mounted) return;
                  setState(() => _progress = p / 100.0);
                },
                onLoadStop: (_, _) {
                  if (!mounted) return;
                  setState(() {
                    _initialLoaded = true;
                    _progress = 1.0;
                  });
                },
                onReceivedError: (_, req, err) {
                  if (req.isForMainFrame != true || !mounted) return;
                  setState(() {
                    _initialLoaded = true;
                    _loadError = err.description.isNotEmpty
                        ? err.description
                        : '插件页面加载失败';
                  });
                },
                onDownloadStarting: (_, req) async {
                  unawaited(_handleDownload(req));
                  return null;
                },
              ),
              if (!_initialLoaded && _loadError == null)
                ColoredBox(
                  color: bgColor,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: MobileTheme.accent,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '正在打开「${widget.plugin.name}」…',
                          style: TextStyle(
                            fontSize: 13,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_loadError != null)
                ColoredBox(
                  color: MobileTheme.bg,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: MobileTheme.bgCard,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: MobileTheme.border),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.extension_off_rounded,
                              size: 40,
                              color: MobileTheme.coral,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '无法打开插件界面',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.text,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _loadError!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                FilledButton.icon(
                                  onPressed: _reload,
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('重试'),
                                ),
                                const SizedBox(width: 10),
                                OutlinedButton.icon(
                                  onPressed: _openExternal,
                                  icon: const Icon(
                                    Icons.open_in_browser_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('浏览器打开'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
