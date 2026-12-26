import 'package:material_ui/material_ui.dart';

/// 零依赖轻量单遍线性扫描代码着色器（`O(n)` 时间复杂度，无正则回溯卡顿），
/// 覆盖 Dart / Python / JS / TS / JSON / Bash / Kotlin / Java / Go / Rust / YAML / SQL。
class CodeHighlighter {
  CodeHighlighter._();

  /// 超大文本（> 16 KB）直接退回纯色，避免长日志气泡占用过多 Span 内存。
  static const int _maxHighlightLength = 16384;

  static const Set<String> _commonKeywords = <String>{
    'if', 'else', 'elif', 'for', 'while', 'do', 'switch', 'case', 'default',
    'break', 'continue', 'return', 'try', 'catch', 'finally', 'throw', 'throws',
    'raise', 'except', 'with', 'as', 'in', 'is', 'not', 'and', 'or', 'pass',
    'def', 'lambda', 'class', 'struct', 'enum', 'interface', 'extends',
    'implements', 'mixin', 'trait', 'impl', 'fn', 'func', 'function', 'async',
    'await', 'yield', 'sync', 'import', 'export', 'from', 'package', 'library',
    'part', 'show', 'hide', 'const', 'final', 'var', 'let', 'val', 'mut',
    'static', 'late', 'required', 'override', 'abstract', 'sealed', 'open',
    'private', 'public', 'protected', 'internal', 'external', 'factory', 'new',
    'this', 'super', 'self', 'void', 'fun', 'object', 'companion', 'data',
    'when', 'defer', 'go', 'chan', 'select', 'type', 'pub', 'mod', 'use',
    'match', 'where', 'ref', 'move', 'unsafe', 'typedef', 'get', 'set',
    'echo', 'fi', 'then', 'done', 'esac', 'local', 'readonly', 'exit',
    'SELECT', 'FROM', 'WHERE', 'JOIN', 'LEFT', 'RIGHT', 'INNER', 'ON', 'AS',
    'GROUP', 'BY', 'ORDER', 'LIMIT', 'INSERT', 'INTO', 'VALUES', 'UPDATE',
    'SET', 'DELETE', 'CREATE', 'TABLE', 'INDEX', 'AND', 'OR', 'NOT', 'NULL',
  };

  static const Set<String> _literals = <String>{
    'true', 'false', 'null', 'nil', 'None', 'True', 'False', 'undefined', 'NaN',
  };

  static const Set<String> _builtinTypes = <String>{
    'int', 'double', 'num', 'bool', 'boolean', 'float', 'long', 'short', 'byte',
    'char', 'str', 'string', 'String', 'Object', 'dynamic', 'List', 'Map',
    'Set', 'Future', 'Stream', 'Widget', 'BuildContext', 'State', 'Color',
    'Duration', 'DateTime', 'Uint8List', 'ByteArray', 'Any', 'Unit', 'Number',
    'Boolean', 'Array', 'Promise', 'Record', 'Partial', 'Option', 'Result',
    'Vec', 'Box', 'usize', 'i32', 'i64', 'u32', 'u64', 'f32', 'f64', 'error',
  };

  static bool _usesHashComment(String lang) {
    return const <String>{
      'py', 'python', 'sh', 'bash', 'zsh', 'shell', 'yaml', 'yml', 'toml',
      'ruby', 'rb', 'perl', 'r', 'dockerfile', 'makefile', 'conf', 'ini',
    }.contains(lang);
  }

  static bool _usesSqlComment(String lang) => lang == 'sql';

  static TextSpan highlight({
    required String code,
    required String language,
    required bool isDark,
    required TextStyle baseStyle,
  }) {
    if (code.isEmpty || code.length > _maxHighlightLength) {
      return TextSpan(text: code, style: baseStyle);
    }

    final lang = language.trim().toLowerCase();
    final isJson = lang == 'json' || lang == 'jsonc';
    final hashComment = _usesHashComment(lang);
    final sqlComment = _usesSqlComment(lang);

    final keywordStyle = baseStyle.copyWith(
      color: isDark ? const Color(0xFFFF7AB2) : const Color(0xFF9B2393),
      fontWeight: FontWeight.w600,
    );
    final stringStyle = baseStyle.copyWith(
      color: isDark ? const Color(0xFFFF8170) : const Color(0xFFC41A16),
    );
    final keyStyle = baseStyle.copyWith(
      color: isDark ? const Color(0xFF6BDFFF) : const Color(0xFF0B4F79),
    );
    final commentStyle = baseStyle.copyWith(
      color: isDark ? const Color(0xFF7F8C98) : const Color(0xFF6A737D),
      fontStyle: FontStyle.italic,
    );
    final numberStyle = baseStyle.copyWith(
      color: isDark ? const Color(0xFFD9C97C) : const Color(0xFF1C00CF),
    );
    final typeStyle = baseStyle.copyWith(
      color: isDark ? const Color(0xFF5DD8FF) : const Color(0xFF0F68A0),
    );
    final annotationStyle = baseStyle.copyWith(
      color: isDark ? const Color(0xFFFD8F3F) : const Color(0xFF643820),
    );

    final spans = <TextSpan>[];
    final plainBuf = StringBuffer();
    final len = code.length;
    var i = 0;

    void flushPlain() {
      if (plainBuf.isNotEmpty) {
        spans.add(TextSpan(text: plainBuf.toString()));
        plainBuf.clear();
      }
    }

    bool isIdentStart(int c) =>
        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;
    bool isIdentPart(int c) =>
        isIdentStart(c) || (c >= 48 && c <= 57);
    bool isDigit(int c) => c >= 48 && c <= 57;

    while (i < len) {
      final c = code.codeUnitAt(i);
      final next = i + 1 < len ? code.codeUnitAt(i + 1) : -1;

      // 1. Line comments: //, #, --
      if ((c == 47 && next == 47) ||
          (hashComment && c == 35) ||
          (sqlComment && c == 45 && next == 45)) {
        flushPlain();
        final start = i;
        while (i < len && code.codeUnitAt(i) != 10) {
          i++;
        }
        spans.add(TextSpan(text: code.substring(start, i), style: commentStyle));
        continue;
      }

      // 2. Block comments: /* ... */
      if (c == 47 && next == 42) {
        flushPlain();
        final start = i;
        i += 2;
        while (i + 1 < len &&
            !(code.codeUnitAt(i) == 42 && code.codeUnitAt(i + 1) == 47)) {
          i++;
        }
        i = (i + 2 <= len) ? i + 2 : len;
        spans.add(TextSpan(text: code.substring(start, i), style: commentStyle));
        continue;
      }

      // 3. Strings: "...", '...', `...`
      if (c == 34 || c == 39 || c == 96) {
        flushPlain();
        final quote = c;
        final start = i;
        i++;
        while (i < len) {
          final ch = code.codeUnitAt(i);
          if (ch == 92 && i + 1 < len) {
            i += 2;
            continue;
          }
          if (ch == quote) {
            i++;
            break;
          }
          if (ch == 10 && quote != 96) {
            break;
          }
          i++;
        }
        final token = code.substring(start, i);
        // JSON key detection: "key" followed by optional whitespace and ':'
        var isJsonKey = false;
        if (isJson && quote == 34) {
          var look = i;
          while (look < len &&
              (code.codeUnitAt(look) == 32 || code.codeUnitAt(look) == 9)) {
            look++;
          }
          if (look < len && code.codeUnitAt(look) == 58) {
            isJsonKey = true;
          }
        }
        spans.add(
          TextSpan(text: token, style: isJsonKey ? keyStyle : stringStyle),
        );
        continue;
      }

      // 4. Annotations / Decorators: @override, @dataclass
      if (c == 64 && next != -1 && isIdentStart(next)) {
        flushPlain();
        final start = i;
        i++;
        while (i < len && isIdentPart(code.codeUnitAt(i))) {
          i++;
        }
        spans.add(
          TextSpan(text: code.substring(start, i), style: annotationStyle),
        );
        continue;
      }

      // 5. Numbers (int / float / hex)
      if (isDigit(c) && (i == 0 || !isIdentPart(code.codeUnitAt(i - 1)))) {
        flushPlain();
        final start = i;
        if (c == 48 && (next == 120 || next == 88)) {
          i += 2;
          while (i < len &&
              (isDigit(code.codeUnitAt(i)) ||
                  (code.codeUnitAt(i) >= 65 && code.codeUnitAt(i) <= 70) ||
                  (code.codeUnitAt(i) >= 97 && code.codeUnitAt(i) <= 102))) {
            i++;
          }
        } else {
          while (i < len &&
              (isDigit(code.codeUnitAt(i)) ||
                  code.codeUnitAt(i) == 46 ||
                  code.codeUnitAt(i) == 95)) {
            i++;
          }
        }
        spans.add(TextSpan(text: code.substring(start, i), style: numberStyle));
        continue;
      }

      // 6. Identifiers, keywords, literals, types
      if (isIdentStart(c)) {
        final start = i;
        i++;
        while (i < len && isIdentPart(code.codeUnitAt(i))) {
          i++;
        }
        final word = code.substring(start, i);
        if (_literals.contains(word)) {
          flushPlain();
          spans.add(TextSpan(text: word, style: numberStyle));
        } else if (!isJson && _commonKeywords.contains(word)) {
          flushPlain();
          spans.add(TextSpan(text: word, style: keywordStyle));
        } else if (!isJson &&
            (_builtinTypes.contains(word) ||
                (word.length >= 2 &&
                    word.codeUnitAt(0) >= 65 &&
                    word.codeUnitAt(0) <= 90 &&
                    word.codeUnitAt(1) >= 97 &&
                    word.codeUnitAt(1) <= 122))) {
          flushPlain();
          spans.add(TextSpan(text: word, style: typeStyle));
        } else {
          plainBuf.write(word);
        }
        continue;
      }

      plainBuf.writeCharCode(c);
      i++;
    }

    flushPlain();
    return TextSpan(style: baseStyle, children: spans);
  }
}
