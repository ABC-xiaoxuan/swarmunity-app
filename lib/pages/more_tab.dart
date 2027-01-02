import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/ota_update_service.dart';
import '../core/sse_client.dart';
import '../models/node_config.dart';
import '../models/pet_models.dart';
import '../models/style_mirror_models.dart';
import '../models/swarm_models.dart';
import '../models/v170_models.dart';
import '../widgets/apple_badge.dart';

class MoreTab extends StatelessWidget {
  const MoreTab({
    super.key,
    required this.node,
    required this.storage,
    required this.snapshot,
    required this.sseState,
    required this.usage,
    required this.loadingUsage,
    required this.a2aUnreadCount,
    required this.bgNotificationsEnabled,
    required this.appVersion,
    required this.otaManifestUrl,
    required this.otaAutoCheck,
    required this.checkingOta,
    this.styleMirror,
    this.onOpenStyleMirror,
    this.petState,
    this.petWeather,
    this.onOpenPetSheet,
    this.pluginPrefs = const MobilePluginPrefs(),
    this.nodePlugins = const <PluginRecord>[],
    this.onOpenPluginManager,
    this.onOpenStandalonePlugin,
    this.onOpenEngineSettings,
    this.onOpenKnowledgeMemory,
    this.onOpenPersonaBrand,
    this.onOpenServerOps,
    this.onOpenRoutines,
    this.daemonDrain,
    this.activeRoutinesCount,
    this.routinesPausedAll = false,
    this.batteryExempt,
    this.onOpenBatteryGuide,
    this.cacheSizeLabel,
    this.onOpenCacheManager,
    required this.onRefreshUsage,
    required this.onOpenDetailedUsage,
    required this.onOpenTokenReceipt,
    required this.onConfigureOtaUrl,
    required this.onToggleOtaAutoCheck,
    required this.onCheckOtaUpdate,
    required this.onOpenA2AInbox,
    required this.onToggleBgNotifications,
    required this.onTestNotification,
    required this.onOpenWebFallback,
    required this.onSwitchNode,
    required this.onReconnect,
  });

  final NodeConfig node;
  final NodeStorage storage;
  final DashboardSnapshot? snapshot;
  final SseConnectionState sseState;
  final UsageOverview? usage;
  final bool loadingUsage;
  final int a2aUnreadCount;
  final bool bgNotificationsEnabled;
  final AppVersionInfo appVersion;
  final String otaManifestUrl;
  final bool otaAutoCheck;
  final bool checkingOta;
  final StyleMirrorState? styleMirror;
  final VoidCallback? onOpenStyleMirror;
  final PetState? petState;
  final PetWeather? petWeather;
  final VoidCallback? onOpenPetSheet;
  final MobilePluginPrefs pluginPrefs;
  final List<PluginRecord> nodePlugins;
  final VoidCallback? onOpenPluginManager;
  final void Function(PluginRecord plugin)? onOpenStandalonePlugin;
  final VoidCallback? onOpenEngineSettings;
  final VoidCallback? onOpenKnowledgeMemory;
  final VoidCallback? onOpenPersonaBrand;
  final VoidCallback? onOpenServerOps;
  final VoidCallback? onOpenRoutines;
  final DaemonDrainState? daemonDrain;
  final int? activeRoutinesCount;
  final bool routinesPausedAll;
  final bool? batteryExempt;
  final VoidCallback? onOpenBatteryGuide;
  final String? cacheSizeLabel;
  final VoidCallback? onOpenCacheManager;
  final VoidCallback onRefreshUsage;
  final VoidCallback onOpenDetailedUsage;
  final VoidCallback onOpenTokenReceipt;
  final VoidCallback onConfigureOtaUrl;
  final Future<void> Function(bool enabled) onToggleOtaAutoCheck;
  final VoidCallback onCheckOtaUpdate;
  final VoidCallback onOpenA2AInbox;
  final Future<void> Function(bool enabled) onToggleBgNotifications;
  final VoidCallback onTestNotification;
  final VoidCallback onOpenWebFallback;
  final VoidCallback onSwitchNode;
  final VoidCallback onReconnect;

  (String, Color) _sseStatusInfo() {
    return switch (sseState) {
      SseConnectionState.connected => ('实时已连', MobileTheme.jade),
      SseConnectionState.connecting => ('连接中', MobileTheme.amber),
      SseConnectionState.reconnecting => ('重连中', MobileTheme.amber),
      SseConnectionState.offline => ('离线 · 重连', MobileTheme.coral),
    };
  }

  String _compactNodeHost() {
    final raw = node.normalizedBaseUrl.trim();
    return raw.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
  }

  String _compactOtaSourceLabel() {
    final raw = otaManifestUrl.trim();
    if (raw.isEmpty) return '未配置，点击填入更新清单地址';
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.host.isNotEmpty) {
      final port = (uri.hasPort && uri.port != 80 && uri.port != 443)
          ? ':${uri.port}'
          : '';
      return '${uri.host}$port';
    }
    return raw;
  }

  String _usageSummaryLine() {
    final u = usage;
    if (u == null) {
      return loadingUsage ? '查询额度中…' : '查看四引擎配额明细';
    }
    if (!u.hasAnyMetric) {
      return u.agyError ?? u.codexError ?? '查看四引擎精细额度';
    }
    final parts = <String>[];
    if (u.gemini5hPct != null) parts.add('G ${u.gemini5hPct}%');
    if (u.claude5hPct != null) parts.add('C ${u.claude5hPct}%');
    if (u.codexBalance != null) {
      parts.add('\$${u.codexBalance!.toStringAsFixed(2)}');
    } else if (u.codexTodayCost != null) {
      parts.add('今 \$${u.codexTodayCost!.toStringAsFixed(2)}');
    }
    if (parts.isEmpty) return '查看四引擎精细额度';
    return parts.join(' · ');
  }

  String _styleMirrorSummaryLine() {
    final sm = styleMirror;
    if (sm == null) return '风格档案、历史复盘与猜想预测';
    final rules = sm.profile.rules.length;
    final reviews = sm.metrics.totalReviews;
    final rate = sm.metrics.totalFeedback > 0
        ? ' · 命中 ${sm.metrics.adoptionRate.toStringAsFixed(0)}%'
        : '';
    return '$rules 条规则 · $reviews 轮复盘$rate';
  }

  String _petCompactLine() {
    final p = petState;
    final wx = petWeather;
    if (wx != null && wx.ok) {
      return '${wx.icon} ${wx.tempDisplay} · 饱食 ${p != null ? '${p.vitals.hunger.round()}%' : '--'}';
    }
    if (p != null) {
      return '饱食 ${p.vitals.hunger.round()}% · 喝水 ${p.daily.waterToday}/${p.config.waterGoal}';
    }
    return '天气、喂饭与换装';
  }

  String _pluginCompactLine() {
    final enabledNode = nodePlugins.where((p) => p.enabled).length;
    if (nodePlugins.isNotEmpty) {
      return '节点 $enabledNode 个运行 · 市场';
    }
    return '本地 ${pluginPrefs.enabledCount}/3 · 官方市场';
  }

  String _enginesSummaryLine() {
    final list = snapshot?.allEngines ?? const <EngineRegistryEntry>[];
    if (list.isEmpty) return '开关各对话引擎与 OpenCode 自定义接口商';
    final alive = list.where((e) => e.alive).length;
    final enabled = list.where((e) => e.enabled).length;
    return '已启用 $enabled/${list.length} 个引擎 · $alive 个常驻运行';
  }

  String _serverOpsSummaryLine() {
    final dr = daemonDrain;
    if (dr?.isRestarting == true) return '3722 后台正在重启中…';
    if (dr?.isCountdown == true) {
      return '全员空闲，${dr!.remainingCountdownSec}s 后自动重启 3722';
    }
    if (dr?.armed == true) {
      return '已预约重启 · 等待 ${dr!.busyCount} 个运行中任务';
    }
    return '服务端更新、热重载 3721、预约重启与会话瘦身';
  }

  List<Widget> _withInsetDividers(List<Widget> rows) {
    final out = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) out.add(_InsetDivider());
      out.add(rows[i]);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final (sseLabel, sseColor) = _sseStatusInfo();
    final quickPlugins = nodePlugins
        .where((p) => p.supportsStandaloneView && !p.hasNativeMobileSupport)
        .toList(growable: false);

    // 决定 2×2 高频宫格的 4 个格子，保证在任意配置下无空洞、不重复
    final styleInBento = onOpenStyleMirror != null && onOpenPetSheet == null;
    final webInBento =
        onOpenPluginManager == null && onOpenPetSheet == null && !styleInBento;

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 18,
        title: Text(
          '设置',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
            color: MobileTheme.text,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: onReconnect,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: sseColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: sseColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      sseLabel,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: sseColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
        children: [
          // ── 顶部当前节点 Hero 卡片 ──
          _buildHeroNodeCard(sseColor),
          const SizedBox(height: 14),

          // ── 核心高频 2×2 Bento 快捷宫格 ──
          _buildQuickBentoGrid(
            styleInBento: styleInBento,
            webInBento: webInBento,
          ),

          // 若思维镜像未占入宫格（因为灵宠已占第 4 格），以紧凑单行卡紧跟展示
          if (onOpenStyleMirror != null && !styleInBento) ...[
            const SizedBox(height: 10),
            _InsetGroup(
              children: [
                _SettingsRow(
                  icon: Icons.psychology_alt_rounded,
                  iconBg: const Color(0xFF5856D6),
                  title: '思维镜像与预测',
                  subtitle: _styleMirrorSummaryLine(),
                  trailingValue: styleMirror != null
                      ? 'v${styleMirror!.profile.version}'
                      : null,
                  onTap: onOpenStyleMirror,
                ),
              ],
            ),
          ],

          // ── 独立全宽「已装扩展 · 快捷打开」卡片 ──
          if (onOpenStandalonePlugin != null && quickPlugins.isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildQuickPluginsCard(quickPlugins),
          ],

          // ── 分组 0：办公机引擎、知识记忆、人设形象、定时提醒与服务维护 ──
          if (onOpenEngineSettings != null ||
              onOpenKnowledgeMemory != null ||
              onOpenPersonaBrand != null ||
              onOpenRoutines != null ||
              onOpenServerOps != null) ...[
            const SizedBox(height: 20),
            const _SectionHeader(title: '办公机与自动化'),
            _InsetGroup(
              children: _withInsetDividers(<Widget>[
                if (onOpenEngineSettings != null)
                  _SettingsRow(
                    icon: Icons.memory_rounded,
                    iconBg: const Color(0xFF007AFF),
                    title: '引擎与模型管理',
                    subtitle: _enginesSummaryLine(),
                    onTap: onOpenEngineSettings,
                  ),
                if (onOpenKnowledgeMemory != null)
                  _SettingsRow(
                    icon: Icons.auto_stories_rounded,
                    iconBg: const Color(0xFF34C759),
                    title: '长期知识记忆库',
                    subtitle: '跨会话记忆页、归档检索与快照回滚',
                    onTap: onOpenKnowledgeMemory,
                  ),
                if (onOpenPersonaBrand != null)
                  _SettingsRow(
                    icon: Icons.face_retouching_natural_rounded,
                    iconBg: const Color(0xFFFF2D55),
                    title: '助理人设与形象',
                    subtitle: '品牌名称、头像、人设语气与角色包迁移',
                    onTap: onOpenPersonaBrand,
                  ),
                if (onOpenRoutines != null)
                  _SettingsRow(
                    icon: Icons.alarm_rounded,
                    iconBg: const Color(0xFFFF9500),
                    title: '定时提醒与巡检',
                    subtitle: routinesPausedAll
                        ? '已全局暂停全部定时计划'
                        : '管理办公机一次性提醒与周期例程',
                    trailingValue: routinesPausedAll
                        ? '已暂停'
                        : (activeRoutinesCount != null
                            ? '$activeRoutinesCount 启用'
                            : null),
                    trailingValueColor: routinesPausedAll
                        ? MobileTheme.amber
                        : MobileTheme.jade,
                    onTap: onOpenRoutines,
                  ),
                if (onOpenServerOps != null)
                  _SettingsRow(
                    icon: Icons.dns_rounded,
                    iconBg: const Color(0xFF5856D6),
                    title: '电脑端服务维护',
                    subtitle: _serverOpsSummaryLine(),
                    trailingValue: daemonDrain?.isRestarting == true
                        ? '重启中'
                        : daemonDrain?.armed == true
                            ? '已预约重启'
                            : null,
                    trailingValueColor: MobileTheme.amber,
                    onTap: onOpenServerOps,
                  ),
              ]),
            ),
          ],

          const SizedBox(height: 20),

          // ── 分组 1：外观主题 ──
          _SectionHeader(
            title: '外观主题',
            trailing: Text(
              MobileTheme.mode.label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: MobileTheme.textMuted,
              ),
            ),
          ),
          _buildThemeSelectorCard(),
          const SizedBox(height: 20),

          // ── 分组 2：消息通知与保活（独立清爽短组） ──
          const _SectionHeader(title: '消息通知与保活'),
          _InsetGroup(
            children: [
              _SettingsSwitchRow(
                icon: Icons.notifications_active_rounded,
                iconBg: const Color(0xFFFF3B30),
                title: '后台保活通知',
                subtitle: '锁屏或切后台时弹窗直达会话',
                value: bgNotificationsEnabled,
                onChanged: onToggleBgNotifications,
              ),
              if (onOpenBatteryGuide != null) ...[
                _InsetDivider(),
                _SettingsRow(
                  icon: Icons.battery_charging_full_rounded,
                  iconBg: const Color(0xFF34C759),
                  title: '后台防杀与电池白名单',
                  subtitle: '国产机型建议开启忽略电池优化',
                  trailingValue: batteryExempt == true
                      ? '已豁免'
                      : batteryExempt == false
                          ? '建议开启'
                          : '查看指引',
                  trailingValueColor: batteryExempt == true
                      ? MobileTheme.jade
                      : batteryExempt == false
                          ? MobileTheme.amber
                          : null,
                  onTap: onOpenBatteryGuide,
                ),
              ],
              _InsetDivider(),
              _SettingsRow(
                icon: Icons.notification_add_rounded,
                iconBg: const Color(0xFFFF9F0A),
                title: '发送测试通知',
                onTap: onTestNotification,
              ),
            ],
          ),
          const SizedBox(height: 20),

          // ── 分组 3：应用更新（OTA，独立清爽短组） ──
          _SectionHeader(
            title: '应用更新（OTA）',
            trailing: Text(
              'v${appVersion.versionName}',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: MobileTheme.textMuted,
              ),
            ),
          ),
          _InsetGroup(
            children: [
              _SettingsRow(
                icon: Icons.system_update_alt_rounded,
                iconBg: const Color(0xFF5856D6),
                title: checkingOta ? '正在检查新版本…' : '立即检查更新',
                subtitle: '在线下载正式签名包并校验 SHA-256',
                trailing: checkingOta
                    ? SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: MobileTheme.accent,
                        ),
                      )
                    : Icon(
                        Icons.chevron_right_rounded,
                        size: 19,
                        color: MobileTheme.textMuted.withValues(alpha: 0.7),
                      ),
                onTap: checkingOta ? null : onCheckOtaUpdate,
              ),
              _InsetDivider(),
              _SettingsSwitchRow(
                icon: Icons.autorenew_rounded,
                iconBg: const Color(0xFF34C759),
                title: '启动自动检查更新',
                value: otaAutoCheck,
                onChanged: onToggleOtaAutoCheck,
              ),
              _InsetDivider(),
              _SettingsRow(
                icon: Icons.cloud_download_rounded,
                iconBg: const Color(0xFF32ADE6),
                title: 'OTA 更新源',
                subtitle: _compactOtaSourceLabel(),
                trailingValue: otaManifestUrl.isNotEmpty ? '已配置' : '未配置',
                trailingValueColor:
                    otaManifestUrl.isNotEmpty ? MobileTheme.jade : null,
                onTap: onConfigureOtaUrl,
              ),
            ],
          ),
          const SizedBox(height: 20),

          // ── 分组 4：网页与存储 ──
          const _SectionHeader(title: '网页与存储'),
          _InsetGroup(
            children: [
              if (!webInBento) ...[
                _SettingsRow(
                  icon: Icons.public_rounded,
                  iconBg: const Color(0xFF30B0C7),
                  title: '完整网页版工作台',
                  subtitle: '语音通话、画廊等全量桌面网页能力',
                  onTap: onOpenWebFallback,
                ),
                _InsetDivider(),
              ],
              _SettingsRow(
                icon: Icons.open_in_browser_rounded,
                iconBg: const Color(0xFF8E8E93),
                title: '在系统浏览器打开',
                trailing: Icon(
                  Icons.open_in_new_rounded,
                  size: 16.5,
                  color: MobileTheme.textMuted.withValues(alpha: 0.75),
                ),
                onTap: () {
                  final uri = Uri.tryParse(node.entryUrl);
                  if (uri != null) {
                    launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
              if (onOpenCacheManager != null) ...[
                _InsetDivider(),
                _SettingsRow(
                  icon: Icons.cleaning_services_rounded,
                  iconBg: const Color(0xFFFF9500),
                  title: '存储与缓存管理',
                  subtitle: '灵宠素材、网页临时数据与图片缓存',
                  trailingValue: cacheSizeLabel,
                  onTap: onOpenCacheManager,
                ),
              ],
            ],
          ),

          const SizedBox(height: 22),
          Center(
            child: Text(
              'Swarmunity Android · ${appVersion.displayLabel}',
              style: TextStyle(
                fontSize: 11.5,
                color: MobileTheme.textMuted.withValues(alpha: 0.8),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickBentoGrid({
    required bool styleInBento,
    required bool webInBento,
  }) {
    final tiles = <Widget>[
      // 1. 额度监控（带「小票」快捷胶囊 + 轻点刷新）
      _BentoCard(
        icon: Icons.bar_chart_rounded,
        iconBg: const Color(0xFF007AFF),
        title: '额度监控',
        subtitle: _usageSummaryLine(),
        subtitleColor: usage?.lowAlert == true ? MobileTheme.coral : null,
        onTap: onOpenDetailedUsage,
        topRight: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pluginPrefs.tokenReceiptEnabled)
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onOpenTokenReceipt();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: MobileTheme.accentBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.receipt_long_rounded,
                        size: 12,
                        color: MobileTheme.accent,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '小票',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              GestureDetector(
                onTap: loadingUsage ? null : onRefreshUsage,
                child: loadingUsage
                    ? SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: MobileTheme.accent,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        size: 16,
                        color: MobileTheme.textMuted,
                      ),
              ),
          ],
        ),
      ),

      // 2. 跨节点站内信
      _BentoCard(
        icon: Icons.mail_rounded,
        iconBg: const Color(0xFFFF9500),
        title: '跨节点站内信',
        subtitle: a2aUnreadCount > 0
            ? '${formatBadgeCount(a2aUnreadCount)} 条未读来信'
            : 'A2A 消息收件箱',
        subtitleColor: a2aUnreadCount > 0 ? MobileTheme.coral : null,
        onTap: onOpenA2AInbox,
        topRight: a2aUnreadCount > 0
            ? AppleCountBadge(
                count: a2aUnreadCount,
                size: 20,
                fontSize: 10.5,
              )
            : null,
      ),

      // 3. 插件管理（若传入）
      if (onOpenPluginManager != null)
        _BentoCard(
          icon: Icons.extension_rounded,
          iconBg: const Color(0xFFAF52DE),
          title: '插件管理',
          subtitle: _pluginCompactLine(),
          onTap: onOpenPluginManager!,
          topRight: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
            decoration: BoxDecoration(
              color: MobileTheme.bgSubtle,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '${pluginPrefs.enabledCount}/3',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: MobileTheme.textMuted,
              ),
            ),
          ),
        ),

      // 4. 大肥鱼灵宠（若开启）或思维镜像（无灵宠时补位）或网页版（保底）
      if (onOpenPetSheet != null)
        _BentoCard(
          icon: Icons.pets_rounded,
          iconBg: const Color(0xFF32ADE6),
          title: '大肥鱼灵宠',
          subtitle: _petCompactLine(),
          onTap: onOpenPetSheet!,
          topRight: petState != null
              ? Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF32ADE6).withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '♥ ${petState!.vitals.affection}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0A84FF),
                    ),
                  ),
                )
              : null,
        )
      else if (styleInBento)
        _BentoCard(
          icon: Icons.psychology_alt_rounded,
          iconBg: const Color(0xFF5856D6),
          title: '思维镜像与预测',
          subtitle: _styleMirrorSummaryLine(),
          onTap: onOpenStyleMirror!,
          topRight: styleMirror != null
              ? Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: MobileTheme.bgSubtle,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'v${styleMirror!.profile.version}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                )
              : null,
        ),
    ];

    if (webInBento || tiles.length.isOdd) {
      tiles.add(
        _BentoCard(
          icon: Icons.public_rounded,
          iconBg: const Color(0xFF30B0C7),
          title: '完整网页版',
          subtitle: '语音与画廊全量版',
          onTap: onOpenWebFallback,
        ),
      );
    }

    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 10));
      rows.add(
        Row(
          children: [
            Expanded(child: tiles[i]),
            const SizedBox(width: 10),
            Expanded(
              child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox.shrink(),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }

  Widget _buildQuickPluginsCard(List<PluginRecord> quickPlugins) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(
          title: '已装扩展 · 一键打开',
          trailing: onOpenPluginManager != null
              ? GestureDetector(
                  onTap: onOpenPluginManager,
                  child: Text(
                    '插件市场 ›',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.accent,
                    ),
                  ),
                )
              : null,
        ),
        _InsetGroup(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: quickPlugins.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final p = quickPlugins[idx];
                    return Material(
                      color: MobileTheme.accentBg,
                      borderRadius: BorderRadius.circular(10),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onOpenStandalonePlugin?.call(p);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 7,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _quickPluginIcon(p.id),
                                size: 14.5,
                                color: MobileTheme.accent,
                              ),
                              const SizedBox(width: 5.5),
                              Text(
                                p.name,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: MobileTheme.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  IconData _quickPluginIcon(String id) => switch (id) {
        'work-heatmap' => Icons.grid_view_rounded,
        'wallpaper-studio' => Icons.wallpaper_rounded,
        'im-file-sender' => Icons.send_to_mobile_rounded,
        _ => Icons.extension_rounded,
      };

  Widget _buildHeroNodeCard(Color sseColor) {
    final snap = snapshot;
    final engines = <(String, bool)>[
      ('agy', snap?.acpAlive ?? false),
      ('Codex', snap?.codexAlive ?? false),
      ('OpenCode', snap?.opencodeAlive ?? false),
      if (snap?.kiroAvailable == true || snap?.kiroAlive == true)
        ('Kiro', snap?.kiroAlive ?? false),
    ];

    return Container(
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: MobileTheme.isDark
              ? MobileTheme.border
              : MobileTheme.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
        boxShadow: MobileTheme.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 12,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 12, 12),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: MobileTheme.border.withValues(alpha: 0.8),
                          width: 0.8,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.asset(
                        'assets/icon/app_icon_ui.png',
                        width: 46,
                        height: 46,
                        cacheWidth: 144,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          color: MobileTheme.accentBg,
                          child: Icon(
                            Icons.hub_rounded,
                            color: MobileTheme.accent,
                            size: 24,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: sseColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: MobileTheme.bgCard,
                            width: 2.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        node.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: MobileTheme.text,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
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
                              node.mode.label,
                              style: TextStyle(
                                fontSize: 10.2,
                                fontWeight: FontWeight.w600,
                                color: MobileTheme.textSoft,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _compactNodeHost(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.8,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: MobileTheme.bgSubtle,
                  borderRadius: BorderRadius.circular(999),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onSwitchNode,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6.5,
                      ),
                      child: Text(
                        '切换节点',
                        style: TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w600,
                          color: MobileTheme.accent,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.6,
            indent: 14,
            endIndent: 14,
            color: MobileTheme.border,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8.5),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: engines.map((e) {
                      final alive = e.$2;
                      final dotColor = alive
                          ? MobileTheme.jade
                          : MobileTheme.textMuted.withValues(alpha: 0.45);
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            e.$1,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight:
                                  alive ? FontWeight.w600 : FontWeight.w500,
                              color: alive
                                  ? MobileTheme.textSoft
                                  : MobileTheme.textMuted,
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
                if (snap != null)
                  Text(
                    '${snap.items.length} 会话',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: MobileTheme.textMuted,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThemeSelectorCard() {
    final current = MobileTheme.mode;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: MobileTheme.isDark
              ? MobileTheme.border
              : MobileTheme.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
        boxShadow: MobileTheme.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.025),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Row(
        children: AppThemeMode.values.map((m) {
          final selected = current == m;
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _ThemeOptionTile(
                mode: m,
                selected: selected,
                onTap: () => MobileTheme.setMode(m, storage: storage),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _BentoCard extends StatelessWidget {
  const _BentoCard({
    required this.icon,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.subtitleColor,
    this.topRight,
  });

  final IconData icon;
  final Color iconBg;
  final String title;
  final String subtitle;
  final Color? subtitleColor;
  final Widget? topRight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: MobileTheme.isDark
              ? MobileTheme.border
              : MobileTheme.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
        boxShadow: MobileTheme.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.025),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 11, 11, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    _IconBadge(icon: icon, bgColor: iconBg),
                    const Spacer(),
                    ?topRight,
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                    color: MobileTheme.text,
                  ),
                ),
                const SizedBox(height: 2.5),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: subtitleColor ?? MobileTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeOptionTile extends StatelessWidget {
  const _ThemeOptionTile({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final AppThemeMode mode;
  final bool selected;
  final VoidCallback onTap;

  String get _shortLabel => switch (mode) {
        AppThemeMode.appleLight => 'Apple 浅',
        AppThemeMode.paperLight => '宣纸浅',
        AppThemeMode.obsidianDark => '墨曜深',
        AppThemeMode.system => '跟随系统',
      };

  @override
  Widget build(BuildContext context) {
    final (bg, card, accent) = switch (mode) {
      AppThemeMode.appleLight => (
          const Color(0xFFF2F2F7),
          const Color(0xFFFFFFFF),
          const Color(0xFF007AFF),
        ),
      AppThemeMode.paperLight => (
          const Color(0xFFF5F1E8),
          const Color(0xFFFFFDF8),
          const Color(0xFFC26A2B),
        ),
      AppThemeMode.obsidianDark => (
          const Color(0xFF0F1117),
          const Color(0xFF1A1E2A),
          const Color(0xFF5E9EFF),
        ),
      AppThemeMode.system => (
          const Color(0xFFF2F2F7),
          const Color(0xFF1A1E2A),
          const Color(0xFF007AFF),
        ),
    };

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 50,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: selected ? MobileTheme.accent : MobileTheme.border,
                width: selected ? 2.0 : 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: mode == AppThemeMode.system
                ? Row(
                    children: [
                      Expanded(
                        child: Container(
                          color: const Color(0xFFF2F2F7),
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
                                height: 6,
                                width: 16,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF007AFF),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                height: 14,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          color: const Color(0xFF10131C),
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
                                height: 6,
                                width: 14,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF5E9EFF),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                height: 14,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1D2230),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 14,
                              height: 5,
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                            const Spacer(),
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.35),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Container(
                          height: 11,
                          decoration: BoxDecoration(
                            color: card,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          height: 8,
                          width: 34,
                          decoration: BoxDecoration(
                            color: card.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 6),
          Text(
            _shortLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? MobileTheme.accent : MobileTheme.textSoft,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 7),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: MobileTheme.textMuted,
              letterSpacing: 0.1,
            ),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

class _InsetGroup extends StatelessWidget {
  const _InsetGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: MobileTheme.isDark
              ? MobileTheme.border
              : MobileTheme.border.withValues(alpha: 0.65),
          width: 0.8,
        ),
        boxShadow: MobileTheme.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.025),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }
}

class _InsetDivider extends StatelessWidget {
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

class _IconBadge extends StatelessWidget {
  const _IconBadge({
    required this.icon,
    required this.bgColor,
  });

  final IconData icon;
  final Color bgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        icon,
        size: 17.5,
        color: Colors.white,
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.iconBg,
    required this.title,
    this.subtitle,
    this.trailingValue,
    this.trailingValueColor,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final Color iconBg;
  final String title;
  final String? subtitle;
  final String? trailingValue;
  final Color? trailingValueColor;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 14,
          vertical: subtitle != null ? 10 : 12,
        ),
        child: Row(
          children: [
            _IconBadge(icon: icon, bgColor: iconBg),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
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
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 1.5),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (trailing != null)
              trailing!
            else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (trailingValue != null) ...[
                    Text(
                      trailingValue!,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: trailingValueColor ?? MobileTheme.textMuted,
                      ),
                    ),
                    const SizedBox(width: 2),
                  ],
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 19,
                    color: MobileTheme.textMuted.withValues(alpha: 0.7),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSwitchRow extends StatelessWidget {
  const _SettingsSwitchRow({
    required this.icon,
    required this.iconBg,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final Color iconBg;
  final String title;
  final String? subtitle;
  final bool value;
  final Future<void> Function(bool enabled) onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onChanged(!value);
      },
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 14,
          vertical: subtitle != null ? 8.5 : 8,
        ),
        child: Row(
          children: [
            _IconBadge(icon: icon, bgColor: iconBg),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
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
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 1.5),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            _IosToggleSwitch(value: value),
          ],
        ),
      ),
    );
  }
}

class _IosToggleSwitch extends StatelessWidget {
  const _IosToggleSwitch({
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
