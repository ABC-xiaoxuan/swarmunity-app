import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/download_service.dart';
import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../pages/file_viewer_page.dart';
import 'code_highlighter.dart';
import 'top_toast.dart';

/// 通用消息气泡（同时服务于「会话详情」与「常驻助理」），支持 Markdown 渲染、
/// 代码块一键复制、思考/工具/进度过程折叠与图片缩略图预览，全面适配浅/深色主题。
class ChatMessageBubble extends StatelessWidget {
  const ChatMessageBubble({
    super.key,
    required this.message,
    required this.api,
    this.assistantLabel = 'Agent',
    this.baseDir,
    this.workId,
    this.onQuote,
    this.onRollback,
  });

  final ChatMessage message;
  final SwarmApiClient api;
  final String assistantLabel;
  final String? baseDir;
  final String? workId;
  final ValueChanged<String>? onQuote;
  final ValueChanged<ChatMessage>? onRollback;

  /// 为 `flutter_markdown_plus` 提供新版 `material_ui` 文本选择菜单，
  /// 避免调用旧版 `flutter/material.dart` 菜单缺少本地化而触发全屏灰蒙层报错。
  static Widget markdownContextMenuBuilder(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    return AdaptiveTextSelectionToolbar.editableText(
      editableTextState: editableTextState,
    );
  }

  static const Map<String, String> _latexSymbols = <String, String>{
    r'\alpha': 'α',
    r'\beta': 'β',
    r'\gamma': 'γ',
    r'\delta': 'δ',
    r'\epsilon': 'ε',
    r'\varepsilon': 'ε',
    r'\zeta': 'ζ',
    r'\eta': 'η',
    r'\theta': 'θ',
    r'\lambda': 'λ',
    r'\mu': 'μ',
    r'\nu': 'ν',
    r'\xi': 'ξ',
    r'\pi': 'π',
    r'\rho': 'ρ',
    r'\sigma': 'σ',
    r'\tau': 'τ',
    r'\phi': 'φ',
    r'\varphi': 'φ',
    r'\chi': 'χ',
    r'\psi': 'ψ',
    r'\omega': 'ω',
    r'\Gamma': 'Γ',
    r'\Delta': 'Δ',
    r'\Theta': 'Θ',
    r'\Lambda': 'Λ',
    r'\Pi': 'Π',
    r'\Sigma': 'Σ',
    r'\Phi': 'Φ',
    r'\Psi': 'Ψ',
    r'\Omega': 'Ω',
    r'\sum': '∑',
    r'\prod': '∏',
    r'\int': '∫',
    r'\infty': '∞',
    r'\partial': '∂',
    r'\nabla': '∇',
    r'\leq': '≤',
    r'\le': '≤',
    r'\geq': '≥',
    r'\ge': '≥',
    r'\neq': '≠',
    r'\ne': '≠',
    r'\approx': '≈',
    r'\equiv': '≡',
    r'\times': '×',
    r'\cdot': '·',
    r'\div': '÷',
    r'\pm': '±',
    r'\mp': '∓',
    r'\rightarrow': '→',
    r'\to': '→',
    r'\leftarrow': '←',
    r'\Rightarrow': '⇒',
    r'\Leftarrow': '⇐',
    r'\leftrightarrow': '↔',
    r'\Leftrightarrow': '⇔',
    r'\in': '∈',
    r'\notin': '∉',
    r'\subset': '⊂',
    r'\subseteq': '⊆',
    r'\cup': '∪',
    r'\cap': '∩',
    r'\forall': '∀',
    r'\exists': '∃',
    r'\emptyset': '∅',
    r'\ldots': '…',
    r'\cdots': '⋯',
    r'\degree': '°',
  };

  static const Map<String, String> _supChars = <String, String>{
    '0': '⁰',
    '1': '¹',
    '2': '²',
    '3': '³',
    '4': '⁴',
    '5': '⁵',
    '6': '⁶',
    '7': '⁷',
    '8': '⁸',
    '9': '⁹',
    '+': '⁺',
    '-': '⁻',
    '=': '⁼',
    '(': '⁽',
    ')': '⁾',
    'n': 'ⁿ',
    'i': 'ⁱ',
  };

  static const Map<String, String> _subChars = <String, String>{
    '0': '₀',
    '1': '₁',
    '2': '₂',
    '3': '₃',
    '4': '₄',
    '5': '₅',
    '6': '₆',
    '7': '₇',
    '8': '₈',
    '9': '₉',
    '+': '₊',
    '-': '₋',
    'i': 'ᵢ',
    'j': 'ⱼ',
    'k': 'ₖ',
    'n': 'ₙ',
    'x': 'ₓ',
  };

  /// 零依赖轻量 LaTeX 数学表达式美化（不引入重型字体包，保住小体积 APK）。
  static String formatLatexReadable(String expr) {
    var out = expr.trim();
    // \frac{a}{b} -> (a)/(b)
    out = out.replaceAllMapped(
      RegExp(r'\\frac\{([^{}]+)\}\{([^{}]+)\}'),
      (m) => '(${m.group(1)})/(${m.group(2)})',
    );
    // \sqrt{x} -> √(x)
    out = out.replaceAllMapped(
      RegExp(r'\\sqrt\{([^{}]+)\}'),
      (m) => '√(${m.group(1)})',
    );
    // \text{...} / \mathrm{...} / \mathbf{...}
    out = out.replaceAllMapped(
      RegExp(r'\\(?:text|mathrm|mathbf|operatorname)\{([^{}]+)\}'),
      (m) => m.group(1) ?? '',
    );
    // 希腊字母与常见运算符
    _latexSymbols.forEach((k, v) {
      out = out.replaceAll(RegExp('${RegExp.escape(k)}(?![A-Za-z])'), v);
    });
    // 上标 ^{...} 与单字符 ^x
    out = out.replaceAllMapped(RegExp(r'\^\{([^{}]+)\}'), (m) {
      final raw = m.group(1) ?? '';
      if (raw.split('').every(_supChars.containsKey)) {
        return raw.split('').map((c) => _supChars[c]!).join();
      }
      return '^($raw)';
    });
    out = out.replaceAllMapped(RegExp(r'\^([0-9ni\+\-])'), (m) {
      final c = m.group(1) ?? '';
      return _supChars[c] ?? '^$c';
    });
    // 下标 _{...} 与单字符 _x
    out = out.replaceAllMapped(RegExp(r'_\{([^{}]+)\}'), (m) {
      final raw = m.group(1) ?? '';
      if (raw.split('').every(_subChars.containsKey)) {
        return raw.split('').map((c) => _subChars[c]!).join();
      }
      return '_($raw)';
    });
    out = out.replaceAllMapped(RegExp(r'_([0-9ijknx])'), (m) {
      final c = m.group(1) ?? '';
      return _subChars[c] ?? '_$c';
    });
    return out.replaceAll(r'\left', '').replaceAll(r'\right', '').trim();
  }

  /// 预处理 Markdown：
  /// 1. 兼容上游 `81a5646` CommonMark 尖括号路径链接 `[label](<path with spaces>)`；
  /// 2. 识别块级 `$$...$$` 与行内 `$...$` 数学公式并零依赖美化（跳过围栏代码块与行内代码）。
  static String preprocessMarkdown(String raw) {
    if (!raw.contains(r'$') && !raw.contains('](<')) return raw;
    final lines = raw.split('\n');
    final out = <String>[];
    bool inFence = false;
    bool inDisplayMath = false;
    final mathBuf = <String>[];

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        if (!inDisplayMath) {
          inFence = !inFence;
          out.add(line);
          continue;
        }
      }
      if (inFence) {
        out.add(line);
        continue;
      }
      if (inDisplayMath) {
        if (trimmed == r'$$') {
          inDisplayMath = false;
          final rendered = formatLatexReadable(mathBuf.join('\n'));
          out.add('```math');
          out.add(rendered);
          out.add('```');
          mathBuf.clear();
        } else {
          mathBuf.add(line);
        }
        continue;
      }
      if (trimmed == r'$$') {
        inDisplayMath = true;
        mathBuf.clear();
        continue;
      }
      final singleBlock = RegExp(r'^\$\$(.+)\$\$$').firstMatch(trimmed);
      if (singleBlock != null) {
        out.add('```math');
        out.add(formatLatexReadable(singleBlock.group(1) ?? ''));
        out.add('```');
        continue;
      }
      out.add(_transformInlineOutsideCode(line));
    }
    if (inDisplayMath && mathBuf.isNotEmpty) {
      out.add('```math');
      out.add(formatLatexReadable(mathBuf.join('\n')));
      out.add('```');
    }
    return out.join('\n');
  }

  static String _transformInlineOutsideCode(String line) {
    final parts = line.split('`');
    for (var i = 0; i < parts.length; i += 2) {
      var seg = parts[i];
      // 1. CommonMark 尖括号路径链接 [label](<path with spaces>) -> 对空格编码后交标准解析器
      if (seg.contains('](<')) {
        seg = seg.replaceAllMapped(
          RegExp(r'\[([^\]]+)\]\(<([^>\n]+)>\)'),
          (m) {
            final label = m.group(1) ?? '';
            final dest = (m.group(2) ?? '').trim().replaceAll(' ', '%20');
            return '[$label]($dest)';
          },
        );
      }
      // 2. 行内公式 $...$（避开货币数字如 $12.50）
      if (seg.contains(r'$')) {
        seg = seg.replaceAllMapped(
          RegExp(r'(?<!\\)\$([^\$\n]+?)(?<!\\)\$'),
          (m) {
            final inner = m.group(1) ?? '';
            if (inner.isEmpty ||
                inner.startsWith(' ') ||
                inner.endsWith(' ') ||
                RegExp(r'^\d+(?:[.,]\d+)?$').hasMatch(inner)) {
              return m.group(0) ?? '';
            }
            return '`${formatLatexReadable(inner)}`';
          },
        );
      }
      parts[i] = seg;
    }
    return parts.join('`');
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    if (message.isModeSwitch) {
      final isToCollab = message.toMode == 'collab';
      final pillColor = isToCollab ? MobileTheme.amber : MobileTheme.textMuted;
      final pillBg = isToCollab ? MobileTheme.amberBg : MobileTheme.bgSubtle;
      final pillBorder = isToCollab ? MobileTheme.amberBorder : MobileTheme.border;
      final heading = message.title.isNotEmpty
          ? message.title
          : (isToCollab ? '🔀 已转换为协作 Session' : '👤 已转换为普通 Session');
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: pillBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: pillBorder, width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                heading,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: pillColor,
                ),
              ),
              if (message.detail.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  message.detail,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: MobileTheme.textSoft,
                    height: 1.38,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final isUser = message.isUser;
    final isError = message.isError;

    final bubbleColor = isUser
        ? MobileTheme.userBubbleBg
        : isError
            ? MobileTheme.coralBg
            : MobileTheme.bgCard;
    final borderColor = isUser
        ? MobileTheme.userBubbleBorder
        : isError
            ? MobileTheme.coralBorder
            : MobileTheme.border;

    final imageUrls = _collectImageUrls();
    final nonImageFiles =
        message.files.where((f) => !f.isImage && f.name.isNotEmpty).toList();

    return RepaintBoundary(
      child: Align(
        alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onLongPress: (message.text.trim().isEmpty && onRollback == null)
              ? null
              : () => _showBubbleMenu(context),
          child: Container(
            constraints: BoxConstraints(
              maxWidth:
                  MediaQuery.of(context).size.width * (isUser ? 0.85 : 0.94),
            ),
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(16),
                topRight: const Radius.circular(16),
                bottomLeft: Radius.circular(isUser ? 16 : 5),
                bottomRight: Radius.circular(isUser ? 5 : 16),
              ),
              border: (isUser && !MobileTheme.isDark)
                  ? null
                  : Border.all(
                      color: borderColor.withValues(
                        alpha: isError ? 1.0 : 0.72,
                      ),
                      width: 0.8,
                    ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isUser
                          ? (message.speaker.isNotEmpty ? message.speaker : '你')
                          : isError
                              ? '错误'
                              : assistantLabel,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: isUser
                            ? MobileTheme.accent
                            : isError
                                ? MobileTheme.coral
                                : MobileTheme.indigo,
                      ),
                    ),
                    if (message.streaming) ...[
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 10,
                        height: 10,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: MobileTheme.accent,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '输出中…',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: MobileTheme.accent,
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (message.text.trim().isNotEmpty && onQuote != null)
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onQuote!(message.text);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          child: Icon(
                            Icons.format_quote_rounded,
                            size: 15,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                    if (message.text.trim().isNotEmpty)
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () =>
                            _copyText(context, message.text, '已复制消息全文'),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Icon(
                            Icons.copy_rounded,
                            size: 14,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                  ],
                ),
            if (message.thinking.isNotEmpty) ...[
              const SizedBox(height: 6),
              _CollapsibleBlock(
                title: '思考过程',
                icon: Icons.psychology_outlined,
                content: message.thinking,
              ),
            ],
            if (message.progressLogs.isNotEmpty) ...[
              const SizedBox(height: 6),
              _CollapsibleBlock(
                title: '过程记录（${message.progressLogs.length} 条）',
                icon: Icons.timeline_rounded,
                content: message.progressLogs.join('\n\n'),
              ),
            ],
            if (message.tools.isNotEmpty) ...[
              const SizedBox(height: 6),
              _ToolCallsBlock(
                tools: message.tools,
                api: api,
                workId: workId,
                streaming: message.streaming,
                onCopy: (txt) => _copyText(context, txt, '已复制工具详情'),
              ),
            ],
            if (imageUrls.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: imageUrls.map((url) {
                  return GestureDetector(
                    onTap: () => _openImagePreview(context, url),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        url,
                        headers: api.imageAuthHeaders,
                        width: 112,
                        height: 112,
                        cacheWidth: 336,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 112,
                          height: 80,
                          color: MobileTheme.bgSubtle,
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
            if (nonImageFiles.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: nonImageFiles.map((f) {
                  final canOpen = f.url.isNotEmpty;
                  return InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: canOpen
                        ? () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => FileViewerPage(
                                  api: api,
                                  targetPath: f.url,
                                  titleHint: f.name,
                                  fallbackDirectUrl: f.url,
                                  fallbackMime: f.mimeType,
                                ),
                              ),
                            );
                          }
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: MobileTheme.bgSubtle,
                        borderRadius: BorderRadius.circular(8),
                        border: canOpen
                            ? Border.all(
                                color: MobileTheme.accentBorder,
                                width: 0.6,
                              )
                            : null,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.attach_file_rounded,
                            size: 13,
                            color: canOpen
                                ? MobileTheme.accent
                                : MobileTheme.textMuted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            f.name,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: MobileTheme.textSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
            if (message.text.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              if (isUser)
                SelectableText(
                  message.text,
                  style: TextStyle(
                    fontSize: 14.5,
                    color: MobileTheme.text,
                    height: 1.5,
                  ),
                )
              else if (message.streaming)
                _StreamingMarkdownBody(
                  data: message.text,
                  api: api,
                  baseDir: baseDir,
                  themeKey:
                      '${MobileTheme.mode.name}_${MobileTheme.isDark ? 'd' : 'l'}',
                  onCopyCode: (code) => _copyText(context, code, '已复制代码块'),
                )
              else
                _CachedMarkdownBody(
                  data: message.text,
                  api: api,
                  baseDir: baseDir,
                  themeKey:
                      '${MobileTheme.mode.name}_${MobileTheme.isDark ? 'd' : 'l'}',
                  onCopyCode: (code) => _copyText(context, code, '已复制代码块'),
                ),
            ] else if (message.streaming) ...[
              const SizedBox(height: 6),
              Text(
                '正在思考与执行工具…',
                style: TextStyle(
                  fontSize: 13,
                  color: MobileTheme.textMuted,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ],
        ),
      ),
      ),
      ),
    );
  }

  void _showBubbleMenu(BuildContext context) {
    HapticFeedback.mediumImpact();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: MobileTheme.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: MobileTheme.textMuted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 6),
            if (message.text.trim().isNotEmpty)
              ListTile(
                leading: Icon(Icons.copy_rounded, color: MobileTheme.accent),
                title: const Text('复制消息全文'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _copyText(context, message.text, '已复制消息全文');
                },
              ),
            if (onQuote != null && message.text.trim().isNotEmpty)
              ListTile(
                leading: Icon(
                  Icons.format_quote_rounded,
                  color: MobileTheme.accent,
                ),
                title: const Text('引用此消息回复'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onQuote!(message.text);
                },
              ),
            if (onRollback != null && !message.streaming)
              ListTile(
                leading: Icon(Icons.history_rounded, color: MobileTheme.amber),
                title: const Text('回滚到此处'),
                subtitle: Text(
                  '撤回并回填输入框，或保留本条并删后续',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onRollback!(message);
                },
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  List<String> _collectImageUrls() {
    final urls = <String>[];
    for (final img in message.images) {
      if (img.url.isNotEmpty) {
        urls.add(api.resolveUrl(img.url));
      }
    }
    for (final f in message.files) {
      if (f.isImage && f.url.isNotEmpty) {
        final resolved = api.resolveUrl(f.url);
        if (!urls.contains(resolved)) {
          urls.add(resolved);
        }
      }
    }
    return urls;
  }

  void _copyText(BuildContext context, String text, String hint) {
    Clipboard.setData(ClipboardData(text: text));
    TopToast.show(
      context,
      hint,
      duration: const Duration(milliseconds: 1400),
    );
  }

  void _openImagePreview(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Center(
                child: Image.network(
                  url,
                  headers: api.imageAuthHeaders,
                  fit: BoxFit.contain,
                ),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton.filled(
                    tooltip: '保存到下载目录',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.download_rounded),
                    onPressed: () async {
                      final res = await DownloadService.downloadHttpUrl(
                        url: url,
                        cookieHeader: api.cookieHeader,
                      );
                      if (!context.mounted) return;
                      TopToast.show(
                        context,
                        res.message,
                        isError: !res.success,
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 将长 Markdown 文本按顶层空行切成独立语义块（完整保护围栏代码块与连续表格不被截断），
  /// 用于流式输出时将已完成的段落与代码块锁进缓存、仅增量重排末尾正在吐字的段落，把 O(N²) 解析压降为 O(1)。
  static List<String> splitMarkdownBlocks(String text) {
    if (text.isEmpty) return const <String>[];
    final lines = text.split('\n');
    final blocks = <String>[];
    final buf = StringBuffer();
    String? activeFence;

    void flush() {
      final chunk = buf.toString().trim();
      if (chunk.isNotEmpty) {
        blocks.add(chunk);
      }
      buf.clear();
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final trimmedLeft = line.trimLeft();

      if (activeFence == null) {
        if (trimmedLeft.startsWith('```')) {
          activeFence = '```';
        } else if (trimmedLeft.startsWith('~~~')) {
          activeFence = '~~~';
        }
      } else if (trimmedLeft.startsWith(activeFence)) {
        activeFence = null;
      }

      if (activeFence == null && line.trim().isEmpty) {
        flush();
        continue;
      }

      if (buf.isNotEmpty) buf.write('\n');
      buf.write(line);
    }
    flush();
    return blocks;
  }

  static final Map<String, MarkdownStyleSheet> _styleSheetCache =
      <String, MarkdownStyleSheet>{};

  static MarkdownStyleSheet cachedStyleSheet(String themeKey) {
    return _styleSheetCache.putIfAbsent(themeKey, () {
      return MarkdownStyleSheet(
        p: TextStyle(
          fontSize: 14.5,
          color: MobileTheme.text,
          height: 1.52,
        ),
        h1: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: MobileTheme.text,
        ),
        h2: TextStyle(
          fontSize: 16.5,
          fontWeight: FontWeight.w700,
          color: MobileTheme.text,
        ),
        h3: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: MobileTheme.accent,
        ),
        h4: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: MobileTheme.text,
        ),
        strong: TextStyle(
          fontWeight: FontWeight.w700,
          color: MobileTheme.text,
        ),
        em: TextStyle(
          fontStyle: FontStyle.italic,
          color: MobileTheme.textSoft,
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
          height: 1.48,
        ),
        blockquoteDecoration: BoxDecoration(
          color: MobileTheme.bgSubtle,
          border: Border(
            left: BorderSide(color: MobileTheme.accent, width: 3),
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        blockquotePadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 6,
        ),
        listBullet: TextStyle(
          fontSize: 14.5,
          color: MobileTheme.accent,
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: MobileTheme.border, width: 1),
          ),
        ),
        tableHead: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: MobileTheme.text,
        ),
        tableBody: TextStyle(
          fontSize: 12.5,
          color: MobileTheme.textSoft,
          height: 1.4,
        ),
        tableColumnWidth: const IntrinsicColumnWidth(),
        tableCellsPadding: const EdgeInsets.symmetric(
          horizontal: 11,
          vertical: 7,
        ),
        tableHeadCellsDecoration: BoxDecoration(
          color: MobileTheme.bgSubtle,
        ),
        tableCellsDecoration: BoxDecoration(
          color: MobileTheme.bgCard,
        ),
        tableBorder: TableBorder.all(
          color: MobileTheme.border,
          width: 0.8,
          borderRadius: BorderRadius.circular(10),
        ),
        tablePadding: const EdgeInsets.only(bottom: 4),
        a: TextStyle(
          color: MobileTheme.indigo,
          decoration: TextDecoration.underline,
        ),
      );
    });
  }
}

/// 流式输出专用按块增量渲染器：已完成的段落与代码块以内容哈希为 Key 锁定缓存不再重算，
/// 流式期间关闭高开销的 `SelectableText` 控制器（吐字结束后自动恢复可选中），彻底消除长回复吐字掉帧。
class _StreamingMarkdownBody extends StatelessWidget {
  const _StreamingMarkdownBody({
    required this.data,
    required this.api,
    required this.baseDir,
    required this.themeKey,
    required this.onCopyCode,
  });

  final String data;
  final SwarmApiClient api;
  final String? baseDir;
  final String themeKey;
  final ValueChanged<String> onCopyCode;

  @override
  Widget build(BuildContext context) {
    final blocks = ChatMessageBubble.splitMarkdownBlocks(data);
    if (blocks.length <= 1) {
      return _CachedMarkdownBody(
        data: data,
        api: api,
        baseDir: baseDir,
        themeKey: themeKey,
        selectable: false,
        onCopyCode: onCopyCode,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < blocks.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i < blocks.length - 1 ? 8 : 0),
            child: _CachedMarkdownBody(
              key: i < blocks.length - 1
                  ? ValueKey<String>('sblk_${i}_${blocks[i].hashCode}')
                  : const ValueKey<String>('sblk_tail'),
              data: blocks[i],
              api: api,
              baseDir: baseDir,
              themeKey: themeKey,
              selectable: false,
              onCopyCode: onCopyCode,
            ),
          ),
      ],
    );
  }
}

/// 记忆化 Markdown 子树缓存：仅当 `data`、`baseDir`、`selectable` 或主题改变时重建 `MarkdownBody`，
/// 避免流式输出或页面局部刷新时对屏幕上所有历史 AI 气泡反复重新解析 Markdown AST。
class _CachedMarkdownBody extends StatefulWidget {
  const _CachedMarkdownBody({
    super.key,
    required this.data,
    required this.api,
    required this.baseDir,
    required this.themeKey,
    this.selectable = true,
    required this.onCopyCode,
  });

  final String data;
  final SwarmApiClient api;
  final String? baseDir;
  final String themeKey;
  final bool selectable;
  final ValueChanged<String> onCopyCode;

  @override
  State<_CachedMarkdownBody> createState() => _CachedMarkdownBodyState();
}

class _CachedMarkdownBodyState extends State<_CachedMarkdownBody> {
  Widget? _cached;
  String? _cachedData;
  String? _cachedBaseDir;
  String? _cachedThemeKey;
  bool? _cachedSelectable;

  @override
  Widget build(BuildContext context) {
    if (_cached == null ||
        _cachedData != widget.data ||
        _cachedBaseDir != widget.baseDir ||
        _cachedThemeKey != widget.themeKey ||
        _cachedSelectable != widget.selectable) {
      _cachedData = widget.data;
      _cachedBaseDir = widget.baseDir;
      _cachedThemeKey = widget.themeKey;
      _cachedSelectable = widget.selectable;
      _cached = MarkdownBody(
        data: ChatMessageBubble.preprocessMarkdown(widget.data),
        selectable: widget.selectable,
        contextMenuBuilder: ChatMessageBubble.markdownContextMenuBuilder,
        softLineBreak: true,
        builders: <String, MarkdownElementBuilder>{
          'pre': _CodeBlockBuilder(onCopy: widget.onCopyCode),
        },
        styleSheet: ChatMessageBubble.cachedStyleSheet(widget.themeKey),
        onTapLink: (text, href, _) {
          if (href == null || href.trim().isEmpty) return;
          var cleaned = href.trim();
          if (cleaned.startsWith('<') &&
              cleaned.endsWith('>') &&
              cleaned.length >= 2) {
            cleaned = cleaned.substring(1, cleaned.length - 1).trim();
          }
          if (cleaned.contains('%20') && !cleaned.startsWith('http')) {
            try {
              cleaned = Uri.decodeFull(cleaned);
            } catch (_) {}
          }
          if (FileViewerPage.shouldOpenInApp(cleaned, widget.api)) {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => FileViewerPage(
                  api: widget.api,
                  targetPath: cleaned,
                  titleHint: text,
                  baseDir: widget.baseDir,
                ),
              ),
            );
            return;
          }
          final resolved = Uri.tryParse(cleaned);
          if (resolved != null) {
            launchUrl(resolved, mode: LaunchMode.externalApplication);
          }
        },
      );
    }
    return _cached!;
  }
}

class _CodeBlockBuilder extends MarkdownElementBuilder {
  _CodeBlockBuilder({required this.onCopy});

  final void Function(String code) onCopy;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.textContent.trimRight();
    var language = '';
    if (element.children != null && element.children!.isNotEmpty) {
      final first = element.children!.first;
      if (first is md.Element) {
        final cls = first.attributes['class'] ?? '';
        if (cls.startsWith('language-')) {
          language = cls.substring('language-'.length);
        }
      }
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: MobileTheme.codeBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: MobileTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: MobileTheme.codeHeaderBg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(9)),
            ),
            child: Row(
              children: [
                Text(
                  language.isEmpty ? 'code' : language,
                  style: TextStyle(
                    fontSize: 11,
                    color: MobileTheme.textMuted,
                    fontFamily: 'monospace',
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => onCopy(code),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.copy_rounded,
                          size: 13,
                          color: MobileTheme.accent,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '复制代码',
                          style: TextStyle(
                            fontSize: 11,
                            color: MobileTheme.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(10),
            child: SelectableText.rich(
              CodeHighlighter.highlight(
                code: code,
                language: language,
                isDark: MobileTheme.isDark,
                baseStyle: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.2,
                  color: MobileTheme.text,
                  height: 1.45,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CollapsibleBlock extends StatefulWidget {
  const _CollapsibleBlock({
    required this.title,
    required this.icon,
    required this.content,
  });

  final String title;
  final IconData icon;
  final String content;

  @override
  State<_CollapsibleBlock> createState() => _CollapsibleBlockState();
}

class _CollapsibleBlockState extends State<_CollapsibleBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: MobileTheme.bgSubtle,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: MobileTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                children: [
                  Icon(widget.icon, size: 13, color: MobileTheme.textMuted),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textSoft,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  if (_expanded)
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: widget.content));
                        TopToast.show(
                          context,
                          '已复制过程记录',
                          duration: const Duration(milliseconds: 1300),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        child: Icon(
                          Icons.copy_rounded,
                          size: 13,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: MobileTheme.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: SelectableText(
                  widget.content,
                  style: TextStyle(
                    fontSize: 12,
                    color: MobileTheme.textSoft,
                    height: 1.45,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 可展开且支持单条点击查看详细入参/输出的工具调用分组（对齐上游 `tool-detail` 弹窗）。
class _ToolCallsBlock extends StatefulWidget {
  const _ToolCallsBlock({
    required this.tools,
    required this.api,
    this.workId,
    required this.streaming,
    required this.onCopy,
  });

  final List<ToolCallInfo> tools;
  final SwarmApiClient api;
  final String? workId;
  final bool streaming;
  final ValueChanged<String> onCopy;

  @override
  State<_ToolCallsBlock> createState() => _ToolCallsBlockState();
}

class _ToolCallsBlockState extends State<_ToolCallsBlock> {
  bool _expanded = false;

  void _openToolDetail(ToolCallInfo tool) {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ToolDetailSheet(
        tool: tool,
        api: widget.api,
        workId: widget.workId,
        onCopy: widget.onCopy,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.streaming
        ? '工具调用（${widget.tools.length} 次 · ${widget.tools.last.title}）'
        : '工具调用（${widget.tools.length} 次 · 点击查看详情）';
    return Container(
      decoration: BoxDecoration(
        color: MobileTheme.bgSubtle,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: MobileTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(9),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    Icons.build_circle_outlined,
                    size: 14,
                    color: MobileTheme.textMuted,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 16,
                    color: MobileTheme.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                itemCount: widget.tools.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (_, idx) {
                  final t = widget.tools[idx];
                  final canOpen =
                      t.detail.isNotEmpty ||
                      ((widget.workId?.isNotEmpty ?? false) && t.canInspect);
                  return Material(
                    color: MobileTheme.bgCard,
                    borderRadius: BorderRadius.circular(8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: canOpen ? () => _openToolDetail(t) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: MobileTheme.text,
                                ),
                              ),
                            ),
                            if (t.status.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5.5,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: t.status == 'error' ||
                                          t.status == 'failed'
                                      ? MobileTheme.coralBg
                                      : MobileTheme.bgSubtle,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  t.status,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: t.status == 'error' ||
                                            t.status == 'failed'
                                        ? MobileTheme.coral
                                        : MobileTheme.textMuted,
                                  ),
                                ),
                              ),
                            ],
                            if (canOpen) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 15,
                                color: MobileTheme.accent,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _ToolDetailSheet extends StatefulWidget {
  const _ToolDetailSheet({
    required this.tool,
    required this.api,
    this.workId,
    required this.onCopy,
  });

  final ToolCallInfo tool;
  final SwarmApiClient api;
  final String? workId;
  final ValueChanged<String> onCopy;

  @override
  State<_ToolDetailSheet> createState() => _ToolDetailSheetState();
}

class _ToolDetailSheetState extends State<_ToolDetailSheet> {
  String _detailText = '';
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _detailText = widget.tool.detail;
    if (_detailText.isEmpty &&
        (widget.workId?.isNotEmpty ?? false) &&
        widget.tool.id.isNotEmpty) {
      _fetchRemote();
    }
  }

  Future<void> _fetchRemote() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final text = await widget.api.fetchManagedToolDetail(
        widget.workId!,
        widget.tool.id,
      );
      if (!mounted) return;
      setState(() {
        _detailText = text.trim();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: MobileTheme.textMuted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.tool.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: MobileTheme.text,
                      ),
                    ),
                  ),
                  if (_detailText.isNotEmpty)
                    IconButton(
                      tooltip: '复制工具详情',
                      onPressed: () => widget.onCopy(_detailText),
                      icon: Icon(
                        Icons.copy_rounded,
                        size: 18,
                        color: MobileTheme.accent,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: MobileTheme.codeBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: MobileTheme.border),
                  ),
                  child: _loading
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: CircularProgressIndicator(),
                          ),
                        )
                      : _error != null
                          ? Text(
                              '未获取到完整工具详情（当前引擎或历史缓存可能未保存）：$_error',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: MobileTheme.textMuted,
                              ),
                            )
                          : SingleChildScrollView(
                              child: SelectableText(
                                _detailText.isNotEmpty
                                    ? _detailText
                                    : '该工具调用暂无额外输出详情（状态：${widget.tool.status.isNotEmpty ? widget.tool.status : '已完成'}）',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  color: MobileTheme.text,
                                  height: 1.48,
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
