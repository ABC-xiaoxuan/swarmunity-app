import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';

/// 双分区插件开关中心（Apple iOS 分组设置风格）：
/// 1. 手机端本地功能开关（仅控制手机显示与内存/轮询，互不影响电脑端）
/// 2. 电脑节点插件远程启停（直连 `/api/plugins` 与 `/api/plugins/{id}/toggle`）
class PluginManagerPage extends StatefulWidget {
  const PluginManagerPage({
    super.key,
    required this.api,
    required this.initialPrefs,
    required this.onUpdatePrefs,
    required this.onNodePluginsChanged,
  });

  final SwarmApiClient api;
  final MobilePluginPrefs initialPrefs;
  final Future<void> Function(MobilePluginPrefs next) onUpdatePrefs;
  final VoidCallback onNodePluginsChanged;

  @override
  State<PluginManagerPage> createState() => _PluginManagerPageState();
}

class _PluginManagerPageState extends State<PluginManagerPage> {
  late MobilePluginPrefs _prefs;
  List<PluginRecord> _nodePlugins = const <PluginRecord>[];
  bool _loadingNode = true;
  bool _reloadingNode = false;
  final Set<String> _togglingIds = <String>{};
  String? _nodeError;

  @override
  void initState() {
    super.initState();
    _prefs = widget.initialPrefs;
    _loadNodePlugins();
  }

  Future<void> _loadNodePlugins() async {
    setState(() {
      _loadingNode = true;
      _nodeError = null;
    });
    try {
      final list = await widget.api.fetchPlugins();
      if (!mounted) return;
      setState(() {
        _nodePlugins = list;
        _loadingNode = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingNode = false;
        _nodeError = '$e';
      });
    }
  }

  Future<void> _reloadNodePlugins() async {
    if (_reloadingNode) return;
    setState(() => _reloadingNode = true);
    try {
      final list = await widget.api.reloadNodePlugins();
      if (!mounted) return;
      setState(() {
        _nodePlugins = list;
        _reloadingNode = false;
        _nodeError = null;
      });
      widget.onNodePluginsChanged();
      _showSnack('已热重载电脑节点插件（共 ${list.length} 个）');
    } catch (e) {
      if (!mounted) return;
      setState(() => _reloadingNode = false);
      _showSnack('热重载失败：$e', isError: true);
    }
  }

  Future<void> _updateLocalPrefs(MobilePluginPrefs next, String label) async {
    setState(() => _prefs = next);
    await widget.onUpdatePrefs(next);
    _showSnack(label);
  }

  Future<void> _toggleRemotePlugin(PluginRecord p, bool enabled) async {
    if (_togglingIds.contains(p.id)) return;
    setState(() => _togglingIds.add(p.id));
    try {
      final list = await widget.api.toggleNodePlugin(p.id, enabled: enabled);
      if (!mounted) return;
      setState(() {
        _nodePlugins = list;
        _togglingIds.remove(p.id);
      });
      widget.onNodePluginsChanged();
      _showSnack(enabled ? '已开启电脑端插件「${p.name}」' : '已关闭电脑端插件「${p.name}」');
    } catch (e) {
      if (!mounted) return;
      setState(() => _togglingIds.remove(p.id));
      _showSnack('切换失败：$e', isError: true);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: isError ? MobileTheme.coral : null,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  (IconData, Color) _iconForPlugin(String id) => switch (id) {
        'dafeiyu-pet' => (Icons.pets_rounded, const Color(0xFF32ADE6)),
        'token-receipt' => (
            Icons.receipt_long_rounded,
            const Color(0xFF007AFF)
          ),
        'wallpaper-studio' => (
            Icons.wallpaper_rounded,
            const Color(0xFFAF52DE)
          ),
        'work-heatmap' => (
            Icons.grid_view_rounded,
            const Color(0xFF34C759)
          ),
        _ => (Icons.extension_rounded, const Color(0xFF5856D6)),
      };

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final enabledNodeCount = _nodePlugins.where((p) => p.enabled).length;

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 4,
        title: Text(
          '插件管理',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: MobileTheme.text,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '热重载节点插件',
            onPressed: _reloadingNode ? null : _reloadNodePlugins,
            icon: _reloadingNode
                ? SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileTheme.accent,
                    ),
                  )
                : Icon(
                    Icons.refresh_rounded,
                    color: MobileTheme.accent,
                    size: 21,
                  ),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: MobileTheme.accent,
        onRefresh: _loadNodePlugins,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            // ── 分区 1：手机端本地开关 ──
            _PluginSectionHeader(
              title: '手机端显示开关（仅影响本机，不动电脑）',
              trailing: Text(
                '${_prefs.enabledCount}/3 已开',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: MobileTheme.textMuted,
                ),
              ),
            ),
            _PluginGroupCard(
              children: [
                _PluginToggleRow(
                  icon: Icons.pets_rounded,
                  iconBg: const Color(0xFF32ADE6),
                  title: '大肥鱼动态灵宠',
                  subtitle: '悬浮大肥鱼、实时天气与喝水/久坐提醒（关闭即释显存）',
                  value: _prefs.petEnabled,
                  onChanged: (v) => _updateLocalPrefs(
                    _prefs.copyWith(petEnabled: v),
                    v ? '已开启手机端大肥鱼灵宠' : '已关闭手机端大肥鱼灵宠并释放显存',
                  ),
                ),
                _PluginDivider(),
                _PluginToggleRow(
                  icon: Icons.receipt_long_rounded,
                  iconBg: const Color(0xFF007AFF),
                  title: 'Token 小票与精细额度',
                  subtitle: '关闭后隐藏小票入口，额度监控回退基础模式',
                  value: _prefs.tokenReceiptEnabled,
                  onChanged: (v) => _updateLocalPrefs(
                    _prefs.copyWith(tokenReceiptEnabled: v),
                    v ? '已开启 Token 小票与精细额度' : '已关闭 Token 小票插件入口',
                  ),
                ),
                _PluginDivider(),
                _PluginToggleRow(
                  icon: Icons.psychology_alt_rounded,
                  iconBg: const Color(0xFF5856D6),
                  title: '思维镜像与猜想预测',
                  subtitle: '控制顶栏镜像入口、会话预测角标与底部猜想栏',
                  value: _prefs.styleMirrorEnabled,
                  onChanged: (v) => _updateLocalPrefs(
                    _prefs.copyWith(styleMirrorEnabled: v),
                    v ? '已开启思维镜像与猜想预测' : '已隐藏思维镜像与猜想预测',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),

            // ── 分区 2：电脑节点已安装插件（远程启停） ──
            _PluginSectionHeader(
              title: '电脑节点插件（远程启停，同步影响网页端）',
              trailing: !_loadingNode && _nodePlugins.isNotEmpty
                  ? Text(
                      '$enabledNodeCount/${_nodePlugins.length} 运行中',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: MobileTheme.textMuted,
                      ),
                    )
                  : null,
            ),
            if (_loadingNode)
              _PluginGroupCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: CircularProgressIndicator(
                        color: MobileTheme.accent,
                      ),
                    ),
                  ),
                ],
              )
            else if (_nodeError != null)
              _PluginGroupCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      children: [
                        Text(
                          _nodeError!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: MobileTheme.coral,
                          ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton(
                          onPressed: _loadNodePlugins,
                          child: const Text('重试加载'),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            else if (_nodePlugins.isEmpty)
              _PluginGroupCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 24,
                    ),
                    child: Text(
                      '当前电脑节点尚未安装任何 Swarmunity 插件。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ),
                ],
              )
            else
              _PluginGroupCard(
                children: [
                  for (var i = 0; i < _nodePlugins.length; i++) ...[
                    if (i > 0) _PluginDivider(),
                    _buildRemotePluginRow(_nodePlugins[i]),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRemotePluginRow(PluginRecord p) {
    final (icon, bg) = _iconForPlugin(p.id);
    final busy = _togglingIds.contains(p.id);
    final hasErr = p.backendError.isNotEmpty || p.manifestError.isNotEmpty;

    return InkWell(
      onTap: busy
          ? null
          : () {
              HapticFeedback.selectionClick();
              _toggleRemotePlugin(p, !p.enabled);
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: p.enabled ? bg : MobileTheme.bgSubtle,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                size: 17.5,
                color: p.enabled ? Colors.white : MobileTheme.textMuted,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      p.name,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.text,
                      ),
                    ),
                    if (p.version.isNotEmpty)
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
                          'v${p.version}',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                    if (p.hasNativeMobileSupport)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5.5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: MobileTheme.accentBg,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '手机原生',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: MobileTheme.accent,
                          ),
                        ),
                      ),
                  ],
                ),
                if (p.description.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    p.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.38,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                ],
                if (hasErr) ...[
                  const SizedBox(height: 3),
                  Text(
                    p.backendError.isNotEmpty
                        ? p.backendError
                        : p.manifestError,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: MobileTheme.coral,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          busy
              ? Padding(
                  padding: const EdgeInsets.only(top: 6, right: 8),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MobileTheme.accent,
                    ),
                  ),
                )
              : _PluginIosSwitch(
                  value: p.enabled,
                ),
        ],
      ),
      ),
    );
  }
}

class _PluginSectionHeader extends StatelessWidget {
  const _PluginSectionHeader({
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 6, 7),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: MobileTheme.textMuted,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

class _PluginGroupCard extends StatelessWidget {
  const _PluginGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: MobileTheme.isDark
              ? MobileTheme.border
              : MobileTheme.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

class _PluginDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 0.6,
      thickness: 0.6,
      indent: 56,
      color: MobileTheme.border,
    );
  }
}

class _PluginToggleRow extends StatelessWidget {
  const _PluginToggleRow({
    required this.icon,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final Color iconBg;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onChanged(!value);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: value ? iconBg : MobileTheme.bgSubtle,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                size: 17.5,
                color: value ? Colors.white : MobileTheme.textMuted,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: MobileTheme.text,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _PluginIosSwitch(value: value),
          ],
        ),
      ),
    );
  }
}

class _PluginIosSwitch extends StatelessWidget {
  const _PluginIosSwitch({
    required this.value,
  });

  final bool value;

  @override
  Widget build(BuildContext context) {
    final trackColor = value
        ? MobileTheme.jade
        : (MobileTheme.isDark
            ? Colors.white.withValues(alpha: 0.20)
            : const Color(0xFFE5E5EA));
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: 46,
      height: 27,
      padding: const EdgeInsets.all(2.2),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 22.6,
          height: 22.6,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.16),
                blurRadius: 4,
                offset: const Offset(0, 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
