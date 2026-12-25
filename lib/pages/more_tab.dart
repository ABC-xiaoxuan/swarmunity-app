import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/mobile_theme.dart';
import '../core/node_storage.dart';
import '../core/ota_update_service.dart';
import '../core/sse_client.dart';
import '../models/node_config.dart';
import '../models/style_mirror_models.dart';
import '../models/swarm_models.dart';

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

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final snap = snapshot;
    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bgElev,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '设置与监控',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: MobileTheme.border),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          _buildNodeCard(snap),
          const SizedBox(height: 14),
          _buildThemeCard(),
          const SizedBox(height: 14),
          if (onOpenStyleMirror != null) ...[
            _buildStyleMirrorCard(),
            const SizedBox(height: 14),
          ],
          _buildUsageCard(),
          const SizedBox(height: 14),
          _SectionCard(
            title: '应用更新（自有服务器 OTA）',
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.cloud_download_outlined,
                  color: MobileTheme.accent,
                ),
                title: Text(
                  'OTA 更新清单地址',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  otaManifestUrl.isNotEmpty
                      ? otaManifestUrl
                      : '未配置，点击填入你的服务器 latest.json 地址',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                trailing: Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: MobileTheme.textMuted,
                ),
                onTap: onConfigureOtaUrl,
              ),
              Divider(height: 1, color: MobileTheme.border),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: Icon(
                  Icons.autorenew_rounded,
                  color: MobileTheme.jade,
                ),
                title: Text(
                  '启动时自动检查更新',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '配置服务器地址后自动对比新版本并提醒覆盖安装',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                value: otaAutoCheck,
                activeThumbColor: MobileTheme.onAccent,
                activeTrackColor: MobileTheme.accent,
                onChanged: onToggleOtaAutoCheck,
              ),
              Divider(height: 1, color: MobileTheme.border),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: checkingOta
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: MobileTheme.accent,
                        ),
                      )
                    : Icon(
                        Icons.system_update_alt_rounded,
                        color: MobileTheme.indigo,
                      ),
                title: Text(
                  checkingOta ? '正在检查新版本…' : '立即检查更新',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '当前版本：${appVersion.displayLabel}',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: MobileTheme.textMuted,
                ),
                onTap: checkingOta ? null : onCheckOtaUpdate,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _SectionCard(
            title: '跨节点协作',
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Badge(
                  isLabelVisible: a2aUnreadCount > 0,
                  label: Text('$a2aUnreadCount'),
                  backgroundColor: MobileTheme.coral,
                  child: Icon(
                    Icons.mail_outline_rounded,
                    color: MobileTheme.amber,
                  ),
                ),
                title: Text(
                  '站内信（A2A 收件箱）',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  a2aUnreadCount > 0
                      ? '有 $a2aUnreadCount 条未读节点来信，点击查看与回复'
                      : '查看跨节点往来信件或向其他节点发信',
                  style: TextStyle(
                    fontSize: 12,
                    color: MobileTheme.textMuted,
                  ),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: MobileTheme.textMuted,
                ),
                onTap: onOpenA2AInbox,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _SectionCard(
            title: '系统级通知',
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: Icon(
                  Icons.notifications_active_outlined,
                  color: MobileTheme.amber,
                ),
                title: Text(
                  '后台保活系统通知',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '锁屏或切到其他应用时实时弹通知，点击直达对应会话',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                value: bgNotificationsEnabled,
                activeThumbColor: MobileTheme.onAccent,
                activeTrackColor: MobileTheme.accent,
                onChanged: onToggleBgNotifications,
              ),
              Divider(height: 1, color: MobileTheme.border),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.notification_add_outlined,
                  color: MobileTheme.amber,
                ),
                title: Text(
                  '测试系统通知',
                  style: TextStyle(fontSize: 14.5, color: MobileTheme.text),
                ),
                subtitle: Text(
                  '立即发一条通知栏横幅检查弹窗与跳转效果',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: MobileTheme.textMuted,
                ),
                onTap: onTestNotification,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _SectionCard(
            title: '低频高级功能（网页兜底）',
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.public_rounded,
                  color: MobileTheme.indigo,
                ),
                title: Text(
                  '打开完整网页版工作台',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '用于插件管理、角色包、语音通话、成果画廊等全量功能',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: MobileTheme.textMuted,
                ),
                onTap: onOpenWebFallback,
              ),
              Divider(height: 1, color: MobileTheme.border),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.open_in_browser_rounded,
                  color: MobileTheme.textSoft,
                ),
                title: Text(
                  '在系统浏览器中打开',
                  style: TextStyle(fontSize: 14.5, color: MobileTheme.text),
                ),
                subtitle: Text(
                  node.normalizedBaseUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                trailing: Icon(
                  Icons.open_in_new_rounded,
                  size: 18,
                  color: MobileTheme.textMuted,
                ),
                onTap: () {
                  final uri = Uri.tryParse(node.entryUrl);
                  if (uri != null) {
                    launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          _SectionCard(
            title: '连接与切换',
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.sync_rounded,
                  color: MobileTheme.jade,
                ),
                title: Text(
                  '重新连接实时流',
                  style: TextStyle(fontSize: 14.5, color: MobileTheme.text),
                ),
                subtitle: Text(
                  '网络切换（Wi-Fi / 5G）后可手动刷新长连接',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                onTap: onReconnect,
              ),
              Divider(height: 1, color: MobileTheme.border),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.swap_horiz_rounded,
                  color: MobileTheme.amber,
                ),
                title: Text(
                  '切换其他 Swarmunity 节点',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '返回节点列表页管理或选择另一台主机',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: MobileTheme.textMuted,
                ),
                onTap: onSwitchNode,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildThemeCard() {
    final current = MobileTheme.mode;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MobileTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.palette_outlined,
                size: 18,
                color: MobileTheme.accent,
              ),
              const SizedBox(width: 6),
              Text(
                '外观主题',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: MobileTheme.text,
                ),
              ),
              const Spacer(),
              Text(
                current.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: MobileTheme.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            current.description,
            style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: AppThemeMode.values.map((m) {
              final selected = current == m;
              return ChoiceChip(
                label: Text(m.label),
                selected: selected,
                onSelected: (_) => MobileTheme.setMode(m, storage: storage),
                showCheckmark: false,
                selectedColor: MobileTheme.accent,
                backgroundColor: MobileTheme.bgSubtle,
                side: BorderSide(
                  color: selected ? MobileTheme.accent : MobileTheme.border,
                ),
                labelStyle: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? MobileTheme.onAccent : MobileTheme.textSoft,
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildStyleMirrorCard() {
    final sm = styleMirror;
    final prof = sm?.profile;
    final m = sm?.metrics;
    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: MobileTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpenStyleMirror,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.psychology_alt_rounded,
                    size: 19,
                    color: MobileTheme.indigo,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '🧠 思维镜像与猜想预测',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                  ),
                  if (prof != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: MobileTheme.indigoBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'v${prof.version}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: MobileTheme.indigo,
                        ),
                      ),
                    ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 19,
                    color: MobileTheme.textMuted,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (sm == null)
                Text(
                  '查看长期风格档案、决策规则、历史复盘、预测命中反馈与长效学习设置',
                  style: TextStyle(
                    fontSize: 12,
                    color: MobileTheme.textMuted,
                    height: 1.4,
                  ),
                )
              else ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _MetricChip(
                      label: '决策规则',
                      value: '${prof!.rules.length} 条',
                    ),
                    _MetricChip(
                      label: '历史复盘',
                      value: '${m!.totalReviews} 轮',
                    ),
                    _MetricChip(
                      label: '预测命中',
                      value: m.totalFeedback > 0
                          ? '${m.adoptionRate.toStringAsFixed(1)}%'
                          : '—',
                    ),
                  ],
                ),
                if (prof.identitySummary.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    prof.identitySummary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: MobileTheme.textSoft,
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildUsageCard() {
    final u = usage;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: (u?.lowAlert == true)
              ? MobileTheme.coralBorder
              : MobileTheme.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.bar_chart_rounded,
                size: 18,
                color: MobileTheme.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '额度监控与 Token 小票',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    if (u != null && u.fetchedLocal.isNotEmpty)
                      Text(
                        '更新于 ${u.fetchedLocal}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新额度',
                visualDensity: VisualDensity.compact,
                icon: loadingUsage
                    ? SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: MobileTheme.accent,
                        ),
                      )
                    : Icon(
                        Icons.refresh_rounded,
                        size: 18,
                        color: MobileTheme.textMuted,
                      ),
                onPressed: loadingUsage ? null : onRefreshUsage,
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (u == null)
            Text(
              loadingUsage ? '正在查询节点额度…' : '点右上角刷新查询最新额度与今日消费',
              style: TextStyle(fontSize: 12.5, color: MobileTheme.textMuted),
            )
          else if (!u.hasAnyMetric)
            Text(
              u.agyError ?? u.codexError ?? '点击下方查看四引擎精细额度与本地 Token 小票',
              style: TextStyle(fontSize: 12.5, color: MobileTheme.textMuted),
            )
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (u.gemini5hPct != null)
                  _MetricChip(
                    label: 'Gemini 5h',
                    value: '${u.gemini5hPct}%',
                    warn: u.gemini5hPct! < 20,
                  ),
                if (u.geminiWeeklyPct != null)
                  _MetricChip(
                    label: 'Gemini 周余',
                    value: '${u.geminiWeeklyPct}%',
                    warn: u.geminiWeeklyPct! < 20,
                  ),
                if (u.claude5hPct != null)
                  _MetricChip(
                    label: 'Claude 5h',
                    value: '${u.claude5hPct}%',
                    warn: u.claude5hPct! < 20,
                  ),
                if (u.claudeWeeklyPct != null)
                  _MetricChip(
                    label: 'Claude 周余',
                    value: '${u.claudeWeeklyPct}%',
                    warn: u.claudeWeeklyPct! < 20,
                  ),
                if (u.codexBalance != null)
                  _MetricChip(
                    label: 'Codex 余额',
                    value: '\$${u.codexBalance!.toStringAsFixed(2)}',
                    warn: u.codexBalance! < 5.0,
                  ),
                if (u.codexTodayCost != null)
                  _MetricChip(
                    label: '今日花费',
                    value: '\$${u.codexTodayCost!.toStringAsFixed(2)}',
                  ),
              ],
            ),
            if (u.lowAlert && u.lowReason.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '提示：${u.lowReason}',
                style: TextStyle(
                  fontSize: 12,
                  color: MobileTheme.coral,
                ),
              ),
            ],
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onOpenDetailedUsage,
                  icon: const Icon(Icons.insights_rounded, size: 16),
                  label: const Text(
                    '详细额度',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: MobileTheme.text,
                    side: BorderSide(color: MobileTheme.borderStrong),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: onOpenTokenReceipt,
                  icon: const Icon(Icons.receipt_long_rounded, size: 16),
                  label: const Text(
                    'Token 小票',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileTheme.accent,
                    foregroundColor: MobileTheme.onAccent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNodeCard(DashboardSnapshot? snap) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: MobileTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: MobileTheme.accentBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: MobileTheme.accentBorder),
                ),
                child: Icon(
                  Icons.hub_rounded,
                  color: MobileTheme.accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      node.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    Text(
                      '${node.mode.label} · ${node.normalizedBaseUrl}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _EnginePill(
                label: 'agy',
                alive: snap?.acpAlive ?? false,
                pid: snap?.acpPid,
              ),
              _EnginePill(
                label: 'Codex',
                alive: snap?.codexAlive ?? false,
                pid: snap?.codexPid,
              ),
              _EnginePill(
                label: 'OpenCode',
                alive: snap?.opencodeAlive ?? false,
                pid: snap?.opencodePid,
              ),
              if (snap?.kiroAvailable == true || snap?.kiroAlive == true)
                _EnginePill(
                  label: 'Kiro',
                  alive: snap?.kiroAlive ?? false,
                  pid: snap?.kiroPid,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({
    required this.label,
    required this.value,
    this.warn = false,
  });

  final String label;
  final String value;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: warn ? MobileTheme.coralBg : MobileTheme.bgSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: warn ? MobileTheme.coralBorder : MobileTheme.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 10.5, color: MobileTheme.textMuted),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: warn ? MobileTheme.coral : MobileTheme.text,
            ),
          ),
        ],
      ),
    );
  }
}

class _EnginePill extends StatelessWidget {
  const _EnginePill({
    required this.label,
    required this.alive,
    this.pid,
  });

  final String label;
  final bool alive;
  final int? pid;

  @override
  Widget build(BuildContext context) {
    final color = alive ? MobileTheme.jade : MobileTheme.textMuted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            alive && pid != null ? '$label ($pid)' : label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: MobileTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: MobileTheme.textMuted,
              ),
            ),
            const SizedBox(height: 4),
            ...children,
          ],
        ),
      ),
    );
  }
}
