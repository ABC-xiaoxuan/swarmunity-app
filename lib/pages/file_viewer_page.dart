import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/download_service.dart';
import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../widgets/top_toast.dart';

class FileLineRange {
  const FileLineRange({this.startLine, this.endLine});

  final int? startLine;
  final int? endLine;

  bool contains(int lineNo) {
    if (startLine == null) return false;
    final end = endLine ?? startLine!;
    return lineNo >= startLine! && lineNo <= end;
  }

  String get label {
    if (startLine == null) return '';
    if (endLine != null && endLine! > startLine!) {
      return 'L$startLine-$endLine';
    }
    return 'L$startLine';
  }
}

class MediaInspectInfo {
  const MediaInspectInfo({
    required this.path,
    required this.name,
    required this.parent,
    required this.kind,
    required this.size,
    required this.siteUrl,
    required this.width,
    required this.height,
    required this.siblings,
    required this.dirs,
    required this.files,
  });

  final String path;
  final String name;
  final String parent;
  final String kind; // text | image | hdr | dir | html | pdf | video | svg | ...
  final int size;
  final String siteUrl;
  final int? width;
  final int? height;
  final List<MediaSiblingItem> siblings;
  final List<MediaDirEntry> dirs;
  final List<MediaDirEntry> files;

  bool get isImageLike => kind == 'image' || kind == 'hdr';
  bool get isHdr =>
      kind == 'hdr' || RegExp(r'\.(exr|hdr|pfm)$', caseSensitive: false).hasMatch(name);
  bool get isMarkdown =>
      kind == 'text' &&
      RegExp(r'\.(md|markdown|mdx)$', caseSensitive: false).hasMatch(name);

  factory MediaInspectInfo.fromJson(Map<String, dynamic> json) {
    final siblings = <MediaSiblingItem>[];
    if (json['siblings'] is List) {
      for (final s in json['siblings'] as List) {
        if (s is Map) {
          final m = s.map((k, v) => MapEntry(k.toString(), v));
          final p = (m['path'] ?? '').toString().trim();
          if (p.isNotEmpty) {
            siblings.add(
              MediaSiblingItem(
                path: p,
                name: (m['name'] ?? '').toString().trim(),
                kind: (m['kind'] ?? '').toString().trim(),
              ),
            );
          }
        }
      }
    }

    final dirs = <MediaDirEntry>[];
    final files = <MediaDirEntry>[];
    final listing = json['listing'];
    if (listing is Map) {
      final rawDirs = listing['dirs'];
      if (rawDirs is List) {
        for (final d in rawDirs) {
          if (d is Map) {
            final m = d.map((k, v) => MapEntry(k.toString(), v));
            dirs.add(
              MediaDirEntry(
                path: (m['path'] ?? '').toString().trim(),
                name: (m['name'] ?? '').toString().trim(),
                kind: 'dir',
                size: (m['size'] as num?)?.toInt() ?? 0,
              ),
            );
          }
        }
      }
      final rawFiles = listing['files'];
      if (rawFiles is List) {
        for (final f in rawFiles) {
          if (f is Map) {
            final m = f.map((k, v) => MapEntry(k.toString(), v));
            files.add(
              MediaDirEntry(
                path: (m['path'] ?? '').toString().trim(),
                name: (m['name'] ?? '').toString().trim(),
                kind: (m['kind'] ?? 'file').toString().trim(),
                size: (m['size'] as num?)?.toInt() ?? 0,
              ),
            );
          }
        }
      }
    }

    final p = (json['path'] ?? '').toString().trim();
    final fallbackName = p.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).lastOrNull ?? p;

    return MediaInspectInfo(
      path: p,
      name: (json['name'] ?? '').toString().trim().isNotEmpty
          ? (json['name'] ?? '').toString().trim()
          : fallbackName,
      parent: (json['parent'] ?? '').toString().trim(),
      kind: (json['kind'] ?? 'file').toString().trim().toLowerCase(),
      size: (json['size'] as num?)?.toInt() ?? 0,
      siteUrl: (json['site_url'] ?? '').toString().trim(),
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      siblings: siblings,
      dirs: dirs,
      files: files,
    );
  }
}

class MediaSiblingItem {
  const MediaSiblingItem({
    required this.path,
    required this.name,
    required this.kind,
  });

  final String path;
  final String name;
  final String kind;
}

class MediaDirEntry {
  const MediaDirEntry({
    required this.path,
    required this.name,
    required this.kind,
    required this.size,
  });

  final String path;
  final String name;
  final String kind;
  final int size;
}

/// App 内原生文件与媒体查看器（对齐 Web `ResultViewerModal`），
/// 点击聊天气泡里的 `file://`、绝对路径、相对路径或节点附件链接时直接在 App 内打开，不跳外部浏览器。
class FileViewerPage extends StatefulWidget {
  const FileViewerPage({
    super.key,
    required this.api,
    required this.targetPath,
    this.titleHint,
    this.baseDir,
    this.fallbackDirectUrl,
    this.fallbackMime,
  });

  final SwarmApiClient api;
  final String targetPath;
  final String? titleHint;
  final String? baseDir;
  final String? fallbackDirectUrl;
  final String? fallbackMime;

  /// 判断一个 Markdown 链接是否应由 App 内文件查看器接管（而非跳转外部浏览器）。
  static bool shouldOpenInApp(String rawHref, SwarmApiClient api) {
    final href = rawHref.trim();
    if (href.isEmpty) return false;
    final lower = href.toLowerCase();

    // 明确的外部非网页协议交由系统处理
    if (lower.startsWith('mailto:') ||
        lower.startsWith('tel:') ||
        lower.startsWith('sms:') ||
        lower.startsWith('conversation://')) {
      return false;
    }

    // 1. file:// 本地文件链接 或 a2a:// 站内信附件链接
    if (lower.startsWith('file:') || lower.startsWith('a2a://')) return true;

    // 2. 外部 http/https 链接：若指向当前 Swarmunity 节点的 /api/media、/api/uploads、/api/a2a/attachments 则 App 内接管
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      final base = api.baseUrl.toLowerCase();
      if (lower.startsWith(base)) {
        final rest = lower.substring(base.length);
        if (rest.startsWith('/api/media/') ||
            rest.startsWith('/api/uploads/') ||
            rest.startsWith('/api/a2a/attachments/') ||
            rest.startsWith('/api/site/')) {
          return true;
        }
      }
      return false;
    }

    // 3. Windows 盘符路径（如 C:\... 或 D:/...）
    if (RegExp(r'^[A-Za-z]:[/\\]').hasMatch(href)) return true;

    // 4. POSIX 绝对路径（/Users/...、/Volumes/...、/api/media/...、/api/uploads/...）
    if (href.startsWith('/')) return true;

    // 5. 相对文件路径（不含协议冒号）
    if (!href.contains('://') && !href.startsWith('#')) return true;

    return false;
  }

  /// 从 `file:///path/foo.dart#L12-L30` 或 `/path/foo.dart:42` 中提取行号范围。
  static FileLineRange parseLineRange(String rawHref) {
    final s = rawHref.trim();
    final hashMatch = RegExp(r'#L(\d+)(?:-L?(\d+))?$', caseSensitive: false)
        .firstMatch(s);
    if (hashMatch != null) {
      final a = int.tryParse(hashMatch.group(1) ?? '');
      final b = int.tryParse(hashMatch.group(2) ?? '');
      return FileLineRange(startLine: a, endLine: b ?? a);
    }
    final colonMatch = RegExp(r':(\d+)(?::\d+)?$').firstMatch(s);
    if (colonMatch != null) {
      final a = int.tryParse(colonMatch.group(1) ?? '');
      return FileLineRange(startLine: a, endLine: a);
    }
    return const FileLineRange();
  }

  /// 将相对路径基于当前会话工作区 `baseDir` 规整为完整绝对路径，解决相对路径文件链接 404 问题。
  static String resolveTargetWithBaseDir(String rawHref, String? baseDir) {
    final s = rawHref.trim();
    if (s.isEmpty) return s;
    final lower = s.toLowerCase();
    if (lower.startsWith('file:') ||
        lower.startsWith('a2a://') ||
        lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        s.startsWith('/') ||
        RegExp(r'^[A-Za-z]:[/\\]').hasMatch(s)) {
      return s;
    }
    final dir = baseDir?.trim() ?? '';
    if (dir.isEmpty) return s;
    final cleanDir = dir.replaceFirst(RegExp(r'[/\\]+$'), '');
    final cleanRel = s.replaceFirst(RegExp(r'^\.[/\\]+'), '');
    final sep = cleanDir.contains('\\') && !cleanDir.contains('/') ? '\\' : '/';
    return '$cleanDir$sep$cleanRel';
  }

  /// 将链接规整为传给 `/api/media/inspect?path=` 的路径（去掉行号锚点，保留 file:// 或解出查询参数）。
  static String normalizeInspectPath(String rawHref, {String? baseDir}) {
    var s = resolveTargetWithBaseDir(rawHref, baseDir);
    // 如果是 /api/media/raw?path=... 或完整节点 URL，解出内部 path 参数
    final uri = Uri.tryParse(s);
    if (uri != null &&
        (uri.path.endsWith('/api/media/raw') ||
            uri.path.endsWith('/api/media/render') ||
            uri.path.endsWith('/api/media/inspect'))) {
      final qp = uri.queryParameters['path'];
      if (qp != null && qp.trim().isNotEmpty) {
        return qp.trim();
      }
    }
    // 去掉 #L10-L20 锚点
    final hashIdx = s.indexOf('#');
    if (hashIdx > 0) {
      s = s.substring(0, hashIdx);
    }
    return s;
  }

  /// 判断是否为直接通过 HTTP URL 展示的节点上传附件（如 `/api/uploads/xxx.png` 或 `/api/a2a/attachments/...`）。
  static bool isDirectNodeAssetUrl(String rawHref, SwarmApiClient api) {
    final lower = rawHref.trim().toLowerCase();
    if (lower.startsWith('/api/uploads/') ||
        lower.startsWith('/api/a2a/attachments/')) {
      return true;
    }
    final base = api.baseUrl.toLowerCase();
    if (lower.startsWith('$base/api/uploads/') ||
        lower.startsWith('$base/api/a2a/attachments/')) {
      return true;
    }
    return false;
  }

  @override
  State<FileViewerPage> createState() => _FileViewerPageState();
}

class _FileViewerPageState extends State<FileViewerPage> {
  late String _currentRawTarget;
  late FileLineRange _lineRange;

  MediaInspectInfo? _info;
  String? _textContent;
  bool _mdRawMode = false;
  bool _loading = true;
  bool _downloading = false;
  String? _error;

  final ScrollController _codeScrollCtrl = ScrollController();
  final TextEditingController _codeSearchCtrl = TextEditingController();
  final TextEditingController _dirSearchCtrl = TextEditingController();
  bool _codeSearchOpen = false;
  String _codeQuery = '';
  List<int> _matchLineIndices = const <int>[];
  int _activeMatchIdx = 0;
  String _dirQuery = '';
  final List<String> _pathHistory = <String>[];

  @override
  void initState() {
    super.initState();
    _currentRawTarget = widget.targetPath;
    _lineRange = FileViewerPage.parseLineRange(_currentRawTarget);
    _loadCurrent();
  }

  @override
  void dispose() {
    _codeScrollCtrl.dispose();
    _codeSearchCtrl.dispose();
    _dirSearchCtrl.dispose();
    super.dispose();
  }

  void _updateCodeSearch(String query) {
    final q = query.trim().toLowerCase();
    final raw = _textContent ?? '';
    final lines = raw.split('\n');
    final matches = <int>[];
    if (q.isNotEmpty) {
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].toLowerCase().contains(q)) {
          matches.add(i);
        }
      }
    }
    setState(() {
      _codeQuery = query;
      _matchLineIndices = matches;
      _activeMatchIdx = 0;
    });
    if (matches.isNotEmpty) {
      _jumpToCodeLine(matches.first);
    }
  }

  void _stepCodeMatch(int delta) {
    if (_matchLineIndices.isEmpty) return;
    HapticFeedback.selectionClick();
    final next =
        (_activeMatchIdx + delta) % _matchLineIndices.length;
    setState(() => _activeMatchIdx = next < 0 ? next + _matchLineIndices.length : next);
    _jumpToCodeLine(_matchLineIndices[_activeMatchIdx]);
  }

  void _jumpToCodeLine(int zeroBasedLine) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_codeScrollCtrl.hasClients) return;
      final targetOffset = (zeroBasedLine * 22.0).clamp(
        0.0,
        _codeScrollCtrl.position.maxScrollExtent,
      );
      _codeScrollCtrl.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _navigateToPath(
    String nextRawTarget, {
    bool recordHistory = true,
  }) async {
    if (recordHistory &&
        _currentRawTarget.isNotEmpty &&
        nextRawTarget != _currentRawTarget) {
      _pathHistory.add(_currentRawTarget);
      if (_pathHistory.length > 30) {
        _pathHistory.removeAt(0);
      }
    }
    _codeSearchCtrl.clear();
    _dirSearchCtrl.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _currentRawTarget = nextRawTarget;
      _lineRange = FileViewerPage.parseLineRange(nextRawTarget);
      _mdRawMode = false;
      _codeSearchOpen = false;
      _codeQuery = '';
      _matchLineIndices = const <int>[];
      _activeMatchIdx = 0;
      _dirQuery = '';
    });
    await _loadCurrent();
  }

  void _handleBack() {
    if (_codeSearchOpen) {
      setState(() {
        _codeSearchOpen = false;
        _codeSearchCtrl.clear();
        _codeQuery = '';
        _matchLineIndices = const <int>[];
        _activeMatchIdx = 0;
      });
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    if (_pathHistory.isNotEmpty) {
      final prev = _pathHistory.removeLast();
      _navigateToPath(prev, recordHistory: false);
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _loadCurrent() async {
    setState(() {
      _loading = true;
      _error = null;
      _info = null;
      _textContent = null;
    });

    // 特例：`/api/uploads/...` 或 `/api/a2a/attachments/...` 直接按直链附件展示
    if (FileViewerPage.isDirectNodeAssetUrl(_currentRawTarget, widget.api)) {
      await _loadDirectNodeAsset(
        _currentRawTarget,
        hintName: widget.titleHint,
        hintMime: widget.fallbackMime,
      );
      return;
    }

    try {
      final inspectPath = FileViewerPage.normalizeInspectPath(
        _currentRawTarget,
        baseDir: widget.baseDir,
      );
      final raw = await widget.api.inspectMedia(inspectPath);
      final info = MediaInspectInfo.fromJson(raw);

      String? text;
      if (info.kind == 'text') {
        text = await widget.api.fetchMediaText(info.path);
      } else if (info.kind == 'html' ||
          info.kind == 'pdf' ||
          info.kind == 'video' ||
          info.kind == 'svg') {
        // 中继模式下同步最新登录 Cookie 到 WebView，确保内嵌页面的 CSS/JS/视频分段不 401
        await widget.api.syncCookiesToWebView();
      }

      if (!mounted) return;
      setState(() {
        _info = info;
        _textContent = text;
        _loading = false;
      });

      // 若带行号定位且为代码模式，自动滚动到目标行附近
      if (info.kind == 'text' &&
          !info.isMarkdown &&
          _lineRange.startLine != null &&
          _lineRange.startLine! > 3) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_codeScrollCtrl.hasClients) {
            final approxOffset = ((_lineRange.startLine! - 4) * 20.5)
                .clamp(0.0, _codeScrollCtrl.position.maxScrollExtent);
            _codeScrollCtrl.jumpTo(approxOffset);
          }
        });
      }
    } catch (e) {
      // 旧版服务端尚不支持 `a2a://` URI 时自动回退到直链附件预览（图片/Markdown/代码/PDF/HTML/视频全兼容）
      final fb = widget.fallbackDirectUrl?.trim() ?? '';
      if (_currentRawTarget.toLowerCase().startsWith('a2a://') &&
          fb.isNotEmpty) {
        await _loadDirectNodeAsset(
          fb,
          hintName: widget.titleHint,
          hintMime: widget.fallbackMime,
        );
        return;
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _loadDirectNodeAsset(
    String rawUrl, {
    String? hintName,
    String? hintMime,
  }) async {
    final resolved = widget.api.resolveUrl(rawUrl);
    final name = (hintName != null && hintName.trim().isNotEmpty)
        ? hintName.trim()
        : (Uri.tryParse(resolved)?.pathSegments.lastOrNull ?? '附件');
    final lowerName = name.toLowerCase();
    final lowerMime = (hintMime ?? '').trim().toLowerCase();

    final isImg = lowerMime.startsWith('image/') && !lowerMime.contains('svg') ||
        RegExp(r'\.(png|jpe?g|webp|gif|bmp|tiff?)$').hasMatch(lowerName);
    final isSvg = lowerMime.contains('svg') || lowerName.endsWith('.svg');
    final isHtml =
        lowerMime.contains('html') || RegExp(r'\.html?$').hasMatch(lowerName);
    final isPdf = lowerMime == 'application/pdf' || lowerName.endsWith('.pdf');
    final isVideo = lowerMime.startsWith('video/') ||
        RegExp(r'\.(mp4|webm|mov|m4v)$').hasMatch(lowerName);
    final isText = lowerMime.startsWith('text/') ||
        lowerMime == 'application/json' ||
        RegExp(
          r'\.(txt|log|md|markdown|json|jsonl|csv|tsv|ya?ml|toml|ini|cfg|py|jsx?|tsx?|dart|go|rs|java|kt|swift|css|scss|c|cc|cpp|cxx|h|hpp|sh|ps1|bat|xml|sql)$',
        ).hasMatch(lowerName);

    try {
      String? text;
      String kind = 'upload_file';
      if (isImg) {
        kind = 'upload_image';
      } else if (isText) {
        kind = 'text';
        text = await widget.api.fetchDirectText(resolved);
      } else if (isHtml || isPdf || isVideo || isSvg) {
        kind = isHtml
            ? 'html'
            : isPdf
                ? 'pdf'
                : isVideo
                    ? 'video'
                    : 'svg';
        await widget.api.syncCookiesToWebView();
      }
      if (!mounted) return;
      setState(() {
        _info = MediaInspectInfo(
          path: resolved,
          name: name,
          parent: '',
          kind: kind,
          size: 0,
          siteUrl: (kind == 'html' ||
                  kind == 'pdf' ||
                  kind == 'video' ||
                  kind == 'svg')
              ? resolved
              : '',
          width: null,
          height: null,
          siblings: const <MediaSiblingItem>[],
          dirs: const <MediaDirEntry>[],
          files: const <MediaDirEntry>[],
        );
        _textContent = text;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _downloadCurrentFile() async {
    final info = _info;
    if (info == null || _downloading) return;
    setState(() => _downloading = true);
    try {
      final isDirectHttp = info.kind == 'upload_image' ||
          info.kind == 'upload_file' ||
          info.path.startsWith('http://') ||
          info.path.startsWith('https://');
      final url = isDirectHttp
          ? (info.path.contains('?')
              ? '${info.path}&download=1'
              : '${info.path}?download=1')
          : widget.api.mediaRawUrl(info.path, download: true);
      final res = await DownloadService.downloadHttpUrl(
        url: url,
        suggestedFileName: info.name,
        cookieHeader: widget.api.cookieHeader,
      );
      _toast(res.message, isError: !res.success);
    } catch (e) {
      _toast('下载失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  void _copyPath() {
    final p = _info?.path.isNotEmpty == true ? _info!.path : _currentRawTarget;
    Clipboard.setData(ClipboardData(text: p));
    _toast('已复制文件路径');
  }

  void _copyContent() {
    final txt = _textContent ?? '';
    if (txt.isEmpty) return;
    Clipboard.setData(ClipboardData(text: txt));
    _toast('已复制文件全文');
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, msg, isError: isError);
  }

  String _fmtSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final info = _info;
    final title = info?.name.isNotEmpty == true
        ? info!.name
        : (widget.titleHint?.trim().isNotEmpty == true
            ? widget.titleHint!.trim()
            : _currentRawTarget.split(RegExp(r'[/\\]')).last);

    final subtitleParts = <String>[
      if (_lineRange.label.isNotEmpty) _lineRange.label,
      if (info != null && info.size > 0) _fmtSize(info.size),
      if (info?.width != null && info?.height != null)
        '${info!.width}×${info.height}',
    ];

    return PopScope(
      canPop: !_codeSearchOpen && _pathHistory.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBack();
        }
      },
      child: Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bgElev,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        leading: IconButton(
          tooltip: _pathHistory.isNotEmpty ? '返回上一级' : '返回',
          icon: Icon(
            Icons.arrow_back_rounded,
            size: 21,
            color: MobileTheme.text,
          ),
          onPressed: _handleBack,
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: MobileTheme.text,
              ),
            ),
            if (subtitleParts.isNotEmpty || (info?.path.isNotEmpty == true))
              Text(
                subtitleParts.isNotEmpty ? subtitleParts.join(' · ') : info!.path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: MobileTheme.textMuted),
              ),
          ],
        ),
        actions: [
          if (info?.kind == 'text' && (_textContent?.isNotEmpty == true))
            IconButton(
              tooltip: _codeSearchOpen ? '关闭页内搜索' : '页内搜索',
              icon: Icon(
                _codeSearchOpen ? Icons.search_off_rounded : Icons.search_rounded,
                size: 20,
                color: _codeSearchOpen
                    ? MobileTheme.accent
                    : MobileTheme.textSoft,
              ),
              onPressed: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _codeSearchOpen = !_codeSearchOpen;
                  if (_codeSearchOpen && info?.isMarkdown == true) {
                    _mdRawMode = true;
                  }
                  if (!_codeSearchOpen) {
                    _codeSearchCtrl.clear();
                    _codeQuery = '';
                    _matchLineIndices = const <int>[];
                    _activeMatchIdx = 0;
                  }
                });
              },
            ),
          if (info?.isMarkdown == true)
            IconButton(
              tooltip: _mdRawMode ? '切回阅读视图' : '查看源码',
              icon: Icon(
                _mdRawMode ? Icons.article_outlined : Icons.code_rounded,
                size: 20,
                color: MobileTheme.accent,
              ),
              onPressed: () => setState(() => _mdRawMode = !_mdRawMode),
            ),
          if (info?.kind == 'text' && (_textContent?.isNotEmpty == true))
            IconButton(
              tooltip: '复制全文',
              icon: Icon(
                Icons.copy_all_rounded,
                size: 20,
                color: MobileTheme.textSoft,
              ),
              onPressed: _copyContent,
            ),
          if (info != null && info.kind != 'dir')
            IconButton(
              tooltip: '保存到手机下载目录',
              icon: _downloading
                  ? SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: MobileTheme.accent,
                      ),
                    )
                  : Icon(
                      Icons.download_rounded,
                      size: 20,
                      color: MobileTheme.textSoft,
                    ),
              onPressed: _downloading ? null : _downloadCurrentFile,
            ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert_rounded, color: MobileTheme.textSoft),
            color: MobileTheme.bgElev,
            onSelected: (v) {
              if (v == 'copy_path') _copyPath();
              if (v == 'parent' && info?.parent.isNotEmpty == true) {
                _navigateToPath(info!.parent);
              }
              if (v == 'refresh') _loadCurrent();
            },
            itemBuilder: (_) => <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'copy_path',
                child: Text('复制文件路径', style: TextStyle(color: MobileTheme.text)),
              ),
              if (info?.parent.isNotEmpty == true)
                PopupMenuItem<String>(
                  value: 'parent',
                  child: Text(
                    '查看所在目录',
                    style: TextStyle(color: MobileTheme.text),
                  ),
                ),
              PopupMenuItem<String>(
                value: 'refresh',
                child: Text('重新加载', style: TextStyle(color: MobileTheme.text)),
              ),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: MobileTheme.border),
        ),
      ),
      body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: MobileTheme.accent),
            const SizedBox(height: 12),
            Text(
              '正在从节点读取文件…',
              style: TextStyle(fontSize: 13, color: MobileTheme.textMuted),
            ),
          ],
        ),
      );
    }

    if (_error != null || _info == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.description_outlined,
                size: 42,
                color: MobileTheme.textMuted,
              ),
              const SizedBox(height: 12),
              Text(
                '无法在 App 内读取该文件',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _error ?? '文件不存在或无访问权限',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: MobileTheme.coral),
              ),
              const SizedBox(height: 8),
              SelectableText(
                _currentRawTarget,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  color: MobileTheme.textMuted,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    onPressed: _copyPath,
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('复制路径'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _loadCurrent,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('重试'),
                    style: FilledButton.styleFrom(
                      backgroundColor: MobileTheme.accent,
                      foregroundColor: MobileTheme.onAccent,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final info = _info!;

    // 1. Markdown 阅读视图
    if (info.isMarkdown && !_mdRawMode) {
      return _buildMarkdownReader(info);
    }

    // 2. 纯文本 / 代码阅读视图（带行号与行范围高亮）
    if (info.kind == 'text') {
      return _buildCodeViewer(info);
    }

    // 3. 图片 / HDR / 节点上传图片
    if (info.isImageLike || info.kind == 'upload_image') {
      return _buildImageViewer(info);
    }

    // 4. 目录浏览器
    if (info.kind == 'dir') {
      return _buildDirBrowser(info);
    }

    // 5. HTML / PDF / Video / SVG -> App 内置 WebView 预览（带登录态）
    if (info.kind == 'html' ||
        info.kind == 'pdf' ||
        info.kind == 'video' ||
        info.kind == 'svg') {
      return _buildEmbeddedWebPreview(info);
    }

    // 6. 其他二进制文件 -> 文件元信息 + 一键下载
    return _buildBinaryFileCard(info);
  }

  Widget _buildMarkdownReader(MediaInspectInfo info) {
    final text = _textContent ?? '';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 36),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: MobileTheme.bgCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: MobileTheme.border),
        ),
        child: MarkdownBody(
          data: text,
          selectable: true,
          contextMenuBuilder: (context, editableTextState) =>
              AdaptiveTextSelectionToolbar.editableText(
            editableTextState: editableTextState,
          ),
          softLineBreak: true,
          styleSheet: MarkdownStyleSheet(
            p: TextStyle(
              fontSize: 14.5,
              color: MobileTheme.text,
              height: 1.58,
            ),
            h1: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: MobileTheme.text,
            ),
            h2: TextStyle(
              fontSize: 17.5,
              fontWeight: FontWeight.w700,
              color: MobileTheme.text,
            ),
            h3: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: MobileTheme.accent,
            ),
            strong: TextStyle(
              fontWeight: FontWeight.w700,
              color: MobileTheme.text,
            ),
            code: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              color: MobileTheme.isDark
                  ? const Color(0xFFFFD580)
                  : const Color(0xFFB45309),
              backgroundColor: MobileTheme.codeBg,
            ),
            codeblockDecoration: BoxDecoration(
              color: MobileTheme.codeBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: MobileTheme.border),
            ),
            blockquote: TextStyle(
              fontSize: 13.8,
              color: MobileTheme.textSoft,
            ),
            blockquoteDecoration: BoxDecoration(
              color: MobileTheme.bgSubtle,
              border: Border(
                left: BorderSide(color: MobileTheme.accent, width: 3),
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            tableHead: TextStyle(
              fontWeight: FontWeight.w700,
              color: MobileTheme.text,
            ),
            tableBody: TextStyle(color: MobileTheme.textSoft),
            tableBorder: TableBorder.all(color: MobileTheme.border, width: 1),
            a: TextStyle(
              color: MobileTheme.indigo,
              decoration: TextDecoration.underline,
            ),
          ),
          onTapLink: (_, href, _) {
            if (href == null || href.trim().isEmpty) return;
            if (FileViewerPage.shouldOpenInApp(href, widget.api)) {
              // 相对路径基于当前文件父目录解析
              var target = href.trim();
              if (!target.startsWith('/') &&
                  !target.toLowerCase().startsWith('file:') &&
                  !target.toLowerCase().startsWith('http') &&
                  info.parent.isNotEmpty) {
                target = '${info.parent}/$target';
              }
              _navigateToPath(target);
              return;
            }
            final uri = Uri.tryParse(href.trim());
            if (uri != null) {
              launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          },
        ),
      ),
    );
  }

  Widget _buildCodeViewer(MediaInspectInfo info) {
    final raw = _textContent ?? '';
    final lines = raw.split('\n');
    final gutterWidth = (lines.length.toString().length * 9.0 + 18.0)
        .clamp(38.0, 68.0);
    final matchSet = _matchLineIndices.toSet();
    final activeLineIdx = _matchLineIndices.isNotEmpty
        ? _matchLineIndices[_activeMatchIdx % _matchLineIndices.length]
        : -1;

    return Column(
      children: [
        if (_codeSearchOpen)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 8),
            decoration: BoxDecoration(
              color: MobileTheme.bgElev,
              border: Border(bottom: BorderSide(color: MobileTheme.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 36,
                    child: TextField(
                      controller: _codeSearchCtrl,
                      autofocus: true,
                      style: TextStyle(fontSize: 13, color: MobileTheme.text),
                      decoration: InputDecoration(
                        hintText: '页内搜索关键字…',
                        hintStyle: TextStyle(
                          fontSize: 12.5,
                          color: MobileTheme.textMuted,
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 16,
                          color: MobileTheme.textMuted,
                        ),
                        filled: true,
                        fillColor: MobileTheme.bgCard,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 7),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onChanged: _updateCodeSearch,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  _codeQuery.trim().isEmpty
                      ? ''
                      : _matchLineIndices.isEmpty
                          ? '0/0'
                          : '${_activeMatchIdx + 1}/${_matchLineIndices.length}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w700,
                    color: _matchLineIndices.isEmpty && _codeQuery.trim().isNotEmpty
                        ? MobileTheme.coral
                        : MobileTheme.accent,
                  ),
                ),
                IconButton(
                  tooltip: '上一处',
                  visualDensity: VisualDensity.compact,
                  onPressed: _matchLineIndices.isEmpty
                      ? null
                      : () => _stepCodeMatch(-1),
                  icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
                ),
                IconButton(
                  tooltip: '下一处',
                  visualDensity: VisualDensity.compact,
                  onPressed: _matchLineIndices.isEmpty
                      ? null
                      : () => _stepCodeMatch(1),
                  icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView.builder(
            controller: _codeScrollCtrl,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(vertical: 10),
            itemCount: lines.length,
            itemBuilder: (ctx, idx) {
              final lineNo = idx + 1;
              final isActiveMatch = idx == activeLineIdx;
              final isMatch = matchSet.contains(idx);
              final highlighted = _lineRange.contains(lineNo);
              final rowBg = isActiveMatch
                  ? MobileTheme.accentBg
                  : (isMatch || highlighted)
                      ? MobileTheme.amberBg
                      : null;
              return Container(
                color: rowBg,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: gutterWidth,
                      child: Text(
                        '$lineNo',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          color: isActiveMatch
                              ? MobileTheme.accent
                              : (isMatch || highlighted)
                                  ? MobileTheme.amber
                                  : MobileTheme.textMuted,
                          fontWeight: (isActiveMatch || isMatch || highlighted)
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SelectableText(
                        lines[idx].isEmpty ? ' ' : lines[idx],
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.2,
                          color: MobileTheme.text,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildImageViewer(MediaInspectInfo info) {
    final imgUrl = info.kind == 'upload_image'
        ? info.path
        : info.isHdr
            ? widget.api.mediaRenderUrl(info.path, maxDim: 1800, tm: 'aces')
            : widget.api.mediaRawUrl(info.path);

    final imageSiblings = info.siblings
        .where((s) => s.kind == 'image' || s.kind == 'hdr')
        .toList();

    return Column(
      children: [
        Expanded(
          child: Container(
            color: MobileTheme.isDark ? Colors.black : MobileTheme.bgSubtle,
            width: double.infinity,
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 6.0,
              child: Center(
                child: Image.network(
                  imgUrl,
                  headers: widget.api.imageAuthHeaders,
                  fit: BoxFit.contain,
                  loadingBuilder: (ctx, child, progress) {
                    if (progress == null) return child;
                    return Center(
                      child: CircularProgressIndicator(
                        color: MobileTheme.accent,
                      ),
                    );
                  },
                  errorBuilder: (_, _, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.broken_image_outlined,
                        size: 40,
                        color: MobileTheme.textMuted,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '图片加载失败，可点右上角下载查看',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (imageSiblings.length > 1)
          Container(
            height: 76,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: MobileTheme.bgElev,
              border: Border(top: BorderSide(color: MobileTheme.border)),
            ),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: imageSiblings.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final s = imageSiblings[idx];
                final active = s.path == info.path;
                final thumbUrl = widget.api.mediaRenderUrl(
                  s.path,
                  maxDim: 180,
                  tm: s.kind == 'hdr' ? 'aces' : 'none',
                );
                return GestureDetector(
                  onTap: () => _navigateToPath(s.path),
                  child: Container(
                    width: 60,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: active
                            ? MobileTheme.accent
                            : MobileTheme.borderStrong,
                        width: active ? 2 : 1,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Image.network(
                      thumbUrl,
                      headers: widget.api.imageAuthHeaders,
                      cacheWidth: 180,
                      fit: BoxFit.cover,
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildDirBrowser(MediaInspectInfo info) {
    final allEntries = <MediaDirEntry>[...info.dirs, ...info.files];
    final q = _dirQuery.trim().toLowerCase();
    final entries = q.isEmpty
        ? allEntries
        : allEntries
            .where((e) => e.name.toLowerCase().contains(q))
            .toList();
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
      children: [
        if (allEntries.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SizedBox(
              height: 38,
              child: TextField(
                controller: _dirSearchCtrl,
                style: TextStyle(fontSize: 13.5, color: MobileTheme.text),
                decoration: InputDecoration(
                  hintText: '筛选当前目录文件（共 ${allEntries.length} 项）…',
                  hintStyle: TextStyle(
                    fontSize: 12.5,
                    color: MobileTheme.textMuted,
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: MobileTheme.textMuted,
                  ),
                  suffixIcon: _dirQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 15),
                          onPressed: () {
                            _dirSearchCtrl.clear();
                            setState(() => _dirQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: MobileTheme.bgCard,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (v) => setState(() => _dirQuery = v),
              ),
            ),
          ),
        if (info.parent.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: MobileTheme.bgCard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: MobileTheme.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                leading: Icon(
                  Icons.drive_folder_upload_rounded,
                  color: MobileTheme.accent,
                ),
                title: Text(
                  '返回上一级目录',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  info.parent,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
                ),
                onTap: () => _navigateToPath(info.parent),
              ),
            ),
          ),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Text(
                '当前目录为空或暂无可展示的媒体/文本文件',
                style: TextStyle(fontSize: 13, color: MobileTheme.textMuted),
              ),
            ),
          )
        else
          Material(
            color: MobileTheme.bgCard,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: MobileTheme.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: MobileTheme.border),
                  ListTile(
                    leading: Icon(
                      entries[i].kind == 'dir'
                          ? Icons.folder_rounded
                          : (entries[i].kind == 'image' ||
                                  entries[i].kind == 'hdr')
                              ? Icons.image_outlined
                              : Icons.description_outlined,
                      color: entries[i].kind == 'dir'
                          ? MobileTheme.amber
                          : MobileTheme.accent,
                    ),
                    title: Text(
                      entries[i].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: MobileTheme.text,
                      ),
                    ),
                    subtitle: entries[i].size > 0
                        ? Text(
                            _fmtSize(entries[i].size),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: MobileTheme.textMuted,
                            ),
                          )
                        : null,
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: MobileTheme.textMuted,
                    ),
                    onTap: () => _navigateToPath(entries[i].path),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildEmbeddedWebPreview(MediaInspectInfo info) {
    final targetUrl = info.siteUrl.isNotEmpty
        ? widget.api.resolveUrl(info.siteUrl)
        : widget.api.mediaRawUrl(info.path);
    final headers = widget.api.imageAuthHeaders;

    return InAppWebView(
      initialUrlRequest: URLRequest(
        url: WebUri(targetUrl),
        headers: headers.isNotEmpty ? headers : null,
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        supportZoom: true,
        builtInZoomControls: true,
        displayZoomControls: false,
        useWideViewPort: true,
        loadWithOverviewMode: true,
        transparentBackground: true,
      ),
    );
  }

  Widget _buildBinaryFileCard(MediaInspectInfo info) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: MobileTheme.bgCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: MobileTheme.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.insert_drive_file_outlined,
                size: 46,
                color: MobileTheme.accent,
              ),
              const SizedBox(height: 12),
              Text(
                info.name,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: MobileTheme.text,
                ),
              ),
              if (info.size > 0) ...[
                const SizedBox(height: 4),
                Text(
                  '文件大小：${_fmtSize(info.size)}',
                  style: TextStyle(fontSize: 12.5, color: MobileTheme.textMuted),
                ),
              ],
              const SizedBox(height: 8),
              SelectableText(
                info.path,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  color: MobileTheme.textMuted,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _copyPath,
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('复制路径'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _downloading ? null : _downloadCurrentFile,
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: Text(_downloading ? '下载中…' : '下载到手机'),
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
