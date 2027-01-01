import 'dart:convert';

/// 通用第三方插件移动端宿主桥接与自适应样式生成器。
///
/// 设计原则：
/// - 零侵入第三方插件源码，覆盖任意符合 Swarmunity 规范的社区插件；
/// - 可随时一键关闭「手机适配样式」切回「原比例双指缩放」，避免与极个别特殊绝对定位布局冲突；
/// - 自动接管 `blob:` / `data:` 导出下载、本地文件链接、网页通知与剪贴板，同时向社区作者暴露标准 `window.SwarmunityApp` 桥。
class PluginHostBridge {
  PluginHostBridge._();

  static const String handlerName = 'swarmunityBridge';
  static const String styleElementId = '__swarmunity_mobile_adapt_css';

  /// 轻量移动端兜底样式：
  /// 1. 防止电脑宽屏弹窗撑破手机视口；
  /// 2. 弹窗/面板自动贴合手机宽度并开启顺滑纵向滚动；
  /// 3. 宽表格、图片、画布自适应或局部横向滚动，不破坏外层排版。
  static String buildResponsiveCss({required bool isDark}) {
    final scrollThumb = isDark ? 'rgba(255,255,255,0.22)' : 'rgba(0,0,0,0.18)';
    return '''
html, body, #root {
  max-width: 100vw !important;
  overflow-x: hidden !important;
  box-sizing: border-box !important;
  -webkit-text-size-adjust: 100%;
}
*, *::before, *::after {
  box-sizing: border-box;
}
.plugin-only-shell {
  max-width: 100vw !important;
  min-height: 100dvh !important;
  padding-bottom: max(18px, env(safe-area-inset-bottom)) !important;
}
[role="dialog"],
.modal,
.modal-card,
.modal-dialog,
.modal-content,
.overlay-card,
.plugin-modal,
.plugin-panel,
[class*="modal-card"],
[class*="modal-panel"],
[class*="modal-box"],
[class*="dialog-card"],
[class*="drawer-panel"] {
  max-width: calc(100vw - 12px) !important;
  max-height: 92dvh !important;
  overflow-y: auto !important;
  -webkit-overflow-scrolling: touch !important;
}
img, video {
  max-width: 100% !important;
  height: auto;
}
canvas {
  max-width: 100% !important;
}
pre, code {
  max-width: 100% !important;
  overflow-x: auto !important;
}
table {
  display: block;
  max-width: 100%;
  overflow-x: auto;
  -webkit-overflow-scrolling: touch;
}
::-webkit-scrollbar {
  width: 4px;
  height: 4px;
}
::-webkit-scrollbar-thumb {
  background: $scrollThumb;
  border-radius: 999px;
}
''';
  }

  /// 生成可幂等执行的宿主引导脚本：
  /// - 注入/移除自适应样式（`window.__SWARMUNITY_APP_SET_FIT__(bool)`）
  /// - 拦截 `blob:` / `data:` 导出下载，直接转交 Flutter `DownloadService`
  /// - 拦截本地路径链接，转交 `FileViewerPage` 原生打开
  /// - 代理 `Notification` 到 Android 系统通知
  /// - 暴露 `window.SwarmunityApp` 供第三方插件主动增强体验
  /// - 延迟检测是否属于非弹窗型插件（仅停留在空提示卡）
  static String buildBootstrapJs({
    required String pluginId,
    required bool fitMobile,
    required bool isDark,
  }) {
    final cssJson = jsonEncode(buildResponsiveCss(isDark: isDark));
    final pidJson = jsonEncode(pluginId);
    final styleIdJson = jsonEncode(styleElementId);
    final handlerJson = jsonEncode(handlerName);
    final themeJson = jsonEncode(isDark ? 'dark' : 'light');
    final fitLiteral = fitMobile ? 'true' : 'false';

    return '''
(function() {
  var STYLE_ID = $styleIdJson;
  var CSS_TEXT = $cssJson;
  var HANDLER = $handlerJson;
  var PLUGIN_ID = $pidJson;
  var THEME = $themeJson;

  function sendBridge(payload) {
    try {
      if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
        return window.flutter_inappwebview.callHandler(HANDLER, payload);
      }
    } catch (_) {}
    return Promise.resolve(null);
  }

  function applyFitCss(enabled) {
    try {
      var existing = document.getElementById(STYLE_ID);
      if (enabled) {
        if (!existing) {
          existing = document.createElement('style');
          existing.id = STYLE_ID;
          (document.head || document.documentElement).appendChild(existing);
        }
        existing.textContent = CSS_TEXT;
        document.documentElement.setAttribute('data-swarmunity-app-fit', '1');
      } else {
        if (existing && existing.parentNode) existing.parentNode.removeChild(existing);
        document.documentElement.setAttribute('data-swarmunity-app-fit', '0');
      }
    } catch (_) {}
  }

  window.__SWARMUNITY_APP_SET_FIT__ = applyFitCss;
  applyFitCss($fitLiteral);

  if (window.__SWARMUNITY_APP_BRIDGE_INSTALLED__) {
    return;
  }
  window.__SWARMUNITY_APP_BRIDGE_INSTALLED__ = true;

  function inferFilename(suggested, mime) {
    var clean = String(suggested || '').trim();
    if (clean) return clean;
    var ext = 'bin';
    if (mime) {
      if (mime.indexOf('png') >= 0) ext = 'png';
      else if (mime.indexOf('jpeg') >= 0 || mime.indexOf('jpg') >= 0) ext = 'jpg';
      else if (mime.indexOf('webp') >= 0) ext = 'webp';
      else if (mime.indexOf('svg') >= 0) ext = 'svg';
      else if (mime.indexOf('html') >= 0) ext = 'html';
      else if (mime.indexOf('json') >= 0) ext = 'json';
      else if (mime.indexOf('csv') >= 0) ext = 'csv';
      else if (mime.indexOf('markdown') >= 0 || mime.indexOf('plain') >= 0) ext = 'txt';
      else if (mime.indexOf('pdf') >= 0) ext = 'pdf';
    }
    return PLUGIN_ID + '_' + Date.now() + '.' + ext;
  }

  function relayBlobOrDataUrl(href, suggestedName) {
    if (!href) return false;
    if (href.indexOf('data:') === 0) {
      var mimeMatch = /^data:([^;,]+)/i.exec(href);
      var mime = mimeMatch ? mimeMatch[1] : 'application/octet-stream';
      sendBridge({
        type: 'download_data_url',
        dataUrl: href,
        fileName: inferFilename(suggestedName, mime),
        mimeType: mime
      });
      return true;
    }
    if (href.indexOf('blob:') === 0) {
      fetch(href)
        .then(function(res) { return res.blob(); })
        .then(function(blob) {
          var reader = new FileReader();
          reader.onloadend = function() {
            var dataUrl = typeof reader.result === 'string' ? reader.result : '';
            if (dataUrl) {
              sendBridge({
                type: 'download_data_url',
                dataUrl: dataUrl,
                fileName: inferFilename(suggestedName, blob.type),
                mimeType: blob.type || 'application/octet-stream'
              });
            }
          };
          reader.readAsDataURL(blob);
        })
        .catch(function() {
          sendBridge({ type: 'toast', message: '导出文件读取失败，请重试', isError: true });
        });
      return true;
    }
    return false;
  }

  function looksLikeLocalFileHref(href) {
    if (!href) return false;
    var s = String(href).trim();
    if (/^file:\\/\\//i.test(s)) return true;
    if (/^[a-zA-Z]:[\\\\/]/.test(s)) return true;
    if (s.indexOf('/Users/') === 0 || s.indexOf('/Volumes/') === 0 || s.indexOf('/home/') === 0) return true;
    return false;
  }

  // 1) 拦截动态创建的 <a download href="blob:/data:">.click()
  try {
    var origAnchorClick = HTMLAnchorElement.prototype.click;
    HTMLAnchorElement.prototype.click = function() {
      try {
        var href = this.getAttribute('href') || this.href || '';
        var dl = this.getAttribute('download');
        if ((dl !== null || href.indexOf('blob:') === 0 || href.indexOf('data:') === 0) &&
            (href.indexOf('blob:') === 0 || href.indexOf('data:') === 0)) {
          if (relayBlobOrDataUrl(href, dl)) return;
        }
      } catch (_) {}
      return origAnchorClick.apply(this, arguments);
    };
  } catch (_) {}

  // 2) 拦截页面内点击的下载链接或本地文件路径链接
  document.addEventListener('click', function(ev) {
    try {
      var el = ev.target;
      while (el && el.tagName !== 'A') el = el.parentElement;
      if (!el) return;
      var rawHref = el.getAttribute('href') || '';
      var absHref = el.href || rawHref;
      var dl = el.getAttribute('download');
      if (absHref.indexOf('blob:') === 0 || absHref.indexOf('data:') === 0) {
        ev.preventDefault();
        ev.stopPropagation();
        relayBlobOrDataUrl(absHref, dl);
        return;
      }
      if (looksLikeLocalFileHref(rawHref) || looksLikeLocalFileHref(absHref)) {
        ev.preventDefault();
        ev.stopPropagation();
        sendBridge({ type: 'open_file', path: looksLikeLocalFileHref(rawHref) ? rawHref : absHref });
        return;
      }
    } catch (_) {}
  }, true);

  // 3) 剪贴板非 HTTPS 局域网兜底
  try {
    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      var origWriteText = navigator.clipboard.writeText.bind(navigator.clipboard);
      navigator.clipboard.writeText = function(text) {
        return origWriteText(text).catch(function() {
          return sendBridge({ type: 'copy_text', text: String(text || '') });
        });
      };
    } else if (navigator.clipboard) {
      navigator.clipboard.writeText = function(text) {
        return sendBridge({ type: 'copy_text', text: String(text || '') });
      };
    }
  } catch (_) {}

  // 4) 网页 Notification 代理到 Android 系统通知
  try {
    function AppNotification(title, options) {
      options = options || {};
      sendBridge({
        type: 'notify',
        title: String(title || PLUGIN_ID),
        body: String(options.body || '')
      });
    }
    AppNotification.permission = 'granted';
    AppNotification.requestPermission = function(cb) {
      if (typeof cb === 'function') cb('granted');
      return Promise.resolve('granted');
    };
    window.Notification = AppNotification;
  } catch (_) {}

  // 5) 暴露标准可选原生桥（供第三方插件作者按需调用）
  window.SwarmunityApp = Object.freeze({
    isApp: true,
    platform: 'android',
    pluginId: PLUGIN_ID,
    theme: THEME,
    copy: function(text) {
      return sendBridge({ type: 'copy_text', text: String(text || '') });
    },
    toast: function(message, isError) {
      return sendBridge({ type: 'toast', message: String(message || ''), isError: !!isError });
    },
    haptic: function(style) {
      return sendBridge({ type: 'haptic', style: String(style || 'light') });
    },
    notify: function(title, body) {
      return sendBridge({ type: 'notify', title: String(title || ''), body: String(body || '') });
    },
    saveDataUrl: function(dataUrl, fileName) {
      return relayBlobOrDataUrl(String(dataUrl || ''), fileName);
    },
    openFile: function(path) {
      return sendBridge({ type: 'open_file', path: String(path || '') });
    },
    openAssistant: function(prompt) {
      return sendBridge({ type: 'open_assistant', prompt: String(prompt || '') });
    },
    openSession: function(workId) {
      return sendBridge({ type: 'open_session', workId: String(workId || '') });
    },
    openFullWeb: function() {
      return sendBridge({ type: 'open_full_web' });
    },
    close: function() {
      return sendBridge({ type: 'close' });
    }
  });

  // 6) 检测非弹窗型插件：2.4s 后若仍只有空提示背景卡、无实际业务 DOM，通知宿主展示兜底引导
  setTimeout(function() {
    try {
      var shell = document.querySelector('.plugin-only-shell');
      if (!shell) return;
      var hint = shell.querySelector('.plugin-only-backdrop-hint');
      if (!hint) return;
      var hasOverlayDom = false;
      var children = shell.children;
      for (var i = 0; i < children.length; i++) {
        var child = children[i];
        if (child === hint) continue;
        var rect = child.getBoundingClientRect();
        if (rect.width > 12 && rect.height > 12) {
          hasOverlayDom = true;
          break;
        }
      }
      if (!hasOverlayDom) {
        var dialogs = document.querySelectorAll('[role="dialog"], .modal, .modal-backdrop, .overlay-card');
        for (var j = 0; j < dialogs.length; j++) {
          var dr = dialogs[j].getBoundingClientRect();
          if (dr.width > 12 && dr.height > 12) {
            hasOverlayDom = true;
            break;
          }
        }
      }
      if (!hasOverlayDom) {
        sendBridge({ type: 'empty_overlay_hint' });
      }
    } catch (_) {}
  }, 2400);
})();
''';
  }
}
