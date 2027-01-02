import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';

/// 状态指示圆点：`running` 时呈现柔和呼吸光晕，其他高亮态呈现清晰外环，
/// 自动尊重系统无障碍「减弱动态效果」设置。
class StatusPulseDot extends StatefulWidget {
  const StatusPulseDot({
    super.key,
    required this.color,
    this.size = 8,
    this.animate = false,
    this.halo = false,
  });

  final Color color;
  final double size;
  final bool animate;
  final bool halo;

  @override
  State<StatusPulseDot> createState() => _StatusPulseDotState();
}

class _StatusPulseDotState extends State<StatusPulseDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;

  @override
  void initState() {
    super.initState();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant StatusPulseDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      _syncController();
    }
  }

  void _syncController() {
    if (widget.animate) {
      _ctrl ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1200),
      )..repeat(reverse: true);
    } else {
      _ctrl?.dispose();
      _ctrl = null;
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final outerSize = widget.size + 6;
    final core = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        color: widget.color,
        shape: BoxShape.circle,
      ),
    );

    if (widget.animate && !reduceMotion && _ctrl != null) {
      return SizedBox(
        width: outerSize,
        height: outerSize,
        child: AnimatedBuilder(
          animation: _ctrl!,
          builder: (_, child) {
            final t = Curves.easeInOut.transform(_ctrl!.value);
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: widget.size + 2 + (t * 4),
                  height: widget.size + 2 + (t * 4),
                  decoration: BoxDecoration(
                    color: widget.color.withValues(alpha: 0.34 - (t * 0.22)),
                    shape: BoxShape.circle,
                  ),
                ),
                child!,
              ],
            );
          },
          child: core,
        ),
      );
    }

    if (widget.halo) {
      return SizedBox(
        width: outerSize,
        height: outerSize,
        child: Center(
          child: Container(
            width: widget.size + 4,
            height: widget.size + 4,
            decoration: BoxDecoration(
              color: widget.color.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: core,
          ),
        ),
      );
    }

    return SizedBox(
      width: outerSize,
      height: outerSize,
      child: Center(child: core),
    );
  }
}

/// 统一的 Apple 风格会话状态胶囊（用于列表卡片与详情顶栏）：
/// - `running`（系统蓝）
/// - `waiting_input`（翠绿）
/// - `waiting_approval`（琥珀橙）
/// - `error`（珊瑚红）
/// - `hibernated` / `manual`（低调素灰）
class SessionStatusPill extends StatelessWidget {
  const SessionStatusPill({
    super.key,
    required this.state,
    required this.label,
    this.compact = false,
  });

  final String state;
  final String label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = MobileTheme.statePillColors(state);
    final highlighted = MobileTheme.isHighlightedState(state);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5.5 : 6.5,
        vertical: compact ? 1.0 : 1.8,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: highlighted
            ? Border.all(
                color: fg.withValues(alpha: MobileTheme.isDark ? 0.36 : 0.24),
                width: 0.6,
              )
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (highlighted) ...[
            Container(
              width: compact ? 4.5 : 5,
              height: compact ? 4.5 : 5,
              decoration: BoxDecoration(
                color: fg,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 3.5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: compact ? 10 : 10.5,
              fontWeight: highlighted ? FontWeight.w700 : FontWeight.w600,
              color: fg,
              height: 1.15,
            ),
          ),
        ],
      ),
    );
  }
}
