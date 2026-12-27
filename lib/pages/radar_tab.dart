import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import '../widgets/brand_avatar.dart';
import '../widgets/top_toast.dart';

/// 1:1 复刻 `MobileApp.jsx` 的「📡 聊天提示板」Tab（RadarBoard）。
class RadarTab extends StatefulWidget {
  const RadarTab({
    super.key,
    required this.api,
    required this.brand,
    required this.radar,
    required this.onRefresh,
  });

  final SwarmApiClient api;
  final BrandInfo brand;
  final RadarOverview? radar;
  final Future<void> Function() onRefresh;

  @override
  State<RadarTab> createState() => _RadarTabState();
}

class _RadarTabState extends State<RadarTab> {
  String _filter = 'pending'; // pending | scheduled | dismissed
  bool _busy = false;
  final Set<String> _busyItemIds = <String>{};
  Timer? _scanPollTimer;
  bool _pollingInFlight = false;

  @override
  void initState() {
    super.initState();
    _syncScanPolling();
  }

  @override
  void didUpdateWidget(covariant RadarTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncScanPolling();
  }

  @override
  void dispose() {
    _scanPollTimer?.cancel();
    _scanPollTimer = null;
    super.dispose();
  }

  void _syncScanPolling() {
    final scanning = widget.radar?.scanning == true;
    if (scanning) {
      _scanPollTimer ??= Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) async {
          if (_pollingInFlight || !mounted) return;
          _pollingInFlight = true;
          try {
            await widget.onRefresh();
          } finally {
            _pollingInFlight = false;
          }
        },
      );
    } else {
      _scanPollTimer?.cancel();
      _scanPollTimer = null;
    }
  }

  Future<void> _triggerScan() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.api.triggerRadarScan();
      await widget.onRefresh();
      _showSnack('已触发电脑端巡检扫描');
    } catch (e) {
      _showSnack('扫描启动失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelScan() async {
    try {
      await widget.api.cancelRadarScan();
      await widget.onRefresh();
      _showSnack('已停止扫描');
    } catch (e) {
      _showSnack('停止失败：$e', isError: true);
    }
  }

  Future<void> _dismiss(RadarItem item) async {
    if (_busyItemIds.contains(item.id)) return;
    setState(() => _busyItemIds.add(item.id));
    try {
      await widget.api.dismissRadarItem(item.id);
      await widget.onRefresh();
    } catch (e) {
      _showSnack('操作失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyItemIds.remove(item.id));
    }
  }

  Future<void> _delete(RadarItem item) async {
    if (_busyItemIds.contains(item.id)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          '删除这条提示？',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        content: Text(
          '「${item.title}」删除后无法恢复；如果只是暂不处理，建议点「忽略」。',
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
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
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busyItemIds.add(item.id));
    try {
      await widget.api.deleteRadarItem(item.id);
      await widget.onRefresh();
      _showSnack('已删除提示');
    } catch (e) {
      _showSnack('删除失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyItemIds.remove(item.id));
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    TopToast.show(context, msg, isError: isError);
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final r = widget.radar;
    final scanning = r?.scanning == true;
    final visible = (r?.items ?? const <RadarItem>[])
        .where((it) => it.status == _filter)
        .toList();

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Apple 风格精简顶栏
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              color: MobileTheme.bg,
              child: Row(
                children: [
                  BrandAvatar(brand: widget.brand, api: widget.api, size: 34),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '聊天提示板',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: MobileTheme.text,
                          ),
                        ),
                        Text(
                          scanning
                              ? (r?.statusText.isNotEmpty == true
                                  ? r!.statusText
                                  : '正在扫描聊天窗口…')
                              : '目标：${(r?.targets ?? const ['微信', 'QQ']).join(' · ')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (scanning)
                    FilledButton(
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        _cancelScan();
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.coral,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      child: const Text('⏹ 停止', style: TextStyle(fontSize: 12)),
                    )
                  else
                    FilledButton.icon(
                      onPressed: _busy
                          ? null
                          : () {
                              HapticFeedback.lightImpact();
                              _triggerScan();
                            },
                      icon: const Icon(Icons.radar_rounded, size: 15),
                      label: Text(
                        _busy ? '启动中…' : '扫一下',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: MobileTheme.accent,
                        foregroundColor: MobileTheme.onAccent,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // 全宽 Apple iOS 分段控制器
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: MobileTheme.bgSubtle,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  children: [
                    _RadarSegTab(
                      label: '待安排 (${r?.pendingCount ?? 0})',
                      selected: _filter == 'pending',
                      warn: (r?.pendingCount ?? 0) > 0,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _filter = 'pending');
                      },
                    ),
                    _RadarSegTab(
                      label: '已安排 (${r?.scheduledCount ?? 0})',
                      selected: _filter == 'scheduled',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _filter = 'scheduled');
                      },
                    ),
                    _RadarSegTab(
                      label: '已忽略 (${r?.dismissedCount ?? 0})',
                      selected: _filter == 'dismissed',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _filter = 'dismissed');
                      },
                    ),
                  ],
                ),
              ),
            ),
            if (r?.lastScanLocal.isNotEmpty == true ||
                r?.lastSummary.isNotEmpty == true)
              Container(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: MobileTheme.bgCard,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: MobileTheme.border),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: MobileTheme.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        r!.lastSummary.isNotEmpty
                            ? '${r.lastScanLocal} · ${r.lastSummary}'
                            : '上次扫描：${r.lastScanLocal}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.textSoft,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                color: MobileTheme.accent,
                onRefresh: widget.onRefresh,
                child: visible.isEmpty
                    ? ListView(
                        children: [
                          const SizedBox(height: 110),
                          Icon(
                            Icons.radar_rounded,
                            size: 44,
                            color: MobileTheme.textMuted,
                          ),
                          const SizedBox(height: 12),
                          Center(
                            child: Text(
                              _filter == 'pending'
                                  ? '当前没有待安排的聊天提醒事项'
                                  : '该分类下暂无记录',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: MobileTheme.textMuted,
                              ),
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                        itemCount: visible.length,
                        itemBuilder: (_, idx) {
                          final item = visible[idx];
                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              color: MobileTheme.bgCard,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: item.status == 'pending'
                                    ? MobileTheme.accentBorder
                                    : MobileTheme.border,
                                width: 0.85,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (item.source.isNotEmpty)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: MobileTheme.accentBg,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          item.source,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: MobileTheme.accent,
                                          ),
                                        ),
                                      ),
                                    if (item.sender.isNotEmpty) ...[
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          item.sender,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: MobileTheme.textSoft,
                                          ),
                                        ),
                                      ),
                                    ],
                                    Text(
                                      MobileTheme.formatRelativeTime(
                                        item.createdAt,
                                      ),
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: MobileTheme.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  item.title,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: MobileTheme.text,
                                  ),
                                ),
                                if (item.summary.isNotEmpty &&
                                    item.summary != item.title) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    item.summary,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: MobileTheme.textSoft,
                                      height: 1.45,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    if (item.status == 'pending')
                                      TextButton(
                                        onPressed: _busyItemIds.contains(item.id)
                                            ? null
                                            : () => _dismiss(item),
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        child: const Text('忽略'),
                                      ),
                                    TextButton(
                                      onPressed: _busyItemIds.contains(item.id)
                                          ? null
                                          : () => _delete(item),
                                      style: TextButton.styleFrom(
                                        foregroundColor: MobileTheme.coral,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      child: Text(
                                        _busyItemIds.contains(item.id)
                                            ? '处理中…'
                                            : '删除',
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RadarSegTab extends StatelessWidget {
  const _RadarSegTab({
    required this.label,
    required this.selected,
    required this.onTap,
    this.warn = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected ? MobileTheme.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(8.5),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? (warn ? MobileTheme.coral : MobileTheme.text)
                  : (warn ? MobileTheme.coral : MobileTheme.textMuted),
            ),
          ),
        ),
      ),
    );
  }
}
