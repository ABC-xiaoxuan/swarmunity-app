import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/swarm_models.dart';
import 'node_storage.dart';

/// 支持的主题外观模式：默认 Apple 纯净浅色，支持宣纸暖浅、墨曜深色、跟随系统。
enum AppThemeMode {
  appleLight('apple_light', 'Apple 浅色', '纯净冷灰底与纯白卡片，清晰通透'),
  paperLight('paper_light', '宣纸暖浅', '对齐网页版暖米白纸感，温和护眼'),
  obsidianDark('obsidian_dark', '墨曜深色', '对齐网页版深邃暗夜配色'),
  system('system', '跟随系统', '浅色用 Apple 浅色，深色用墨曜深色');

  const AppThemeMode(this.storageValue, this.label, this.description);

  final String storageValue;
  final String label;
  final String description;

  static AppThemeMode fromStorage(String? raw) {
    for (final v in AppThemeMode.values) {
      if (v.storageValue == raw) return v;
    }
    return AppThemeMode.appleLight;
  }
}

class AppPalette {
  const AppPalette({
    required this.isDark,
    required this.bg,
    required this.bgElev,
    required this.bgCard,
    required this.bgCardHover,
    required this.bgSubtle,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textSoft,
    required this.textMuted,
    required this.amber,
    required this.amberBg,
    required this.amberBorder,
    required this.jade,
    required this.jadeBg,
    required this.jadeBorder,
    required this.coral,
    required this.coralBg,
    required this.coralBorder,
    required this.indigo,
    required this.indigoBg,
    required this.indigoBorder,
    required this.openCode,
    required this.openCodeBg,
    required this.openCodeBorder,
    required this.onAccent,
    required this.userBubbleBg,
    required this.userBubbleBorder,
    required this.codeBg,
    required this.codeHeaderBg,
    required this.shadowColor,
  });

  final bool isDark;
  final Color bg;
  final Color bgElev;
  final Color bgCard;
  final Color bgCardHover;
  final Color bgSubtle;
  final Color border;
  final Color borderStrong;
  final Color text;
  final Color textSoft;
  final Color textMuted;
  final Color amber;
  final Color amberBg;
  final Color amberBorder;
  final Color jade;
  final Color jadeBg;
  final Color jadeBorder;
  final Color coral;
  final Color coralBg;
  final Color coralBorder;
  final Color indigo;
  final Color indigoBg;
  final Color indigoBorder;
  final Color openCode;
  final Color openCodeBg;
  final Color openCodeBorder;
  final Color onAccent;
  final Color userBubbleBg;
  final Color userBubbleBorder;
  final Color codeBg;
  final Color codeHeaderBg;
  final Color shadowColor;

  /// Apple iOS / macOS 纯净浅色主题（默认）。
  static const AppPalette appleLight = AppPalette(
    isDark: false,
    bg: Color(0xFFF2F2F7), // iOS systemGroupedBackground
    bgElev: Color(0xFFFFFFFF),
    bgCard: Color(0xFFFFFFFF),
    bgCardHover: Color(0xFFF7F7FA),
    bgSubtle: Color(0xFFE5E5EA), // iOS systemGray5
    border: Color(0x1F3C3C43), // rgba(60, 60, 67, 0.12)
    borderStrong: Color(0x383C3C43), // rgba(60, 60, 67, 0.22)
    text: Color(0xFF1C1C1E), // iOS label
    textSoft: Color(0xFF3A3A3C), // iOS secondaryLabel
    textMuted: Color(0xFF8E8E93), // iOS systemGray
    amber: Color(0xFFD97706),
    amberBg: Color(0x1AD97706),
    amberBorder: Color(0x52D97706),
    jade: Color(0xFF16A34A),
    jadeBg: Color(0x1816A34A),
    jadeBorder: Color(0x4D16A34A),
    coral: Color(0xFFFF3B30), // Apple systemRed
    coralBg: Color(0x1AFF3B30),
    coralBorder: Color(0x52FF3B30),
    indigo: Color(0xFF007AFF), // Apple systemBlue
    indigoBg: Color(0x18007AFF),
    indigoBorder: Color(0x4D007AFF),
    openCode: Color(0xFF7C3AED),
    openCodeBg: Color(0x167C3AED),
    openCodeBorder: Color(0x477C3AED),
    onAccent: Color(0xFFFFFFFF),
    userBubbleBg: Color(0xFFEAF3FF),
    userBubbleBorder: Color(0x4D007AFF),
    codeBg: Color(0xFFF5F5F8),
    codeHeaderBg: Color(0xFFECECF2),
    shadowColor: Color(0x12000000),
  );

  /// Swarmunity 网页版原装「宣纸暖浅」主题。
  static const AppPalette paperLight = AppPalette(
    isDark: false,
    bg: Color(0xFFF5F2EB),
    bgElev: Color(0xFFFBF9F4),
    bgCard: Color(0xFFFFFFFF),
    bgCardHover: Color(0xFFFCFBF8),
    bgSubtle: Color(0xFFEFEAE0),
    border: Color(0x17181D26),
    borderStrong: Color(0x2E181D26),
    text: Color(0xFF181D26),
    textSoft: Color(0xFF434D5E),
    textMuted: Color(0xFF727D91),
    amber: Color(0xFFB86F09),
    amberBg: Color(0x1CD98612),
    amberBorder: Color(0x61D98612),
    jade: Color(0xFF0F8A65),
    jadeBg: Color(0x1A0F8A65),
    jadeBorder: Color(0x520F8A65),
    coral: Color(0xFFC93838),
    coralBg: Color(0x1AC93838),
    coralBorder: Color(0x59C93838),
    indigo: Color(0xFF4F57D6),
    indigoBg: Color(0x1A4F57D6),
    indigoBorder: Color(0x4D4F57D6),
    openCode: Color(0xFF6D4AFF),
    openCodeBg: Color(0x186D4AFF),
    openCodeBorder: Color(0x4D6D4AFF),
    onAccent: Color(0xFFFFFFFF),
    userBubbleBg: Color(0xFFFBF3E4),
    userBubbleBorder: Color(0x59B86F09),
    codeBg: Color(0xFFF3EFE6),
    codeHeaderBg: Color(0xFFE9E3D7),
    shadowColor: Color(0x14181D26),
  );

  /// Swarmunity 网页版原装「墨曜深色」主题。
  static const AppPalette obsidianDark = AppPalette(
    isDark: true,
    bg: Color(0xFF0B0E13),
    bgElev: Color(0xFF121721),
    bgCard: Color(0xFF161C27),
    bgCardHover: Color(0xFF1B2331),
    bgSubtle: Color(0xFF0F131B),
    border: Color(0x14FFFFFF),
    borderStrong: Color(0x26FFFFFF),
    text: Color(0xFFEEF1F6),
    textSoft: Color(0xFFB2BCCB),
    textMuted: Color(0xFF768399),
    amber: Color(0xFFF2A93B),
    amberBg: Color(0x1FF2A93B),
    amberBorder: Color(0x61F2A93B),
    jade: Color(0xFF34D399),
    jadeBg: Color(0x1F34D399),
    jadeBorder: Color(0x5734D399),
    coral: Color(0xFFF87171),
    coralBg: Color(0x21F87171),
    coralBorder: Color(0x66F87171),
    indigo: Color(0xFF8B95FF),
    indigoBg: Color(0x218B95FF),
    indigoBorder: Color(0x5C8B95FF),
    openCode: Color(0xFFC6B3FF),
    openCodeBg: Color(0x1F835BDD),
    openCodeBorder: Color(0x59835BDD),
    onAccent: Color(0xFF121212),
    userBubbleBg: Color(0xFF1D2433),
    userBubbleBorder: Color(0x52F2A93B),
    codeBg: Color(0xFF0D1117),
    codeHeaderBg: Color(0xFF141A24),
    shadowColor: Color(0x55000000),
  );
}

/// 全局响应式主题控制器（支持 Apple 浅色 / 宣纸暖浅 / 墨曜深色 / 跟随系统实时切换）。
class MobileTheme {
  MobileTheme._();

  static final ValueNotifier<AppThemeMode> modeNotifier =
      ValueNotifier<AppThemeMode>(AppThemeMode.appleLight);

  static AppPalette _current = AppPalette.appleLight;

  static AppThemeMode get mode => modeNotifier.value;
  static AppPalette get current => _current;

  /// 在需要随主题动态刷新的页面顶部调用一次 `MobileTheme.watch(context)`，
  /// 即可通过 InheritedWidget 依赖在切换主题时立即触发所有路由页重绘。
  static AppPalette watch(BuildContext context) {
    Theme.of(context);
    return _current;
  }

  static Future<void> loadSaved(NodeStorage storage) async {
    final saved = await storage.getThemeMode();
    applyMode(saved);
  }

  static Future<void> setMode(AppThemeMode mode, {NodeStorage? storage}) async {
    applyMode(mode);
    if (storage != null) {
      await storage.setThemeMode(mode);
    }
  }

  static void applyMode(AppThemeMode mode) {
    _current = _resolvePalette(mode);
    modeNotifier.value = mode;
    applySystemOverlay();
  }

  static void refreshForSystemBrightness() {
    if (modeNotifier.value == AppThemeMode.system) {
      _current = _resolvePalette(AppThemeMode.system);
      // 触发监听刷新
      modeNotifier.value = AppThemeMode.appleLight;
      modeNotifier.value = AppThemeMode.system;
      applySystemOverlay();
    }
  }

  static AppPalette _resolvePalette(AppThemeMode mode) {
    return switch (mode) {
      AppThemeMode.appleLight => AppPalette.appleLight,
      AppThemeMode.paperLight => AppPalette.paperLight,
      AppThemeMode.obsidianDark => AppPalette.obsidianDark,
      AppThemeMode.system =>
        PlatformDispatcher.instance.platformBrightness == Brightness.dark
            ? AppPalette.obsidianDark
            : AppPalette.appleLight,
    };
  }

  static void applySystemOverlay() {
    final p = _current;
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: p.bg,
        statusBarIconBrightness: p.isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: p.isDark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: p.bgElev,
        systemNavigationBarIconBrightness:
            p.isDark ? Brightness.light : Brightness.dark,
      ),
    );
  }

  static ThemeData buildMaterialTheme() {
    final p = _current;
    final seed = p.isDark ? p.amber : p.indigo;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: p.isDark ? Brightness.dark : Brightness.light,
      surface: p.bgCard,
    ).copyWith(
      primary: p.isDark ? p.amber : p.indigo,
      onPrimary: p.onAccent,
      surface: p.bgCard,
      onSurface: p.text,
      outline: p.borderStrong,
      error: p.coral,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: p.isDark ? Brightness.dark : Brightness.light,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: p.bg,
      canvasColor: p.bgElev,
      cardColor: p.bgCard,
      dividerColor: p.border,
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.isDark ? const Color(0xFF262D3B) : const Color(0xFF1C1C1E),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
        behavior: SnackBarBehavior.floating,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.bgElev,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          color: p.text,
          fontSize: 16.5,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: TextStyle(
          color: p.textSoft,
          fontSize: 13.5,
          height: 1.45,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.isDark ? p.bgSubtle : p.bgCard,
        hintStyle: TextStyle(color: p.textMuted),
        labelStyle: TextStyle(color: p.textSoft),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: p.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: p.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(
            color: p.isDark ? p.amber : p.indigo,
            width: 1.5,
          ),
        ),
      ),
    );
  }

  // 动态颜色快捷入口（保持与原代码 100% 兼容）
  static bool get isDark => _current.isDark;
  static Color get bg => _current.bg;
  static Color get bgElev => _current.bgElev;
  static Color get bgCard => _current.bgCard;
  static Color get bgCardHover => _current.bgCardHover;
  static Color get bgSubtle => _current.bgSubtle;

  static Color get border => _current.border;
  static Color get borderStrong => _current.borderStrong;

  static Color get text => _current.text;
  static Color get textSoft => _current.textSoft;
  static Color get textMuted => _current.textMuted;

  static Color get amber => _current.amber;
  static Color get amberBg => _current.amberBg;
  static Color get amberBorder => _current.amberBorder;

  static Color get jade => _current.jade;
  static Color get jadeBg => _current.jadeBg;
  static Color get jadeBorder => _current.jadeBorder;

  static Color get coral => _current.coral;
  static Color get coralBg => _current.coralBg;
  static Color get coralBorder => _current.coralBorder;

  static Color get indigo => _current.indigo;
  static Color get indigoBg => _current.indigoBg;
  static Color get indigoBorder => _current.indigoBorder;

  static Color get openCode => _current.openCode;
  static Color get openCodeBg => _current.openCodeBg;
  static Color get openCodeBorder => _current.openCodeBorder;

  /// 主按钮强调色：Apple 浅色用系统蓝，深色与宣纸用琥珀金。
  static Color get accent => isDark ? amber : indigo;
  static Color get accentBg => isDark ? amberBg : indigoBg;
  static Color get accentBorder => isDark ? amberBorder : indigoBorder;
  static Color get onAccent => _current.onAccent;

  static Color get userBubbleBg => _current.userBubbleBg;
  static Color get userBubbleBorder => _current.userBubbleBorder;
  static Color get codeBg => _current.codeBg;
  static Color get codeHeaderBg => _current.codeHeaderBg;
  static Color get shadowColor => _current.shadowColor;

  static Color stateDotColor(String state) {
    return switch (state) {
      'waiting_approval' => amber,
      'waiting_input' => jade,
      'running' => indigo,
      'error' => coral,
      'manual' => openCode,
      _ => textMuted,
    };
  }

  /// 是否属于需要视觉高亮区分的活跃/待处理状态。
  static bool isHighlightedState(String state) {
    return switch (state) {
      'running' || 'waiting_input' || 'waiting_approval' || 'error' => true,
      _ => false,
    };
  }

  /// 会话状态胶囊的前景文字色与胶囊背景色。
  static (Color fg, Color bg) statePillColors(String state) {
    return switch (state) {
      'running' => (indigo, indigoBg),
      'waiting_input' => (jade, jadeBg),
      'waiting_approval' => (amber, amberBg),
      'error' => (coral, coralBg),
      'manual' => (openCode, openCodeBg),
      _ => (textMuted, bgSubtle),
    };
  }

  /// 会话列表卡片的不透明淡色底（使用 alphaBlend 混合至 bgCard，防止滑出操作条透底）。
  static Color stateTintCardBg(String state) {
    final tintAlpha = isDark ? 0.11 : 0.055;
    return switch (state) {
      'running' => Color.alphaBlend(indigo.withValues(alpha: tintAlpha), bgCard),
      'waiting_input' =>
        Color.alphaBlend(jade.withValues(alpha: isDark ? 0.10 : 0.05), bgCard),
      'waiting_approval' =>
        Color.alphaBlend(amber.withValues(alpha: isDark ? 0.12 : 0.06), bgCard),
      'error' =>
        Color.alphaBlend(coral.withValues(alpha: isDark ? 0.12 : 0.06), bgCard),
      _ => bgCard,
    };
  }

  /// 会话列表卡片语义边框色。
  static Color stateCardBorder(String state) {
    return switch (state) {
      'running' => indigoBorder,
      'waiting_input' => jadeBorder,
      'waiting_approval' => amberBorder,
      'error' => coralBorder,
      _ => isDark ? border : border.withValues(alpha: 0.6),
    };
  }

  static Color engineTagColor(String sourceType) {
    return switch (sourceType.toLowerCase()) {
      'codex' => jade,
      'opencode' => openCode,
      'kiro' => indigo,
      'claude' => const Color(0xFFD97706),
      'gemini' => const Color(0xFF0284C7),
      'qwen' => const Color(0xFF9333EA),
      'manual' => textSoft,
      _ => amber,
    };
  }

  static Color engineTagBg(String sourceType) {
    return switch (sourceType.toLowerCase()) {
      'codex' => jadeBg,
      'opencode' => openCodeBg,
      'kiro' => indigoBg,
      'claude' => const Color(0xFFD97706).withValues(alpha: 0.13),
      'gemini' => const Color(0xFF0284C7).withValues(alpha: 0.13),
      'qwen' => const Color(0xFF9333EA).withValues(alpha: 0.13),
      'manual' => bgSubtle,
      _ => amberBg,
    };
  }

  /// 1:1 复刻前端 `fmtRelative(iso)` 相对时间格式。
  static String formatRelativeTime(String iso) {
    if (iso.trim().isEmpty) return '';
    final dt = DateTime.tryParse(iso.trim());
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt.toLocal());
    if (diff.isNegative || diff.inSeconds < 45) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    final local = dt.toLocal();
    return '${local.month}/${local.day}';
  }

  /// 1:1 复刻 `formatUsagePillText(usageData, true)` 顶部紧凑用量胶囊文案。
  static String formatUsagePill(UsageOverview? u) {
    if (u == null || !u.hasAnyMetric) return '📊 额度';
    final parts = <String>[];
    if (u.gemini5hPct != null) parts.add('G ${u.gemini5hPct}%');
    if (u.claude5hPct != null) parts.add('C ${u.claude5hPct}%');
    if (u.codexBalance != null) {
      parts.add('\$${u.codexBalance!.toStringAsFixed(1)}');
    }
    if (parts.isEmpty && u.codexTodayCost != null) {
      parts.add('今\$${u.codexTodayCost!.toStringAsFixed(2)}');
    }
    return parts.isEmpty ? '📊 额度' : parts.take(2).join(' · ');
  }

  static String formatTokens(num n) {
    final v = n.toDouble();
    if (v >= 1000000000) return '${(v / 1000000000).toStringAsFixed(2)}B';
    if (v >= 1000000) {
      return v < 10000000
          ? '${(v / 1000000).toStringAsFixed(2)}M'
          : '${(v / 1000000).toStringAsFixed(1)}M';
    }
    if (v >= 1000) return '${(v / 1000).toStringAsFixed(1)}K';
    return v.round().toString();
  }

  static String formatUsd(double? v) {
    if (v == null || v.isNaN) return '—';
    if (v >= 100) return '\$${v.toStringAsFixed(1)}';
    return '\$${v.toStringAsFixed(2)}';
  }

  static String formatCredits(double? v) {
    if (v == null || v.isNaN) return '—';
    if (v.abs() >= 1000) return v.toStringAsFixed(1);
    if ((v - v.roundToDouble()).abs() < 0.005) return v.round().toString();
    if (v.abs() < 1) return v.toStringAsFixed(2);
    return v
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }
}
