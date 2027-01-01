import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import 'apple_badge.dart';

/// 1:1 复刻 `MobileApp.jsx` 的 5 栏底部导航栏（会话 / 提示板 / 新建 / 助理 / 设置），
/// 全面支持 Apple 浅色 / 宣纸暖浅 / 墨曜深色动态切换。
class MobileBottomDock extends StatelessWidget {
  const MobileBottomDock({
    super.key,
    required this.activeTab,
    required this.attentionCount,
    required this.radarCount,
    required this.radarScanning,
    required this.a2aUnreadCount,
    required this.assistantLabel,
    required this.onSelectTab,
    required this.onTapNew,
  });

  /// 0 = 会话, 1 = 提示板, 2 = 助理, 3 = 设置
  final int activeTab;
  final int attentionCount;
  final int radarCount;
  final bool radarScanning;
  final int a2aUnreadCount;
  final String assistantLabel;
  final void Function(int tab) onSelectTab;
  final VoidCallback onTapNew;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Container(
      decoration: BoxDecoration(
        color: MobileTheme.bgElev,
        border: Border(top: BorderSide(color: MobileTheme.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 58,
          child: Row(
            children: [
              _DockButton(
                icon: Icons.chat_bubble_outline_rounded,
                activeIcon: Icons.chat_bubble_rounded,
                label: '会话',
                active: activeTab == 0,
                badgeText: attentionCount > 0
                    ? (attentionCount > 99 ? '99+' : '$attentionCount')
                    : null,
                onTap: () => onSelectTab(0),
              ),
              _DockButton(
                icon: Icons.radar_outlined,
                activeIcon: Icons.radar_rounded,
                label: '提示板',
                active: activeTab == 1,
                badgeText: radarScanning
                    ? '…'
                    : (radarCount > 0
                        ? (radarCount > 99 ? '99+' : '$radarCount')
                        : null),
                badgeColor:
                    radarScanning ? MobileTheme.indigo : MobileTheme.coral,
                onTap: () => onSelectTab(1),
              ),
              Expanded(
                child: InkWell(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onTapNew();
                  },
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 38,
                        height: 30,
                        decoration: BoxDecoration(
                          color: MobileTheme.accent,
                          borderRadius: BorderRadius.circular(11),
                          boxShadow: [
                            BoxShadow(
                              color: MobileTheme.accent.withValues(alpha: 0.28),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.add_rounded,
                          color: MobileTheme.onAccent,
                          size: 21,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '新建',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _DockButton(
                icon: Icons.auto_awesome_outlined,
                activeIcon: Icons.auto_awesome_rounded,
                label: assistantLabel,
                active: activeTab == 2,
                badgeCount: a2aUnreadCount,
                onTap: () => onSelectTab(2),
              ),
              _DockButton(
                icon: Icons.settings_outlined,
                activeIcon: Icons.settings_rounded,
                label: '设置',
                active: activeTab == 3,
                onTap: () => onSelectTab(3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.active,
    this.badgeText,
    this.badgeCount = 0,
    this.badgeColor,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool active;
  final String? badgeText;
  final int badgeCount;
  final Color? badgeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? MobileTheme.accent : MobileTheme.textMuted;
    final effectiveBadgeColor = badgeColor ?? MobileTheme.coral;
    final parsedCount = badgeCount > 0
        ? badgeCount
        : (badgeText != null
            ? (badgeText == '99+' ? 100 : (int.tryParse(badgeText!) ?? 0))
            : 0);
    return Expanded(
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(active ? activeIcon : icon, size: 22, color: color),
                if (parsedCount > 0)
                  Positioned(
                    right: parsedCount > 9 ? -13 : -9,
                    top: -6,
                    child: AppleCountBadge(
                      count: parsedCount,
                      color: effectiveBadgeColor,
                      borderColor: MobileTheme.bgElev,
                      size: 17,
                      fontSize: 9.5,
                    ),
                  )
                else if (badgeText != null)
                  Positioned(
                    right: -10,
                    top: -5,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4.5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: effectiveBadgeColor,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: MobileTheme.bgElev,
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        badgeText!,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
