import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/download_service.dart';
import '../core/mobile_theme.dart';
import '../core/notification_service.dart';
import '../core/plugin_host_bridge.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../widgets/top_toast.dart';
import 'file_viewer_page.dart';

/// 通用第三方插件独立宿主容器页（对接 Swarmunity 上游 `/?plugin_only=<id>&theme=light|dark`）。
///
/// 相比裸 WebView，提供零侵入的通用移动端适配能力：
/// - 默认给普通社区插件注入轻量移动端适配样式，支持顶栏一键在「适配 / 缩放」之间无缝切换；
/// - 注入统一原生桥接：自动接管 `blob:`/`data:` 文件导出保存、本地路径改用原生查看器、网页通知转系统通知、剪贴板兜底与标准 `window.SwarmunityApp`；
/// - 针对同时带助理技能的插件提供顶栏一键「找清禾」，针对非弹窗型插件自动提示并支持一键切到完整网页工作台。
class PluginStandalonePage extends StatefulWidget {
  const PluginStandalonePage({
    super.key,
    required this.plugin,
    required this.api,
    this.assistantName = '清禾',
    this.isPinned = false,
    this.onTogglePin,
    this.onUseWithAssistant,
    this.onOpenSessionById,
    this.onOpenFullWeb,
  });

  final PluginRecord plugin;
  final SwarmApiClient api;
  final String assistantName;
  final bool isPinned;
  final Future<bool?> Function()? onTogglePin;
  final Future<void> Function(String? customPrompt)? onUseWithAssistant;
  final Future<void> Function(String workId)? onOpenSessionById;
  final Future<void> Function()? onOpenFullWeb;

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
  late bool _fitMobile;
  late bool _pinned;
  bool _showNonModalHint = false;

  @override
  void initState() {
    super.initState();
    _fitMobile = !widget.plugin.isDesktopOnly;
    _pinned = widget.isPinned;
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

  InAppWebViewSettings _buildWebViewSettings(bool fitMobile) {
    final allowZoom = !fitMobile;
    return InAppWebViewSettings(
      javaScriptEnabled: true,
      domStorageEnabled: true,
      databaseEnabled: true,
      transparentBackground: true,
      thirdPartyCookiesEnabled: true,
      mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
      useOnDownloadStart: true,
      useShouldOverrideUrlLoading: true,
      allowFileAccess: true,
      allowContentAccess: true,
      supportZoom: allowZoom,
      builtInZoomControls: allowZoom,
      displayZoomControls: false,
      useWideViewPort: allowZoom,
      loadWithOverviewMode: allowZoom,
      hardwareAcceleration: true,
      useHybridComposition: true,
    );
  }

  Future<void> _injectHostBridge() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    try {
      await ctrl.evaluateJavascript(
        source: PluginHostBridge.buildBootstrapJs(
          pluginId: widget.plugin.id,
          fitMobile: _fitMobile,
          isDark: MobileTheme.isDark,
        ),
      );
    } catch (_) {}
  }

  Future<void> _toggleFitMode() async {
    HapticFeedback.selectionClick();
    final next = !_fitMobile;
    setState(() => _fitMobile = next);
    final ctrl = _controller;
    if (ctrl != null) {
      try {
        await ctrl.setSettings(settings: _buildWebViewSettings(next));
        await ctrl.evaluateJavascript(
          source:
              'if (typeof window.__SWARMUNITY_APP_SET_FIT__ === "function") { window.__SWARMUNITY_APP_SET_FIT__(${next ? 'true' : 'false'}); }',
        );
      } catch (_) {}
    }
    if (mounted) {
      TopToast.show(
        context,
        next ? '已切换至手机自适应排版' : '已切换至原比例视图（双指可缩放）',
      );
    }
  }

  Future<void> _handleTogglePin() async {
    final fn = widget.onTogglePin;
    if (fn == null) return;
    HapticFeedback.selectionClick();
    final result = await fn();
    if (result != null && mounted) {
      setState(() => _pinned = result);
    }
  }

  Future<void> _handleBridgePayload(dynamic raw) async {
    if (!mounted || raw is! Map) return;
    final payload = raw.map((k, v) => MapEntry(k.toString(), v));
    final type = (payload['type'] as String?)?.trim() ?? '';
    switch (type) {
      case 'download_data_url':
        final dataUrl = (payload['dataUrl'] as String?) ?? '';
        final fileName = (payload['fileName'] as String?)?.trim().isNotEmpty == true
            ? (payload['fileName'] as String).trim()
            : '${widget.plugin.id}_export';
        if (dataUrl.isEmpty) return;
        final res = await DownloadService.saveDataUrl(
          dataUrl,
          suggestedFileName: fileName,
        );
        if (mounted) {
          TopToast.show(
            context,
            res.success ? '已保存到下载：${res.fileName ?? fileName}' : res.message,
            isError: !res.success,
          );
        }
        break;
      case 'open_file':
        final path = (payload['path'] as String?)?.trim() ?? '';
        if (path.isEmpty) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => FileViewerPage(
              api: widget.api,
              targetPath: path,
            ),
          ),
        );
        break;
      case 'copy_text':
        final text = (payload['text'] as String?) ?? '';
        if (text.isEmpty) return;
        await Clipboard.setData(ClipboardData(text: text));
        HapticFeedback.lightImpact();
        if (mounted) {
          TopToast.show(context, '已复制到剪贴板');
        }
        break;
      case 'toast':
        final msg = (payload['message'] as String?)?.trim() ?? '';
        if (msg.isNotEmpty && mounted) {
          TopToast.show(context, msg, isError: payload['isError'] == true);
        }
        break;
      case 'haptic':
        final style = (payload['style'] as String?)?.trim() ?? 'light';
        if (style == 'medium') {
          HapticFeedback.mediumImpact();
        } else if (style == 'selection') {
          HapticFeedback.selectionClick();
        } else {
          HapticFeedback.lightImpact();
        }
        break;
      case 'notify':
        final title = (payload['title'] as String?)?.trim().isNotEmpty == true
            ? (payload['title'] as String).trim()
            : widget.plugin.name;
        final body = (payload['body'] as String?)?.trim() ?? '';
        unawaited(
          NotificationService.showSystemNotification(
            title: title,
            body: body.isNotEmpty ? body : '来自插件「${widget.plugin.name}」的提醒',
            dedupKey:
                'plugin_${widget.plugin.id}_${DateTime.now().millisecondsSinceEpoch ~/ 3000}',
          ),
        );
        break;
      case 'open_assistant':
        final prompt = (payload['prompt'] as String?)?.trim();
        if (widget.onUseWithAssistant != null) {
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
          await widget.onUseWithAssistant!(
            prompt != null && prompt.isNotEmpty ? prompt : null,
          );
        }
        break;
      case 'open_session':
        final workId = (payload['workId'] as String?)?.trim() ?? '';
        if (workId.isNotEmpty && widget.onOpenSessionById != null) {
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
          await widget.onOpenSessionById!(workId);
        }
        break;
      case 'open_full_web':
        await _openInFullWeb();
        break;
      case 'close':
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
        break;
      case 'empty_overlay_hint':
        if (mounted && !_showNonModalHint) {
          setState(() => _showNonModalHint = true);
        }
        break;
      default:
        break;
    }
  }

  Future<void> _reload() async {
    HapticFeedback.selectionClick();
    final hadError = _loadError != null;
    setState(() {
      _loadError = null;
      _progress = 0.0;
      _showNonModalHint = false;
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

  Future<void> _openInFullWeb() async {
    final fn = widget.onOpenFullWeb;
    if (fn == null) {
      await _openExternal();
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    await fn();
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
    } else if (url.startsWith('blob:')) {
      // 由前端 bridge 拦截转为 dataUrl；若仍落入原生回调则提示使用页面导出重试
      if (mounted) {
        TopToast.show(context, '正在尝试通过插件导出桥保存文件…');
      }
      return;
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
            ? '已保存到下载：${result.fileName ?? filename}'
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
                          fontSize: 16,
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
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  _fitMobile ? '手机自适应排版' : '原比例视图 · 双指可缩放',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: _fitMobile
                        ? MobileTheme.textMuted
                        : MobileTheme.amber,
                  ),
                ),
              ],
            ),
            actions: [
              // 手机适配 / 原比例缩放 一键切换
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: InkWell(
                  onTap: _toggleFitMode,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _fitMobile
                          ? MobileTheme.accentBg
                          : MobileTheme.amberBg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: _fitMobile
                            ? MobileTheme.accentBorder
                            : MobileTheme.amberBorder,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _fitMobile
                              ? Icons.smartphone_rounded
                              : Icons.zoom_out_map_rounded,
                          size: 13,
                          color: _fitMobile
                              ? MobileTheme.accent
                              : MobileTheme.amber,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          _fitMobile ? '适配' : '缩放',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _fitMobile
                                ? MobileTheme.accent
                                : MobileTheme.amber,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.plugin.hasAssistant &&
                  widget.onUseWithAssistant != null)
                IconButton(
                  tooltip: '找${widget.assistantName}调用此插件',
                  icon: Icon(
                    Icons.auto_awesome_rounded,
                    size: 19,
                    color: MobileTheme.jade,
                  ),
                  onPressed: () async {
                    if (Navigator.of(context).canPop()) {
                      Navigator.of(context).pop();
                    }
                    await widget.onUseWithAssistant!(null);
                  },
                ),
              PopupMenuButton<String>(
                tooltip: '更多操作',
                icon: Icon(
                  Icons.more_horiz_rounded,
                  size: 21,
                  color: MobileTheme.textSoft,
                ),
                color: MobileTheme.bgCard,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                onSelected: (action) {
                  switch (action) {
                    case 'reload':
                      unawaited(_reload());
                      break;
                    case 'pin':
                      unawaited(_handleTogglePin());
                      break;
                    case 'full_web':
                      unawaited(_openInFullWeb());
                      break;
                    case 'browser':
                      unawaited(_openExternal());
                      break;
                  }
                },
                itemBuilder: (_) => <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'reload',
                    child: Row(
                      children: [
                        Icon(
                          Icons.refresh_rounded,
                          size: 17,
                          color: MobileTheme.accent,
                        ),
                        const SizedBox(width: 8),
                        const Text('刷新插件'),
                      ],
                    ),
                  ),
                  if (widget.onTogglePin != null)
                    PopupMenuItem<String>(
                      value: 'pin',
                      child: Row(
                        children: [
                          Icon(
                            _pinned
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            size: 17,
                            color: MobileTheme.amber,
                          ),
                          const SizedBox(width: 8),
                          Text(_pinned ? '取消工作台置顶' : '置顶到工作台'),
                        ],
                      ),
                    ),
                  if (widget.onOpenFullWeb != null)
                    PopupMenuItem<String>(
                      value: 'full_web',
                      child: Row(
                        children: [
                          Icon(
                            Icons.web_asset_rounded,
                            size: 17,
                            color: MobileTheme.textSoft,
                          ),
                          const SizedBox(width: 8),
                          const Text('在完整网页工作台打开'),
                        ],
                      ),
                    ),
                  PopupMenuItem<String>(
                    value: 'browser',
                    child: Row(
                      children: [
                        Icon(
                          Icons.open_in_browser_rounded,
                          size: 17,
                          color: MobileTheme.textSoft,
                        ),
                        const SizedBox(width: 8),
                        const Text('用系统浏览器打开'),
                      ],
                    ),
                  ),
                ],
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
                  initialSettings: _buildWebViewSettings(_fitMobile),
                  onWebViewCreated: (ctrl) {
                    _controller = ctrl;
                    ctrl.addJavaScriptHandler(
                      handlerName: PluginHostBridge.handlerName,
                      callback: (args) {
                        if (args.isNotEmpty) {
                          unawaited(_handleBridgePayload(args.first));
                        }
                        return true;
                      },
                    );
                  },
                  onProgressChanged: (_, p) {
                    if (!mounted) return;
                    setState(() => _progress = p / 100.0);
                  },
                  onLoadStop: (_, _) {
                    unawaited(_injectHostBridge());
                    if (!mounted) return;
                    setState(() {
                      _initialLoaded = true;
                      _progress = 1.0;
                    });
                  },
                  shouldOverrideUrlLoading: (_, action) async {
                    final raw = action.request.url?.toString() ?? '';
                    if (raw.isEmpty) return NavigationActionPolicy.ALLOW;
                    if (raw.startsWith('data:')) {
                      unawaited(
                        DownloadService.saveDataUrl(
                          raw,
                          suggestedFileName: '${widget.plugin.id}_export',
                        ).then((res) {
                          if (mounted) {
                            TopToast.show(
                              this.context,
                              res.success
                                  ? '已保存到下载：${res.fileName ?? widget.plugin.id}'
                                  : res.message,
                              isError: !res.success,
                            );
                          }
                        }),
                      );
                      return NavigationActionPolicy.CANCEL;
                    }
                    if (FileViewerPage.shouldOpenInApp(raw, widget.api)) {
                      if (mounted) {
                        unawaited(
                          Navigator.of(this.context).push<void>(
                            MaterialPageRoute<void>(
                              builder: (_) => FileViewerPage(
                                api: widget.api,
                                targetPath: raw,
                              ),
                            ),
                          ),
                        );
                      }
                      return NavigationActionPolicy.CANCEL;
                    }
                    return NavigationActionPolicy.ALLOW;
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
              if (_showNonModalHint && _loadError == null)
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 14,
                  child: SafeArea(
                    top: false,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
                      decoration: BoxDecoration(
                        color: MobileTheme.bgCard,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: MobileTheme.amberBorder),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.12),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 17,
                            color: MobileTheme.amber,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '该插件可能附着在主界面卡片上，未提供独立弹窗',
                              style: TextStyle(
                                fontSize: 12,
                                color: MobileTheme.text,
                                height: 1.35,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          TextButton(
                            onPressed: _openInFullWeb,
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            child: const Text(
                              '完整网页',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 26,
                              minHeight: 26,
                            ),
                            icon: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: MobileTheme.textMuted,
                            ),
                            onPressed: () =>
                                setState(() => _showNonModalHint = false),
                          ),
                        ],
                      ),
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
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              alignment: WrapAlignment.center,
                              children: [
                                FilledButton.icon(
                                  onPressed: _reload,
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('重试'),
                                ),
                                if (widget.onOpenFullWeb != null)
                                  OutlinedButton.icon(
                                    onPressed: _openInFullWeb,
                                    icon: const Icon(
                                      Icons.web_asset_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('完整网页'),
                                  ),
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
