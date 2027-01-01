import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';

/// 统一格式化角标数字：0 返回空串，大于 99 封顶显示 `99+`。
String formatBadgeCount(int count) {
  if (count <= 0) return '';
  return count > 99 ? '99+' : '$count';
}

/// Apple iOS 风格数字红点角标：
/// - 1~9 保持等宽正圆，10~99+ 自适应胶囊；
/// - 可选 `borderColor` 描边环，在浅色/暖浅/深色背景上都能干净剥离不粘连。
class AppleCountBadge extends StatelessWidget {
  const AppleCountBadge({
    super.key,
    required this.count,
    this.color,
    this.borderColor,
    this.size = 17.0,
    this.fontSize = 10.0,
  });

  final int count;
  final Color? color;
  final Color? borderColor;
  final double size;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final label = formatBadgeCount(count);
    if (label.isEmpty) return const SizedBox.shrink();

    final bg = color ?? MobileTheme.coral;
    final horizontalPad = label.length == 1 ? 3.5 : 5.0;

    return Container(
      constraints: BoxConstraints(
        minWidth: size,
        minHeight: size,
      ),
      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: borderColor != null
            ? Border.all(color: borderColor!, width: 1.5)
            : null,
      ),
      child: Text(
        label,
        maxLines: 1,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: fontSize,
          height: 1.05,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 顶栏统一 Apple 风格站内信按钮（工作台与助理页共用）：
/// - 未读 > 0 时自动高亮未读信封图标与柔红边框，右上角浮出带背景描边环的圆润角标；
/// - 未读 == 0 时保持极简低噪轮廓。
class AppleMailboxButton extends StatelessWidget {
  const AppleMailboxButton({
    super.key,
    required this.unreadCount,
    required this.onTap,
    this.cutoutColor,
    this.tooltip = '站内信',
  });

  final int unreadCount;
  final VoidCallback onTap;
  final Color? cutoutColor;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final hasUnread = unreadCount > 0;
    final ringColor = cutoutColor ?? MobileTheme.bgElev;

    final btn = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: hasUnread ? MobileTheme.coralBg : MobileTheme.bgCard,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: hasUnread
                ? MobileTheme.coralBorder
                : MobileTheme.border.withValues(alpha: 0.75),
            width: 0.85,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            Icon(
              hasUnread
                  ? Icons.mark_email_unread_rounded
                  : Icons.mail_outline_rounded,
              size: 18,
              color: hasUnread ? MobileTheme.coral : MobileTheme.textSoft,
            ),
            if (hasUnread)
              Positioned(
                right: -6,
                top: -5,
                child: AppleCountBadge(
                  count: unreadCount,
                  borderColor: ringColor,
                  size: 17,
                  fontSize: 9.5,
                ),
              ),
          ],
        ),
      ),
    );

    return Tooltip(message: tooltip, child: btn);
  }
}
