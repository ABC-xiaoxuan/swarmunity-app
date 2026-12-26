import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';

/// 顶部灵动悬浮轻提示（替代默认底部 SnackBar，绝不遮挡聊天输入框与键盘）。
/// 定时器由 Overlay Widget 自身生命周期托管，页面/树销毁时自动取消，零定时器泄露。
class TopToast {
  TopToast._();

  static OverlayEntry? _activeEntry;

  static void dismiss() {
    try {
      _activeEntry?.remove();
    } catch (_) {}
    _activeEntry = null;
  }

  static void show(
    BuildContext context,
    String message, {
    bool isError = false,
    Duration? duration,
  }) {
    final msg = message.trim();
    if (msg.isEmpty) return;

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: isError ? MobileTheme.coral : null,
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }

    dismiss();

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _TopToastOverlay(
        message: msg,
        isError: isError,
        duration: duration ?? Duration(milliseconds: isError ? 3200 : 2100),
        onDismiss: () {
          if (_activeEntry == entry) {
            dismiss();
          }
        },
      ),
    );

    _activeEntry = entry;
    overlay.insert(entry);
  }
}

class _TopToastOverlay extends StatefulWidget {
  const _TopToastOverlay({
    required this.message,
    required this.isError,
    required this.duration,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final Duration duration;
  final VoidCallback onDismiss;

  @override
  State<_TopToastOverlay> createState() => _TopToastOverlayState();
}

class _TopToastOverlayState extends State<_TopToastOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  Timer? _autoDismissTimer;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _opacity = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(
      begin: const Offset(0, -0.35),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
    _ctrl.forward();
    _autoDismissTimer = Timer(widget.duration, widget.onDismiss);
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final bg = widget.isError
        ? MobileTheme.coral
        : (MobileTheme.isDark
            ? const Color(0xFF1F2430)
            : const Color(0xFF1C1C1E));

    return Positioned(
      top: topInset + 56,
      left: 18,
      right: 18,
      child: IgnorePointer(
        ignoring: false,
        child: SlideTransition(
          position: _slide,
          child: FadeTransition(
            opacity: _opacity,
            child: Center(
              child: GestureDetector(
                onTap: widget.onDismiss,
                child: Material(
                  color: bg.withValues(alpha: 0.95),
                  elevation: 6,
                  shadowColor: Colors.black.withValues(alpha: 0.24),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.12),
                      width: 0.7,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          widget.isError
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_rounded,
                          size: 16,
                          color: widget.isError
                              ? Colors.white
                              : const Color(0xFF34C759),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            widget.message,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                              height: 1.25,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
