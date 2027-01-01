import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/plugin_market_service.dart';
import '../core/swarm_api_client.dart';
import '../models/plugin_market_models.dart';
import '../models/swarm_models.dart';
import '../widgets/top_toast.dart';

/// 双标签原生插件中心（Apple iOS 分组设置 + App Store 风格）：
/// 1. 「已安装」：手机端本地显示开关 + 电脑节点已安装插件（启停 / 升级 / 网页打开 / 卸载）
/// 2. 「插件市场」：拉取官方社区插件目录，支持分类/搜索、版本比对、SHA-256 校验一键直装/升级、
///    以及一键转交常驻助理安全审计后安装。
class PluginManagerPage extends StatefulWidget {
  const PluginManagerPage({
    super.key,
    required this.api,
    required this.initialPrefs,
    required this.onUpdatePrefs,
    required this.onNodePluginsChanged,
    this.marketService,
    this.assistantName = '清禾',
    this.onSendInstallPromptToAssistant,
    this.onOpenPluginInWeb,
    this.onUsePluginWithAssistant,
  });

  final SwarmApiClient api;
  final MobilePluginPrefs initialPrefs;
  final Future<void> Function(MobilePluginPrefs next) onUpdatePrefs;
  final VoidCallback onNodePluginsChanged;
  final PluginMarketService? marketService;
  final String assistantName;
  final Future<void> Function(String prompt, String pluginName)?
      onSendInstallPromptToAssistant;
  final Future<void> Function(PluginRecord plugin)? onOpenPluginInWeb;
  final Future<void> Function(PluginRecord plugin)? onUsePluginWithAssistant;

  @override
  State<PluginManagerPage> createState() => _PluginManagerPageState();
}

class _PluginManagerPageState extends State<PluginManagerPage> {
  late final PluginMarketService _marketService;
  late MobilePluginPrefs _prefs;

  // 0 = 已安装, 1 = 插件市场
  int _tabIndex = 0;

  // 电脑节点已安装插件
  List<PluginRecord> _nodePlugins = const <PluginRecord>[];
  bool _loadingNode = true;
  bool _reloadingNode = false;
  final Set<String> _togglingIds = <String>{};
  final Set<String> _uninstallingIds = <String>{};
  String? _nodeError;

  // 官方插件市场
  List<MarketPlugin> _marketPlugins = const <MarketPlugin>[];
  bool _loadingMarket = false;
  bool _marketLoadedOnce = false;
  String? _marketError;
  String _selectedCategory = 'all';
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  // 正在安装/升级的插件状态文案（pluginId -> 阶段说明）
  final Map<String, String> _installingStatus = <String, String>{};

  @override
  void initState() {
    super.initState();
    _marketService = widget.marketService ?? PluginMarketService();
    _prefs = widget.initialPrefs;
    _loadNodePlugins();
    unawaited(_loadMarket(silent: true));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Map<String, PluginRecord> get _installedById => <String, PluginRecord>{
        for (final p in _nodePlugins) p.id: p,
      };

  Map<String, MarketPlugin> get _marketById => <String, MarketPlugin>{
        for (final p in _marketPlugins) p.pluginId: p,
      };

  int get _updatableCount {
    final installed = _installedById;
    var count = 0;
    for (final m in _marketPlugins) {
      if (m.statusAgainst(installed[m.pluginId]) ==
          MarketPluginStatus.updateAvailable) {
        count++;
      }
    }
    return count;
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

  Future<void> _loadMarket({bool silent = false}) async {
    if (_loadingMarket) return;
    if (!silent) {
      setState(() {
        _loadingMarket = true;
        _marketError = null;
      });
    } else {
      _loadingMarket = true;
    }
    try {
      final list = await _marketService.fetchCatalog();
      if (!mounted) return;
      setState(() {
        _marketPlugins = list;
        _loadingMarket = false;
        _marketLoadedOnce = true;
        _marketError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingMarket = false;
        _marketLoadedOnce = true;
        _marketError = '$e';
      });
    }
  }

  Future<void> _refreshCurrentTab() async {
    if (_tabIndex == 0) {
      await Future.wait(<Future<void>>[
        _loadNodePlugins(),
        _loadMarket(silent: true),
      ]);
    } else {
      await Future.wait(<Future<void>>[
        _loadMarket(silent: false),
        _loadNodePlugins(),
      ]);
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
    if (_togglingIds.contains(p.id) ||
        _uninstallingIds.contains(p.id) ||
        _installingStatus.containsKey(p.id)) {
      return;
    }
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

  /// 一键直装或覆盖升级（含后端安全确认、下载、SHA-256 强校验、POST `/api/plugins/import` 热安装）。
  Future<bool> _installOrUpgradePlugin(
    MarketPlugin plugin, {
    bool skipBackendConfirm = false,
  }) async {
    final pid = plugin.pluginId;
    if (_installingStatus.containsKey(pid) || _uninstallingIds.contains(pid)) {
      return false;
    }

    final installed = _installedById[pid];
    final isUpgrade = installed != null;

    if (plugin.hasBackend && !skipBackendConfirm) {
      final confirmed = await _confirmBackendDirectInstall(
        plugin,
        isUpgrade: isUpgrade,
      );
      if (confirmed != true || !mounted) return false;
    }

    HapticFeedback.lightImpact();
    setState(() {
      _installingStatus[pid] = '下载校验中…';
    });
    try {
      final zipBytes = await _marketService.downloadAndVerifyPackage(plugin);
      if (!mounted) return false;
      setState(() {
        _installingStatus[pid] = isUpgrade ? '热升级中…' : '热安装中…';
      });
      final updatedList = await widget.api.importNodePluginZip(zipBytes);
      if (!mounted) return false;
      setState(() {
        _nodePlugins = updatedList;
        _installingStatus.remove(pid);
      });
      widget.onNodePluginsChanged();
      final verText =
          plugin.latestVersion.isNotEmpty ? ' v${plugin.latestVersion}' : '';
      _showSnack(
        isUpgrade
            ? '已热升级「${plugin.name}」至$verText'
            : '已安装并启用「${plugin.name}」$verText',
      );
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() {
        _installingStatus.remove(pid);
      });
      _showSnack(
        '${isUpgrade ? '升级' : '安装'}失败：$e',
        isError: true,
      );
      return false;
    }
  }

  Future<bool?> _confirmBackendDirectInstall(
    MarketPlugin plugin, {
    required bool isUpgrade,
  }) {
    final shortHash = plugin.sha256.length > 16
        ? '${plugin.sha256.substring(0, 16)}…'
        : plugin.sha256;
    final actionWord = isUpgrade ? '升级' : '安装';
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          '确认一键$actionWord「${plugin.name}」？',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '该插件包含电脑节点后端代码（backend.py），直接$actionWord会自动校验官方 SHA-256 指纹并立即在电脑节点热加载（不重启 3722）。',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.48,
                color: MobileTheme.textSoft,
              ),
            ),
            if (shortHash.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: MobileTheme.bgSubtle,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'SHA-256：$shortHash',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                    color: MobileTheme.textMuted,
                  ),
                ),
              ),
            ],
            if (widget.onSendInstallPromptToAssistant != null &&
                plugin.installPrompt.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                '如需先审查源码，也可在详情页点击「让${widget.assistantName}审计后安装」。',
                style: TextStyle(
                  fontSize: 12,
                  color: MobileTheme.textMuted,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: MobileTheme.textMuted)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: MobileTheme.accent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('校验并$actionWord'),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmAndUninstall(PluginRecord plugin) async {
    if (_uninstallingIds.contains(plugin.id) ||
        _installingStatus.containsKey(plugin.id)) {
      return false;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          '卸载「${plugin.name}」？',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        content: Text(
          '将从电脑节点移除插件文件并立即停止其前端与后端服务（不会重启 3722）。随时可以从插件市场重新安装。',
          style: TextStyle(
            fontSize: 13.5,
            height: 1.48,
            color: MobileTheme.textSoft,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: MobileTheme.textMuted)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: MobileTheme.coral,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认卸载'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;

    HapticFeedback.mediumImpact();
    setState(() => _uninstallingIds.add(plugin.id));
    try {
      final list = await widget.api.uninstallNodePlugin(plugin.id);
      if (!mounted) return false;
      setState(() {
        _nodePlugins = list;
        _uninstallingIds.remove(plugin.id);
      });
      widget.onNodePluginsChanged();
      _showSnack('已卸载电脑端插件「${plugin.name}」');
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _uninstallingIds.remove(plugin.id));
      _showSnack('卸载失败：$e', isError: true);
      return false;
    }
  }

  Future<void> _sendToAssistantAudit(MarketPlugin plugin) async {
    final cb = widget.onSendInstallPromptToAssistant;
    if (cb == null || plugin.installPrompt.isEmpty) return;
    HapticFeedback.lightImpact();
    await cb(plugin.installPrompt, plugin.name);
  }

  void _openMarketDetail(MarketPlugin plugin) {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _MarketPluginDetailSheet(
        plugin: plugin,
        installed: _installedById[plugin.pluginId],
        assistantName: widget.assistantName,
        busyLabel: _installingStatus[plugin.pluginId],
        onDirectInstall: () async {
          Navigator.of(ctx).pop();
          await _installOrUpgradePlugin(plugin);
        },
        onAuditInstall: widget.onSendInstallPromptToAssistant != null &&
                plugin.installPrompt.isNotEmpty
            ? () async {
                Navigator.of(ctx).pop();
                await _sendToAssistantAudit(plugin);
              }
            : null,
        onUninstall: _installedById[plugin.pluginId] != null
            ? () async {
                final rec = _installedById[plugin.pluginId]!;
                Navigator.of(ctx).pop();
                await _confirmAndUninstall(rec);
              }
            : null,
        onOpenInWeb: _installedById[plugin.pluginId] != null &&
                _installedById[plugin.pluginId]!.enabled &&
                plugin.hasFrontend &&
                widget.onOpenPluginInWeb != null
            ? () async {
                final rec = _installedById[plugin.pluginId]!;
                Navigator.of(ctx).pop();
                await widget.onOpenPluginInWeb!(rec);
              }
            : null,
      ),
    );
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, msg, isError: isError);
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
        'code-workspace' => (
            Icons.code_rounded,
            const Color(0xFF5856D6)
          ),
        'im-file-sender' => (
            Icons.send_to_mobile_rounded,
            const Color(0xFF30B0C7)
          ),
        _ => (Icons.extension_rounded, const Color(0xFF5856D6)),
      };

  Color _accentForCategory(String category) => switch (category) {
        'utility' => const Color(0xFF007AFF),
        'fun' => const Color(0xFF32ADE6),
        'ui' || 'theme' => const Color(0xFFAF52DE),
        'ai' || 'assistant' => const Color(0xFF5856D6),
        _ => const Color(0xFF34C759),
      };

  List<String> get _categoryKeys {
    final seen = <String>[];
    for (final p in _marketPlugins) {
      final label = p.displayCategory;
      if (!seen.contains(label)) seen.add(label);
    }
    return seen;
  }

  List<MarketPlugin> get _filteredMarketPlugins {
    final q = _searchQuery.trim().toLowerCase();
    final installed = _installedById;
    return _marketPlugins.where((p) {
      if (_selectedCategory == '__updatable__') {
        if (p.statusAgainst(installed[p.pluginId]) !=
            MarketPluginStatus.updateAvailable) {
          return false;
        }
      } else if (_selectedCategory != 'all' &&
          p.displayCategory != _selectedCategory) {
        return false;
      }
      if (q.isEmpty) return true;
      return p.name.toLowerCase().contains(q) ||
          p.pluginId.toLowerCase().contains(q) ||
          p.summary.toLowerCase().contains(q) ||
          p.authorName.toLowerCase().contains(q) ||
          p.displayCategory.toLowerCase().contains(q);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final updatable = _updatableCount;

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
            tooltip: _tabIndex == 0 ? '热重载节点插件' : '刷新插件市场',
            onPressed: (_reloadingNode || _loadingMarket)
                ? null
                : () {
                    if (_tabIndex == 0) {
                      _reloadNodePlugins();
                    } else {
                      _loadMarket(silent: false);
                    }
                  },
            icon: (_reloadingNode || (_tabIndex == 1 && _loadingMarket))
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
      body: Column(
        children: [
          // ── Apple 风格分段切换：已安装 / 插件市场 ──
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: _PluginSegmentedBar(
              selectedIndex: _tabIndex,
              updatableCount: updatable,
              onChanged: (idx) {
                HapticFeedback.selectionClick();
                setState(() => _tabIndex = idx);
                if (idx == 1 &&
                    (!_marketLoadedOnce || _marketError != null) &&
                    !_loadingMarket) {
                  unawaited(_loadMarket(silent: false));
                }
              },
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              color: MobileTheme.accent,
              onRefresh: _refreshCurrentTab,
              child: _tabIndex == 0 ? _buildInstalledTab() : _buildMarketTab(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInstalledTab() {
    final enabledNodeCount = _nodePlugins.where((p) => p.enabled).length;
    final marketById = _marketById;

    return ListView(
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

        // ── 分区 2：电脑节点已安装插件（远程启停 / 升级 / 卸载） ──
        _PluginSectionHeader(
          title: '电脑节点插件（远程启停、升级与卸载）',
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
                child: Column(
                  children: [
                    Text(
                      '当前电脑节点尚未安装任何 Swarmunity 插件。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed: () {
                        setState(() => _tabIndex = 1);
                        if (!_marketLoadedOnce && !_loadingMarket) {
                          unawaited(_loadMarket(silent: false));
                        }
                      },
                      icon: const Icon(Icons.storefront_rounded, size: 16),
                      label: const Text('去插件市场逛逛'),
                    ),
                  ],
                ),
              ),
            ],
          )
        else
          _PluginGroupCard(
            children: [
              for (var i = 0; i < _nodePlugins.length; i++) ...[
                if (i > 0) _PluginDivider(),
                _buildRemotePluginRow(
                  _nodePlugins[i],
                  marketMatch: marketById[_nodePlugins[i].id],
                ),
              ],
            ],
          ),
      ],
    );
  }

  Widget _buildRemotePluginRow(
    PluginRecord p, {
    MarketPlugin? marketMatch,
  }) {
    final (icon, bg) = _iconForPlugin(p.id);
    final busyToggle = _togglingIds.contains(p.id);
    final busyUninstall = _uninstallingIds.contains(p.id);
    final installStage = _installingStatus[p.id];
    final busy = busyToggle || busyUninstall || installStage != null;
    final hasErr = p.backendError.isNotEmpty || p.manifestError.isNotEmpty;
    final hasUpdate = marketMatch != null &&
        marketMatch.statusAgainst(p) == MarketPluginStatus.updateAvailable;
    final canOpenStandalone = p.enabled &&
        p.hasFrontend &&
        !p.hasNativeMobileSupport &&
        widget.onOpenPluginInWeb != null;
    final canUseWithAssistant =
        p.enabled && p.hasAssistant && widget.onUsePluginWithAssistant != null;
    final canPin = p.enabled &&
        !p.hasNativeMobileSupport &&
        (p.hasFrontend || p.hasAssistant);
    final isPinned = _prefs.isPinned(p.id);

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
                      if (p.isDesktopOnly)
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
                            '仅电脑端',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                        ),
                      if (p.hasAssistant && !p.hasFrontend)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5.5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: MobileTheme.jade.withValues(alpha: 0.13),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '助理技能',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: MobileTheme.jade,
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
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (installStage != null)
                        _PluginTinyPill(
                          label: installStage,
                          bg: MobileTheme.accentBg,
                          fg: MobileTheme.accent,
                        )
                      else if (busyUninstall)
                        _PluginTinyPill(
                          label: '卸载中…',
                          bg: MobileTheme.coralBg,
                          fg: MobileTheme.coral,
                        )
                      else ...[
                        if (hasUpdate)
                          _PluginTinyAction(
                            icon: Icons.system_update_alt_rounded,
                            label: '升级 v${marketMatch.latestVersion}',
                            bg: MobileTheme.accent,
                            fg: Colors.white,
                            onTap: () => _installOrUpgradePlugin(marketMatch),
                          ),
                        if (canOpenStandalone)
                          _PluginTinyAction(
                            icon: Icons.open_in_full_rounded,
                            label: p.isDesktopOnly ? '缩放预览' : '打开',
                            bg: MobileTheme.accentBg,
                            fg: MobileTheme.accent,
                            onTap: () => widget.onOpenPluginInWeb!(p),
                          ),
                        if (canPin)
                          _PluginTinyAction(
                            icon: isPinned
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            label: isPinned ? '已置顶' : '置顶',
                            bg: isPinned
                                ? MobileTheme.amberBg
                                : MobileTheme.bgSubtle,
                            fg: isPinned
                                ? MobileTheme.amber
                                : MobileTheme.textSoft,
                            onTap: () {
                              final next = _prefs.togglePinned(
                                p.id,
                                maxCount: NodeStorage.maxPinnedPlugins,
                              );
                              if (next == null) {
                                TopToast.show(
                                  context,
                                  '最多置顶 ${NodeStorage.maxPinnedPlugins} 个插件到工作台，请先取消一个',
                                  isError: true,
                                );
                                return;
                              }
                              unawaited(
                                _updateLocalPrefs(
                                  next,
                                  next.isPinned(p.id)
                                      ? '已置顶「${p.name}」到工作台'
                                      : '已从工作台取消置顶「${p.name}」',
                                ),
                              );
                            },
                          ),
                        if (canUseWithAssistant)
                          _PluginTinyAction(
                            icon: Icons.auto_awesome_rounded,
                            label: '找${widget.assistantName}用',
                            bg: MobileTheme.jade.withValues(alpha: 0.14),
                            fg: MobileTheme.jade,
                            onTap: () => widget.onUsePluginWithAssistant!(p),
                          ),
                        _PluginTinyAction(
                          icon: Icons.delete_outline_rounded,
                          label: '卸载',
                          bg: MobileTheme.coralBg,
                          fg: MobileTheme.coral,
                          onTap: () => _confirmAndUninstall(p),
                        ),
                      ],
                    ],
                  ),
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

  Widget _buildMarketTab() {
    final categories = _categoryKeys;
    final filtered = _filteredMarketPlugins;
    final updatable = _updatableCount;
    final installedMap = _installedById;

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 32),
      children: [
        // ── 搜索栏 ──
        Container(
          height: 38,
          decoration: BoxDecoration(
            color: MobileTheme.bgCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: MobileTheme.border.withValues(alpha: 0.8),
              width: 0.8,
            ),
          ),
          child: TextField(
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _searchQuery = v),
            style: TextStyle(fontSize: 13.5, color: MobileTheme.text),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: '搜索插件名称、简介或作者…',
              hintMaxLines: 1,
              hintStyle: TextStyle(fontSize: 13, color: MobileTheme.textMuted),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 18,
                color: MobileTheme.textMuted,
              ),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 17,
                        color: MobileTheme.textMuted,
                      ),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 9),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(height: 10),

        // ── 分类筛选芯片 ──
        SizedBox(
          height: 32,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _MarketFilterChip(
                label: '全部 (${_marketPlugins.length})',
                selected: _selectedCategory == 'all',
                onTap: () => setState(() => _selectedCategory = 'all'),
              ),
              if (updatable > 0) ...[
                const SizedBox(width: 7),
                _MarketFilterChip(
                  label: '可升级 ($updatable)',
                  selected: _selectedCategory == '__updatable__',
                  highlight: true,
                  onTap: () =>
                      setState(() => _selectedCategory = '__updatable__'),
                ),
              ],
              for (final cat in categories) ...[
                const SizedBox(width: 7),
                _MarketFilterChip(
                  label: cat,
                  selected: _selectedCategory == cat,
                  onTap: () => setState(() => _selectedCategory = cat),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (_loadingMarket && _marketPlugins.isEmpty)
          _PluginGroupCard(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Column(
                  children: [
                    CircularProgressIndicator(color: MobileTheme.accent),
                    const SizedBox(height: 12),
                    Text(
                      '正在连接 Swarmunity 官方插件市场…',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          )
        else if (_marketError != null && _marketPlugins.isEmpty)
          _PluginGroupCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Icon(
                      Icons.cloud_off_rounded,
                      size: 32,
                      color: MobileTheme.textMuted,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _marketError!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: MobileTheme.coral,
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () => _loadMarket(silent: false),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('重试加载市场'),
                    ),
                  ],
                ),
              ),
            ],
          )
        else if (filtered.isEmpty)
          _PluginGroupCard(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 30),
                child: Text(
                  _searchQuery.trim().isNotEmpty
                      ? '没有找到匹配「${_searchQuery.trim()}」的社区插件。'
                      : '当前分类暂无插件。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ),
            ],
          )
        else ...[
          _PluginSectionHeader(
            title: '官方插件市场（SHA-256 校验 · 热安装生效）',
            trailing: Text(
              '共 ${filtered.length} 个',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: MobileTheme.textMuted,
              ),
            ),
          ),
          _PluginGroupCard(
            children: [
              for (var i = 0; i < filtered.length; i++) ...[
                if (i > 0) _PluginDivider(),
                _buildMarketPluginRow(
                  filtered[i],
                  installed: installedMap[filtered[i].pluginId],
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildMarketPluginRow(
    MarketPlugin p, {
    PluginRecord? installed,
  }) {
    final status = p.statusAgainst(installed);
    final busyStage = _installingStatus[p.pluginId];
    final busyUninstall = _uninstallingIds.contains(p.pluginId);
    final busy = busyStage != null || busyUninstall;
    final tint = _accentForCategory(p.category);

    return InkWell(
      onTap: () => _openMarketDetail(p),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: tint.withValues(alpha: MobileTheme.isDark ? 0.22 : 0.13),
                borderRadius: BorderRadius.circular(11),
              ),
              alignment: Alignment.center,
              child: Text(
                p.icon,
                style: const TextStyle(fontSize: 20),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.8,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (p.latestVersion.isNotEmpty)
                                  status == MarketPluginStatus.updateAvailable &&
                                          installed != null
                                      ? 'v${installed.version} → v${p.latestVersion}'
                                      : 'v${p.latestVersion}',
                                p.displayCategory,
                                if (p.authorName.isNotEmpty) '@${p.authorName}',
                                if (p.formattedSize.isNotEmpty) p.formattedSize,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.2,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      _buildMarketActionButton(
                        p,
                        status: status,
                        busy: busy,
                        busyLabel: busyStage ?? (busyUninstall ? '卸载中' : null),
                      ),
                    ],
                  ),
                  if (p.summary.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      p.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.2,
                        height: 1.4,
                        color: MobileTheme.textSoft,
                      ),
                    ),
                  ],
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      if (p.hasNativeMobileSupport)
                        _PluginTinyPill(
                          label: '手机原生',
                          bg: MobileTheme.accentBg,
                          fg: MobileTheme.accent,
                        ),
                      if (p.isDesktopOriented)
                        _PluginTinyPill(
                          label: '仅电脑端',
                          bg: MobileTheme.bgSubtle,
                          fg: MobileTheme.textMuted,
                        ),
                      if (p.hasBackend)
                        _PluginTinyPill(
                          label: '含节点后端',
                          bg: MobileTheme.bgSubtle,
                          fg: MobileTheme.textMuted,
                        ),
                      if (p.hasAssistantSkill)
                        _PluginTinyPill(
                          label: '助理技能',
                          bg: MobileTheme.jade.withValues(alpha: 0.13),
                          fg: MobileTheme.jade,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMarketActionButton(
    MarketPlugin p, {
    required MarketPluginStatus status,
    required bool busy,
    String? busyLabel,
  }) {
    if (busy) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: MobileTheme.accentBg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 11,
              height: 11,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: MobileTheme.accent,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              busyLabel ?? '处理中…',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: MobileTheme.accent,
              ),
            ),
          ],
        ),
      );
    }

    switch (status) {
      case MarketPluginStatus.notInstalled:
        return GestureDetector(
          onTap: () => _installOrUpgradePlugin(p),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            decoration: BoxDecoration(
              color: MobileTheme.accent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: const Text(
              '安装',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        );
      case MarketPluginStatus.updateAvailable:
        return GestureDetector(
          onTap: () => _installOrUpgradePlugin(p),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: MobileTheme.jade,
              borderRadius: BorderRadius.circular(999),
            ),
            child: const Text(
              '升级',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        );
      case MarketPluginStatus.installed:
        return GestureDetector(
          onTap: () => _openMarketDetail(p),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: MobileTheme.bgSubtle,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '已安装',
              style: TextStyle(
                fontSize: 11.8,
                fontWeight: FontWeight.w600,
                color: MobileTheme.textMuted,
              ),
            ),
          ),
        );
    }
  }
}

class _MarketPluginDetailSheet extends StatelessWidget {
  const _MarketPluginDetailSheet({
    required this.plugin,
    required this.installed,
    required this.assistantName,
    required this.onDirectInstall,
    this.busyLabel,
    this.onAuditInstall,
    this.onUninstall,
    this.onOpenInWeb,
  });

  final MarketPlugin plugin;
  final PluginRecord? installed;
  final String assistantName;
  final String? busyLabel;
  final Future<void> Function() onDirectInstall;
  final Future<void> Function()? onAuditInstall;
  final Future<void> Function()? onUninstall;
  final Future<void> Function()? onOpenInWeb;

  @override
  Widget build(BuildContext context) {
    final status = plugin.statusAgainst(installed);
    final isUpgrade = status == MarketPluginStatus.updateAvailable;
    final isInstalled = installed != null;
    final primaryLabel = isUpgrade
        ? '一键升级至 v${plugin.latestVersion}'
        : (isInstalled ? '重新校验并覆盖安装' : '一键直装至电脑节点');

    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.84,
        ),
        decoration: BoxDecoration(
          color: MobileTheme.bgCard,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: MobileTheme.border,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: MobileTheme.accentBg,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            plugin.icon,
                            style: const TextStyle(fontSize: 24),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                plugin.name,
                                style: TextStyle(
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w800,
                                  color: MobileTheme.text,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                [
                                  if (plugin.latestVersion.isNotEmpty)
                                    '最新 v${plugin.latestVersion}',
                                  if (installed != null &&
                                      installed!.version.isNotEmpty)
                                    '当前 v${installed!.version}',
                                  plugin.displayCategory,
                                  if (plugin.authorName.isNotEmpty)
                                    '@${plugin.authorName}',
                                ].join(' · '),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: MobileTheme.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      plugin.readmeMd.isNotEmpty
                          ? plugin.readmeMd
                          : plugin.summary,
                      style: TextStyle(
                        fontSize: 13.8,
                        height: 1.55,
                        color: MobileTheme.textSoft,
                      ),
                    ),
                    if (plugin.changelog.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        '更新说明',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: MobileTheme.bgSubtle,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Text(
                          plugin.changelog,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: MobileTheme.text,
                          ),
                        ),
                      ),
                    ],
                    if (plugin.files.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        '包含文件（${plugin.files.length} 个${plugin.formattedSize.isNotEmpty ? ' · ${plugin.formattedSize}' : ''}）',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: plugin.files.map((f) {
                          final isBackend = f.endsWith('.py');
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: isBackend
                                  ? MobileTheme.coralBg
                                  : MobileTheme.bgSubtle,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              f,
                              style: TextStyle(
                                fontSize: 11.2,
                                fontFamily: 'monospace',
                                color: isBackend
                                    ? MobileTheme.coral
                                    : MobileTheme.textSoft,
                              ),
                            ),
                          );
                        }).toList(growable: false),
                      ),
                    ],
                    if (plugin.sha256.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: plugin.sha256));
                          TopToast.show(context, '已复制 SHA-256 指纹');
                        },
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: MobileTheme.bgSubtle,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'SHA-256: ${plugin.sha256}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                    color: MobileTheme.textMuted,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                Icons.copy_rounded,
                                size: 14,
                                color: MobileTheme.textMuted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: isUpgrade
                              ? MobileTheme.jade
                              : MobileTheme.accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        onPressed: busyLabel != null ? null : onDirectInstall,
                        icon: Icon(
                          isUpgrade
                              ? Icons.system_update_alt_rounded
                              : Icons.download_rounded,
                          size: 18,
                        ),
                        label: Text(
                          busyLabel ?? primaryLabel,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    if (onAuditInstall != null) ...[
                      const SizedBox(height: 9),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: MobileTheme.accent,
                            side: BorderSide(
                              color: MobileTheme.accent.withValues(alpha: 0.45),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          onPressed: onAuditInstall,
                          icon: const Icon(Icons.verified_user_outlined,
                              size: 17),
                          label: Text(
                            '让$assistantName先审计源码再安装',
                            style: const TextStyle(
                              fontSize: 13.8,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (onOpenInWeb != null || onUninstall != null) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          if (onOpenInWeb != null)
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: MobileTheme.textSoft,
                                  side: BorderSide(color: MobileTheme.border),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: onOpenInWeb,
                                icon: Icon(
                                  plugin.isDesktopOriented
                                      ? Icons.desktop_mac_rounded
                                      : Icons.open_in_full_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  plugin.isDesktopOriented ? '预览电脑版' : '打开插件',
                                ),
                              ),
                            ),
                          if (onOpenInWeb != null && onUninstall != null)
                            const SizedBox(width: 10),
                          if (onUninstall != null)
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: MobileTheme.coral,
                                  side: BorderSide(
                                    color: MobileTheme.coral
                                        .withValues(alpha: 0.45),
                                  ),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                onPressed: onUninstall,
                                icon: const Icon(Icons.delete_outline_rounded,
                                    size: 16),
                                label: const Text('卸载插件'),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PluginSegmentedBar extends StatelessWidget {
  const _PluginSegmentedBar({
    required this.selectedIndex,
    required this.updatableCount,
    required this.onChanged,
  });

  final int selectedIndex;
  final int updatableCount;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final trackBg = MobileTheme.isDark
        ? Colors.white.withValues(alpha: 0.08)
        : const Color(0xFFE5E5EA).withValues(alpha: 0.85);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: trackBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          _buildSegment(
            index: 0,
            label: '已安装',
            badgeCount: 0,
          ),
          _buildSegment(
            index: 1,
            label: '插件市场',
            badgeCount: updatableCount,
          ),
        ],
      ),
    );
  }

  Widget _buildSegment({
    required int index,
    required String label,
    required int badgeCount,
  }) {
    final selected = selectedIndex == index;
    return Expanded(
      child: Material(
        color: selected ? MobileTheme.bgCard : Colors.transparent,
        borderRadius: BorderRadius.circular(9.5),
        elevation: selected && !MobileTheme.isDark ? 0.6 : 0,
        child: InkWell(
          borderRadius: BorderRadius.circular(9.5),
          onTap: selected ? null : () => onChanged(index),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7.5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? MobileTheme.text : MobileTheme.textMuted,
                  ),
                ),
                if (badgeCount > 0) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5.5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: MobileTheme.jade,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$badgeCount',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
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
}

class _MarketFilterChip extends StatelessWidget {
  const _MarketFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.highlight = false,
  });

  final String label;
  final bool selected;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeBg = highlight ? MobileTheme.jade : MobileTheme.accent;
    return Material(
      color: selected ? activeBg : MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: selected
              ? activeBg
              : (highlight
                  ? MobileTheme.jade.withValues(alpha: 0.45)
                  : MobileTheme.border),
          width: 0.8,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? Colors.white
                  : (highlight ? MobileTheme.jade : MobileTheme.textSoft),
            ),
          ),
        ),
      ),
    );
  }
}

class _PluginTinyPill extends StatelessWidget {
  const _PluginTinyPill({
    required this.label,
    required this.bg,
    required this.fg,
  });

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5.5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.2,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

class _PluginTinyAction extends StatelessWidget {
  const _PluginTinyAction({
    required this.icon,
    required this.label,
    required this.bg,
    required this.fg,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12.5, color: fg),
            const SizedBox(width: 3.5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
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
