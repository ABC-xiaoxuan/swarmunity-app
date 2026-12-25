import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/pet_sprite_cache.dart';
import '../core/swarm_api_client.dart';
import '../models/pet_models.dart';
import '../widgets/floating_spirit_pet.dart';

/// 参考 `usage_receipt_sheet.dart` 打造的「灵宠与天气」原生半屏双页签面板：
/// 页签 1：实时天气 + 动态大肥鱼互动舞台 + 四维状态条 + 5 项互动 + 6 套节日换装 + 今日小结；
/// 页签 2：本机悬浮/通知开关 + 双端偏好开关 + 健康提醒与天气配置 + 自定义定时提醒增删改。
Future<void> showPetWeatherSheet({
  required BuildContext context,
  required SwarmApiClient api,
  required PetSpriteCache spriteCache,
  required PetState initialState,
  required PetWeather? initialWeather,
  required bool floatingVisible,
  required bool notificationsEnabled,
  required ValueChanged<PetState> onStateUpdated,
  required ValueChanged<PetWeather?> onWeatherUpdated,
  required Future<void> Function(bool visible) onToggleFloatingVisible,
  required Future<void> Function(bool enabled) onToggleNotificationsEnabled,
  required void Function(String action, String bubbleText) onActionFeedback,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: MobileTheme.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => _PetWeatherSheet(
      api: api,
      spriteCache: spriteCache,
      initialState: initialState,
      initialWeather: initialWeather,
      floatingVisible: floatingVisible,
      notificationsEnabled: notificationsEnabled,
      onStateUpdated: onStateUpdated,
      onWeatherUpdated: onWeatherUpdated,
      onToggleFloatingVisible: onToggleFloatingVisible,
      onToggleNotificationsEnabled: onToggleNotificationsEnabled,
      onActionFeedback: onActionFeedback,
    ),
  );
}

class _PetWeatherSheet extends StatefulWidget {
  const _PetWeatherSheet({
    required this.api,
    required this.spriteCache,
    required this.initialState,
    required this.initialWeather,
    required this.floatingVisible,
    required this.notificationsEnabled,
    required this.onStateUpdated,
    required this.onWeatherUpdated,
    required this.onToggleFloatingVisible,
    required this.onToggleNotificationsEnabled,
    required this.onActionFeedback,
  });

  final SwarmApiClient api;
  final PetSpriteCache spriteCache;
  final PetState initialState;
  final PetWeather? initialWeather;
  final bool floatingVisible;
  final bool notificationsEnabled;
  final ValueChanged<PetState> onStateUpdated;
  final ValueChanged<PetWeather?> onWeatherUpdated;
  final Future<void> Function(bool visible) onToggleFloatingVisible;
  final Future<void> Function(bool enabled) onToggleNotificationsEnabled;
  final void Function(String action, String bubbleText) onActionFeedback;

  @override
  State<_PetWeatherSheet> createState() => _PetWeatherSheetState();
}

class _PetWeatherSheetState extends State<_PetWeatherSheet> {
  int _tab = 0; // 0 = 灵宠与天气, 1 = 提醒与设置
  late PetState _state;
  PetWeather? _weather;
  PetDailyRecap? _recap;
  late bool _floatingVisible;
  late bool _notificationsEnabled;

  String _previewAnim = 'idle';
  bool _busyAction = false;
  bool _loadingWeather = false;
  String? _savingConfigKey;
  final Set<String> _busyReminderIds = <String>{};

  // 弹窗内置反馈横幅（不会被 ModalBottomSheet 挡住）
  String? _bannerMsg;
  bool _bannerIsError = false;
  Timer? _bannerTimer;

  @override
  void initState() {
    super.initState();
    _state = widget.initialState;
    _weather = widget.initialWeather;
    _floatingVisible = widget.floatingVisible;
    _notificationsEnabled = widget.notificationsEnabled;
    _previewAnim = _state.vitals.sleeping ? 'sleep' : 'idle';
    _refreshAll();
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    super.dispose();
  }

  void _showFeedback(String msg, {bool isError = false}) {
    if (!mounted) return;
    _bannerTimer?.cancel();
    setState(() {
      _bannerMsg = msg;
      _bannerIsError = isError;
    });
    _bannerTimer = Timer(Duration(milliseconds: isError ? 4000 : 2600), () {
      if (!mounted) return;
      setState(() => _bannerMsg = null);
    });
  }

  Future<void> _refreshAll({
    bool forceWeather = false,
    bool showToast = false,
  }) async {
    if (_loadingWeather) return;
    setState(() => _loadingWeather = true);
    try {
      final results = await Future.wait<dynamic>([
        widget.api.fetchPetState().catchError((_) => null),
        widget.api.fetchPetWeather(force: forceWeather).catchError((_) => null),
        widget.api.fetchPetRecap().catchError((_) => null),
      ]);
      if (!mounted) return;
      final st = results[0] as PetState?;
      final wx = results[1] as PetWeather?;
      final rc = results[2] as PetDailyRecap?;
      setState(() {
        if (st != null) {
          _state = st;
          widget.onStateUpdated(st);
        }
        if (wx != null) {
          _weather = wx;
          widget.onWeatherUpdated(wx);
        }
        if (rc != null) _recap = rc;
      });
      if (showToast) {
        if (st != null || wx != null) {
          _showFeedback('已刷新灵宠与实时天气');
        } else {
          _showFeedback('刷新失败，请检查节点连接', isError: true);
        }
      }
    } catch (e) {
      if (mounted && showToast) {
        _showFeedback('刷新失败：$e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _loadingWeather = false);
      }
    }
  }

  Future<void> _runAction(
    String action, {
    required String anim,
    required String bubble,
  }) async {
    if (_busyAction) return;
    HapticFeedback.lightImpact();
    setState(() {
      _busyAction = true;
      _previewAnim = anim;
    });
    try {
      final next = await widget.api.performPetAction(action);
      if (!mounted) return;
      if (next != null) {
        setState(() {
          _state = next;
          _busyAction = false;
        });
        widget.onStateUpdated(next);
        widget.onActionFeedback(anim, bubble);
        _showFeedback(bubble);
      } else {
        setState(() => _busyAction = false);
        _showFeedback('节点未返回最新灵宠状态', isError: true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyAction = false);
      _showFeedback('操作失败：$e', isError: true);
    }
  }

  Future<bool> _patchConfig(
    Map<String, dynamic> patch, {
    String? toast,
    String? savingKey,
    bool refreshWeather = false,
  }) async {
    if (_savingConfigKey != null) return false;
    HapticFeedback.selectionClick();
    setState(() => _savingConfigKey = savingKey ?? '__patch__');
    try {
      final next = await widget.api.patchPetConfig(patch);
      if (!mounted) return false;
      if (next != null) {
        setState(() => _state = next);
        widget.onStateUpdated(next);
        if (toast != null) _showFeedback(toast);
        if (refreshWeather) {
          unawaited(_refreshAll(forceWeather: true));
        }
        return true;
      }
      _showFeedback('保存失败：节点未返回配置', isError: true);
      return false;
    } catch (e) {
      if (!mounted) return false;
      _showFeedback('保存失败：$e', isError: true);
      return false;
    } finally {
      if (mounted) {
        setState(() => _savingConfigKey = null);
      }
    }
  }

  /// 自动容错规范化生日：支持 `5-20`、`05/20`、`1999-05-20` -> `05-20`。
  static String? _normalizeBirthday(String raw) {
    final s = raw.trim().replaceAll('/', '-').replaceAll('.', '-');
    if (s.isEmpty) return '';
    final parts = s.split('-').where((p) => p.isNotEmpty).toList();
    int? m;
    int? d;
    if (parts.length == 2) {
      m = int.tryParse(parts[0]);
      d = int.tryParse(parts[1]);
    } else if (parts.length == 3 && parts[0].length == 4) {
      m = int.tryParse(parts[1]);
      d = int.tryParse(parts[2]);
    }
    if (m == null || d == null || m < 1 || m > 12 || d < 1 || d > 31) {
      return null;
    }
    return '${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
  }

  /// 自动容错规范化时间：支持 `9:30`、`9：30`、`09:30` 或 `2026-12-25 9:30`。
  static String? _normalizeReminderTime(String raw, String kind) {
    final s = raw.trim().replaceAll('：', ':');
    if (kind == 'daily') {
      final m = RegExp(r'^(\d{1,2}):(\d{1,2})$').firstMatch(s);
      if (m == null) return null;
      final hh = int.tryParse(m.group(1)!) ?? -1;
      final mm = int.tryParse(m.group(2)!) ?? -1;
      if (hh < 0 || hh > 23 || mm < 0 || mm > 59) return null;
      return '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
    }
    if (kind == 'once') {
      final hm = RegExp(r'^(\d{1,2}):(\d{1,2})$').firstMatch(s);
      if (hm != null) {
        final hh = int.tryParse(hm.group(1)!) ?? -1;
        final mm = int.tryParse(hm.group(2)!) ?? -1;
        if (hh < 0 || hh > 23 || mm < 0 || mm > 59) return null;
        return '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
      }
      final full =
          RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):(\d{1,2})$')
              .firstMatch(s);
      if (full != null) {
        final yy = full.group(1)!;
        final mo = int.tryParse(full.group(2)!) ?? -1;
        final da = int.tryParse(full.group(3)!) ?? -1;
        final hh = int.tryParse(full.group(4)!) ?? -1;
        final mm = int.tryParse(full.group(5)!) ?? -1;
        if (mo < 1 || mo > 12 || da < 1 || da > 31 || hh < 0 || hh > 23 || mm < 0 || mm > 59) {
          return null;
        }
        return '$yy-${mo.toString().padLeft(2, '0')}-${da.toString().padLeft(2, '0')} '
            '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}';
      }
      return null;
    }
    return '';
  }

  Future<void> _openEditConfigDialog() async {
    HapticFeedback.selectionClick();
    final prevCity = _state.config.weatherCity;
    final result = await showDialog<PetState?>(
      context: context,
      builder: (_) => _EditPetConfigDialog(
        api: widget.api,
        initialConfig: _state.config,
        normalizeBirthday: _normalizeBirthday,
      ),
    );

    if (result != null && mounted) {
      final cityChanged = result.config.weatherCity != prevCity;
      setState(() => _state = result);
      widget.onStateUpdated(result);
      _showFeedback('已同步灵宠与天气设置');
      if (cityChanged) {
        unawaited(_refreshAll(forceWeather: true));
      }
    }
  }

  Future<void> _openAddReminderDialog() async {
    HapticFeedback.selectionClick();
    final result = await showDialog<PetState?>(
      context: context,
      builder: (_) => _AddPetReminderDialog(
        api: widget.api,
        normalizeReminderTime: _normalizeReminderTime,
      ),
    );

    if (result != null && mounted) {
      setState(() => _state = result);
      widget.onStateUpdated(result);
      _showFeedback('已添加提醒并同步到电脑');
    }
  }

  Future<void> _toggleReminder(PetReminder rem, bool enabled) async {
    if (_busyReminderIds.contains(rem.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _busyReminderIds.add(rem.id));
    try {
      final next = await widget.api.patchPetReminder(rem.id, enabled: enabled);
      if (!mounted) return;
      if (next != null) {
        setState(() => _state = next);
        widget.onStateUpdated(next);
        _showFeedback(enabled ? '已开启提醒「${rem.label}」' : '已暂停提醒「${rem.label}」');
      } else {
        _showFeedback('更新失败：节点未返回最新状态', isError: true);
      }
    } catch (e) {
      if (mounted) _showFeedback('更新失败：$e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _busyReminderIds.remove(rem.id));
      }
    }
  }

  Future<void> _deleteReminder(PetReminder rem) async {
    if (_busyReminderIds.contains(rem.id)) return;
    HapticFeedback.lightImpact();
    setState(() => _busyReminderIds.add(rem.id));
    try {
      final next = await widget.api.deletePetReminder(rem.id);
      if (!mounted) return;
      if (next != null) {
        setState(() => _state = next);
        widget.onStateUpdated(next);
        _showFeedback('已删除提醒「${rem.label}」');
      } else {
        _showFeedback('删除失败：节点未返回最新状态', isError: true);
      }
    } catch (e) {
      if (mounted) _showFeedback('删除失败：$e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _busyReminderIds.remove(rem.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final activeFest = resolveActivePetFestival(_state.config);

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.86,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: MobileTheme.textMuted.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 10, 6),
              child: Row(
                children: [
                  Text(
                    '大肥鱼灵宠与天气',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: MobileTheme.text,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: '刷新同步',
                    visualDensity: VisualDensity.compact,
                    onPressed: _loadingWeather
                        ? null
                        : () => _refreshAll(forceWeather: true, showToast: true),
                    icon: _loadingWeather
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
                            size: 19,
                            color: MobileTheme.textMuted,
                          ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),

            // 胶囊双页签（整块区域可点）
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: MobileTheme.bgSubtle,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  children: [
                    _PetSegTab(
                      label: '灵宠与天气',
                      selected: _tab == 0,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _tab = 0);
                      },
                    ),
                    _PetSegTab(
                      label: '提醒与设置',
                      selected: _tab == 1,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _tab = 1);
                      },
                    ),
                  ],
                ),
              ),
            ),

            // 弹窗内置状态反馈横幅（绝不被底部弹窗遮挡）
            if (_bannerMsg != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: GestureDetector(
                  onTap: () => setState(() => _bannerMsg = null),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _bannerIsError
                          ? MobileTheme.coralBg
                          : MobileTheme.accentBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _bannerIsError
                            ? MobileTheme.coralBorder
                            : MobileTheme.accentBorder,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _bannerIsError
                              ? Icons.error_outline_rounded
                              : Icons.check_circle_outline_rounded,
                          size: 16,
                          color: _bannerIsError
                              ? MobileTheme.coral
                              : MobileTheme.accent,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            _bannerMsg!,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _bannerIsError
                                  ? MobileTheme.coral
                                  : MobileTheme.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                child: _tab == 0
                    ? _buildOverviewTab(activeFest)
                    : _buildSettingsTab(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverviewTab(String activeFest) {
    final v = _state.vitals;
    final d = _state.daily;
    final cfg = _state.config;
    final wx = _weather;
    final waterGoal = cfg.waterGoal <= 0 ? 8 : cfg.waterGoal;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. 实时天气卡片
        _buildWeatherCard(wx),
        const SizedBox(height: 14),

        // 2. 灵宠活体舞台 + 四维状态条 + 5 项快捷互动
        _PetCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Material(
                    color: MobileTheme.bgSubtle,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _runAction(
                        'pat',
                        anim: 'joy',
                        bubble: '嘿嘿～摸头好舒服，鲸鱼耳都要抖起来啦 ✨',
                      ),
                      child: SizedBox(
                        width: 92,
                        height: 92,
                        child: Center(
                          child: WhaleGirlSpriteView(
                            spriteCache: widget.spriteCache,
                            animState: _previewAnim,
                            festivalId: activeFest,
                            size: 80,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              v.sleeping ? '小憩充电中 💤' : '元气陪伴中 ✨',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: MobileTheme.text,
                              ),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7.5,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: MobileTheme.coralBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '♥ ${v.affection}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: MobileTheme.coral,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _VitalBar(
                          label: '饱食',
                          value: (v.hunger / 100.0).clamp(0.0, 1.0),
                          display: '${v.hunger.round()}%',
                          color: const Color(0xFFFF9500),
                        ),
                        const SizedBox(height: 5),
                        _VitalBar(
                          label: '精力',
                          value: (v.energy / 100.0).clamp(0.0, 1.0),
                          display: '${v.energy.round()}%',
                          color: const Color(0xFF34C759),
                        ),
                        const SizedBox(height: 5),
                        _VitalBar(
                          label: '心情',
                          value: (v.mood / 100.0).clamp(0.0, 1.0),
                          display: '${v.mood.round()}%',
                          color: const Color(0xFF007AFF),
                        ),
                        const SizedBox(height: 5),
                        _VitalBar(
                          label: '喝水',
                          value: (d.waterToday / waterGoal).clamp(0.0, 1.0),
                          display: '${d.waterToday}/$waterGoal 杯',
                          color: const Color(0xFF32ADE6),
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
                  _ActionPill(
                    label: '🍚 喂饭',
                    busy: _busyAction,
                    primary: true,
                    onTap: () => _runAction(
                      'feed',
                      anim: 'eat',
                      bubble: '哇！白米饭真香～嚼嚼嚼，最喜欢被投喂啦 🍚✨',
                    ),
                  ),
                  _ActionPill(
                    label: '💧 喝水 +1',
                    busy: _busyAction,
                    onTap: () => _runAction(
                      'drink_water',
                      anim: 'play',
                      bubble: '今日第 ${d.waterToday + 1} 杯水打卡成功 💧 继续保持！',
                    ),
                  ),
                  _ActionPill(
                    label: '✨ 摸头',
                    busy: _busyAction,
                    onTap: () => _runAction(
                      'pat',
                      anim: 'joy',
                      bubble: '嘿嘿～摸头好舒服，鲸鱼耳都要抖起来啦 ✨',
                    ),
                  ),
                  _ActionPill(
                    label: '🧘 伸懒腰',
                    busy: _busyAction,
                    onTap: () => _runAction(
                      'stretch_done',
                      anim: 'welcome',
                      bubble: '活动完浑身轻松多啦！大肥鱼给你点赞 👍',
                    ),
                  ),
                  _ActionPill(
                    label: v.sleeping ? '☀️ 唤醒' : '💤 小憩',
                    busy: _busyAction,
                    onTap: () => v.sleeping
                        ? _runAction(
                            'wake',
                            anim: 'wake',
                            bubble: '唔…睡得好香！大肥鱼满血复活啦 ✨',
                          )
                        : _runAction(
                            'sleep',
                            anim: 'sleep',
                            bubble: '哈欠…大肥鱼先眯一会儿，睡着时不打扰你哦 💤',
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 3. 6 套节日换装（与电脑网页端实时双向同步）
        _PetCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '节日装扮（6 套双端同步）',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  const Spacer(),
                  if (_savingConfigKey == 'festival')
                    SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: MobileTheme.accent,
                      ),
                    )
                  else
                    Text(
                      activeFest == 'none' ? '当前：原版' : '生效：$activeFest',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: kPetFestivalOptions.map((opt) {
                  final selected = cfg.festivalTheme == opt.id;
                  return Material(
                    color: selected ? MobileTheme.accent : MobileTheme.bgSubtle,
                    borderRadius: BorderRadius.circular(10),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _savingConfigKey != null
                          ? null
                          : () => _patchConfig(
                                <String, dynamic>{'festival_theme': opt.id},
                                savingKey: 'festival',
                                toast: '已切换为「${opt.label}」并同步电脑端',
                              ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6.5,
                        ),
                        child: Text(
                          '${opt.emoji} ${opt.label}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected
                                ? MobileTheme.onAccent
                                : MobileTheme.textSoft,
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),

        // 4. 今日小结
        if (_recap != null) ...[
          const SizedBox(height: 14),
          _PetCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      _recap!.rank.isNotEmpty ? _recap!.rank : '今日小结',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      _recap!.date,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ),
                if (_recap!.comment.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    _recap!.comment,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: MobileTheme.textSoft,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  '完工 ${_recap!.tasksCompletedToday} 项 · 喝水 ${_recap!.waterToday}/${_recap!.waterGoal} 杯 · 喂饭 ${_recap!.feedCountToday} 次 · 伸懒腰 ${_recap!.stretchToday} 次',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: MobileTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildWeatherCard(PetWeather? wx) {
    final hasRainAlert =
        wx != null && (wx.rainSoon || wx.snowSoon || wx.alerts.isNotEmpty);
    return _PetCard(
      borderColor: hasRainAlert ? MobileTheme.accentBorder : null,
      child: wx == null || !wx.ok
          ? Row(
              children: [
                const Text('🌤️', style: TextStyle(fontSize: 28)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _loadingWeather ? '正在拉取实时天气…' : '暂无天气数据，点右上角刷新或设置城市',
                    style: TextStyle(
                      fontSize: 13,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(wx.icon, style: const TextStyle(fontSize: 32)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                wx.city.isNotEmpty ? wx.city : '当前位置',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: MobileTheme.text,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                wx.label,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: MobileTheme.textSoft,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '体感 ${wx.feelsLike != null ? '${wx.feelsLike!.toStringAsFixed(1)}°' : '--'} · 湿度 ${wx.humidity ?? '--'}% · 风速 ${wx.windKmh != null ? '${wx.windKmh!.round()} km/h' : '--'}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          wx.tempDisplay,
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                            color: MobileTheme.text,
                          ),
                        ),
                        if (wx.tempMin != null && wx.tempMax != null)
                          Text(
                            '${wx.tempMin!.round()}° ~ ${wx.tempMax!.round()}°',
                            style: TextStyle(
                              fontSize: 11,
                              color: MobileTheme.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                if (hasRainAlert) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: MobileTheme.accentBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      wx.alerts.isNotEmpty
                          ? '⚠️ ${wx.alerts.first}'
                          : wx.snowSoon
                              ? '❄️ 近期可能有降雪，出门注意保暖'
                              : '☔ 近期降雨概率 ${wx.rainSoonProb}%，记得带伞',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: MobileTheme.accent,
                      ),
                    ),
                  ),
                ],
                if (wx.advice.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Text(
                    wx.advice,
                    style: TextStyle(
                      fontSize: 12,
                      color: MobileTheme.textSoft,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _buildSettingsTab() {
    final cfg = _state.config;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. 手机端本地开关（整行可点）
        _PetCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _PetToggleRow(
                title: '显示桌面悬浮大肥鱼',
                subtitle: '在会话与清禾页悬浮显示，可拖动或贴边半隐藏',
                value: _floatingVisible,
                onChanged: (v) async {
                  HapticFeedback.selectionClick();
                  setState(() => _floatingVisible = v);
                  await widget.onToggleFloatingVisible(v);
                  _showFeedback(v ? '已开启桌面悬浮大肥鱼' : '已隐藏桌面悬浮大肥鱼');
                },
              ),
              Divider(height: 0.6, indent: 14, color: MobileTheme.border),
              _PetToggleRow(
                title: '喝水 / 久坐 / 下雨手机通知',
                subtitle: '接入安卓系统通知栏及时提醒',
                value: _notificationsEnabled,
                onChanged: (v) async {
                  HapticFeedback.selectionClick();
                  setState(() => _notificationsEnabled = v);
                  await widget.onToggleNotificationsEnabled(v);
                  _showFeedback(v ? '已开启灵宠手机通知' : '已暂停灵宠手机通知');
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. 双端同步偏好开关（整行可点）
        _PetCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _PetToggleRow(
                title: '开启实时天气与降雨预警',
                subtitle: '同步到电脑端，关闭后不再拉取天气',
                value: cfg.weatherEnabled,
                busy: _savingConfigKey == 'weather_enabled',
                onChanged: (v) => _patchConfig(
                  <String, dynamic>{'weather_enabled': v},
                  savingKey: 'weather_enabled',
                  toast: v ? '已开启实时天气（双端同步）' : '已关闭实时天气（双端同步）',
                  refreshWeather: v,
                ),
              ),
              Divider(height: 0.6, indent: 14, color: MobileTheme.border),
              _PetToggleRow(
                title: '悬浮大肥鱼冒泡说话',
                subtitle: '互动或收到提醒时展示文字气泡',
                value: cfg.bubbleEnabled,
                busy: _savingConfigKey == 'bubble_enabled',
                onChanged: (v) => _patchConfig(
                  <String, dynamic>{'bubble_enabled': v},
                  savingKey: 'bubble_enabled',
                  toast: v ? '已开启灵宠冒泡气泡' : '已关闭灵宠冒泡气泡',
                ),
              ),
              Divider(height: 0.6, indent: 14, color: MobileTheme.border),
              _PetToggleRow(
                title: '小憩睡眠时保持静默',
                subtitle: '大肥鱼小憩时不弹打扰提醒',
                value: cfg.quietWhenSleeping,
                busy: _savingConfigKey == 'quiet_when_sleeping',
                onChanged: (v) => _patchConfig(
                  <String, dynamic>{'quiet_when_sleeping': v},
                  savingKey: 'quiet_when_sleeping',
                  toast: v ? '已开启小憩静默模式' : '已关闭小憩静默模式',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 3. 健康提醒与天气配置（整张卡片可点进入编辑）
        _PetCard(
          padding: EdgeInsets.zero,
          child: InkWell(
            onTap: _openEditConfigDialog,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '健康提醒与天气配置（双端同步）',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4.5,
                        ),
                        decoration: BoxDecoration(
                          color: MobileTheme.accentBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '编辑',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '喝水间隔：${cfg.waterMinutes > 0 ? '${cfg.waterMinutes} 分钟' : '已关闭'} · 目标 ${cfg.waterGoal} 杯/天\n'
                    '久坐提醒：${cfg.sedentaryMinutes > 0 ? '${cfg.sedentaryMinutes} 分钟' : '已关闭'}\n'
                    '天气城市：${cfg.weatherCity.isNotEmpty ? cfg.weatherCity : '自动定位'} · 生日：${cfg.birthdayMmdd.isNotEmpty ? cfg.birthdayMmdd : '未设置'}',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.55,
                      color: MobileTheme.textSoft,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),

        // 4. 自定义定时提醒
        _PetCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '自定义定时提醒（${_state.reminders.length}）',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.text,
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _openAddReminderDialog,
                    icon: const Icon(Icons.add_rounded, size: 15),
                    label: const Text('新增'),
                    style: FilledButton.styleFrom(
                      backgroundColor: MobileTheme.accent,
                      foregroundColor: MobileTheme.onAccent,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_state.reminders.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '暂无自定义提醒，点右上角「新增」即可与电脑端同步提醒',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                )
              else
                ..._state.reminders.map((rem) {
                  final busy = _busyReminderIds.contains(rem.id);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: InkWell(
                      onTap: busy
                          ? null
                          : () => _toggleReminder(rem, !rem.enabled),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 6,
                          horizontal: 4,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    rem.label,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: rem.enabled
                                          ? MobileTheme.text
                                          : MobileTheme.textMuted,
                                    ),
                                  ),
                                  Text(
                                    rem.scheduleLabel,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: MobileTheme.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (busy)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: SizedBox(
                                  width: 17,
                                  height: 17,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: MobileTheme.accent,
                                  ),
                                ),
                              )
                            else
                              _PetIosSwitchVisual(value: rem.enabled),
                            const SizedBox(width: 4),
                            IconButton(
                              tooltip: '删除提醒',
                              visualDensity: VisualDensity.compact,
                              onPressed:
                                  busy ? null : () => _deleteReminder(rem),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 19,
                                color: MobileTheme.coral,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }
}

class _PetCard extends StatelessWidget {
  const _PetCard({
    required this.child,
    this.borderColor,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(
          color: borderColor ??
              (MobileTheme.isDark
                  ? MobileTheme.border
                  : MobileTheme.border.withValues(alpha: 0.65)),
          width: 0.85,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: padding == EdgeInsets.zero
          ? child
          : Padding(padding: padding, child: child),
    );
  }
}

class _PetToggleRow extends StatelessWidget {
  const _PetToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.busy = false,
  });

  final String title;
  final String subtitle;
  final bool value;
  final bool busy;
  final Future<void> Function(bool next) onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: busy ? null : () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.text,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (busy)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: MobileTheme.accent,
                ),
              )
            else
              _PetIosSwitchVisual(value: value),
          ],
        ),
      ),
    );
  }
}

class _PetIosSwitchVisual extends StatelessWidget {
  const _PetIosSwitchVisual({required this.value});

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

class _PetSegTab extends StatelessWidget {
  const _PetSegTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 7.5),
          decoration: BoxDecoration(
            color: selected ? MobileTheme.bgCard : Colors.transparent,
            borderRadius: BorderRadius.circular(8.5),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? MobileTheme.text : MobileTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _VitalBar extends StatelessWidget {
  const _VitalBar({
    required this.label,
    required this.value,
    required this.display,
    required this.color,
  });

  final String label;
  final double value;
  final String display;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 30,
          child: Text(
            label,
            style: TextStyle(fontSize: 11, color: MobileTheme.textMuted),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 6,
              backgroundColor: MobileTheme.bgSubtle,
              color: color,
            ),
          ),
        ),
        const SizedBox(width: 7),
        SizedBox(
          width: 46,
          child: Text(
            display,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: MobileTheme.textSoft,
            ),
          ),
        ),
      ],
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.label,
    required this.busy,
    this.primary = false,
    required this.onTap,
  });

  final String label;
  final bool busy;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: primary ? MobileTheme.accent : MobileTheme.bgSubtle,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: primary ? MobileTheme.onAccent : MobileTheme.text,
            ),
          ),
        ),
      ),
    );
  }
}

class _EditPetConfigDialog extends StatefulWidget {
  const _EditPetConfigDialog({
    required this.api,
    required this.initialConfig,
    required this.normalizeBirthday,
  });

  final SwarmApiClient api;
  final PetConfig initialConfig;
  final String? Function(String raw) normalizeBirthday;

  @override
  State<_EditPetConfigDialog> createState() => _EditPetConfigDialogState();
}

class _EditPetConfigDialogState extends State<_EditPetConfigDialog> {
  late final TextEditingController _cityCtrl;
  late final TextEditingController _birthCtrl;
  late final TextEditingController _waterMinCtrl;
  late final TextEditingController _waterGoalCtrl;
  late final TextEditingController _sedMinCtrl;
  String? _inlineError;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    final cfg = widget.initialConfig;
    _cityCtrl = TextEditingController(text: cfg.weatherCity);
    _birthCtrl = TextEditingController(text: cfg.birthdayMmdd);
    _waterMinCtrl = TextEditingController(text: '${cfg.waterMinutes}');
    _waterGoalCtrl = TextEditingController(text: '${cfg.waterGoal}');
    _sedMinCtrl = TextEditingController(text: '${cfg.sedentaryMinutes}');
  }

  @override
  void dispose() {
    _cityCtrl.dispose();
    _birthCtrl.dispose();
    _waterMinCtrl.dispose();
    _waterGoalCtrl.dispose();
    _sedMinCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final normBirth = widget.normalizeBirthday(_birthCtrl.text);
    if (normBirth == null) {
      setState(() => _inlineError = '生日格式请填 MM-DD（如 05-20）或留空');
      return;
    }
    final waterMin = int.tryParse(_waterMinCtrl.text.trim());
    final waterGoal = int.tryParse(_waterGoalCtrl.text.trim());
    final sedMin = int.tryParse(_sedMinCtrl.text.trim());
    if (waterMin == null || waterGoal == null || sedMin == null) {
      setState(() => _inlineError = '分钟数与杯数请填写整数');
      return;
    }
    setState(() {
      _inlineError = null;
      _submitting = true;
    });
    try {
      final next = await widget.api.patchPetConfig(<String, dynamic>{
        'weather_city': _cityCtrl.text.trim(),
        'birthday_mmdd': normBirth,
        'water_minutes': waterMin,
        'water_goal': waterGoal,
        'sedentary_minutes': sedMin,
      });
      if (!mounted) return;
      if (next != null) {
        Navigator.of(context).pop(next);
      } else {
        setState(() {
          _submitting = false;
          _inlineError = '保存失败：节点未返回最新配置';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _inlineError = '保存失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: MobileTheme.bgCard,
      title: const Text('调整天气与健康提醒'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _cityCtrl,
              decoration: const InputDecoration(
                labelText: '天气城市（留空自动定位）',
                hintText: '例如：深圳 / 上海',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _birthCtrl,
              decoration: const InputDecoration(
                labelText: '生日（MM-DD，到日自动换生日帽）',
                hintText: '例如：05-20（留空不设）',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _waterMinCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '喝水提醒间隔（分钟，0 关闭）',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _waterGoalCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '每日喝水目标（杯，1~20）',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _sedMinCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '久坐提醒间隔（分钟，0 关闭）',
              ),
            ),
            if (_inlineError != null) ...[
              const SizedBox(height: 10),
              Text(
                _inlineError!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: MobileTheme.coral,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: MobileTheme.onAccent,
                  ),
                )
              : const Text('保存同步'),
        ),
      ],
    );
  }
}

class _AddPetReminderDialog extends StatefulWidget {
  const _AddPetReminderDialog({
    required this.api,
    required this.normalizeReminderTime,
  });

  final SwarmApiClient api;
  final String? Function(String raw, String kind) normalizeReminderTime;

  @override
  State<_AddPetReminderDialog> createState() => _AddPetReminderDialogState();
}

class _AddPetReminderDialogState extends State<_AddPetReminderDialog> {
  final TextEditingController _labelCtrl = TextEditingController();
  final TextEditingController _timeCtrl = TextEditingController(text: '15:30');
  final TextEditingController _intervalCtrl = TextEditingController(text: '60');
  String _kind = 'daily';
  String? _inlineError;
  bool _submitting = false;

  @override
  void dispose() {
    _labelCtrl.dispose();
    _timeCtrl.dispose();
    _intervalCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final norm = widget.normalizeReminderTime(_timeCtrl.text, 'daily');
    TimeOfDay initial = const TimeOfDay(hour: 15, minute: 30);
    if (norm != null) {
      final p = norm.split(':');
      initial = TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1]));
    }
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked != null && mounted) {
      final hh = picked.hour.toString().padLeft(2, '0');
      final mm = picked.minute.toString().padLeft(2, '0');
      _timeCtrl.text = '$hh:$mm';
      setState(() => _inlineError = null);
    }
  }

  Future<void> _submit() async {
    final label = _labelCtrl.text.trim();
    if (label.isEmpty) {
      setState(() => _inlineError = '请先输入提醒内容');
      return;
    }
    String normTime = '';
    int every = 0;
    if (_kind == 'interval') {
      every = int.tryParse(_intervalCtrl.text.trim()) ?? 0;
      if (every < 5 || every > 720) {
        setState(() => _inlineError = '间隔分钟请填 5 ~ 720 之间的整数');
        return;
      }
    } else {
      final t = widget.normalizeReminderTime(_timeCtrl.text, _kind);
      if (t == null) {
        setState(
          () => _inlineError = _kind == 'daily'
              ? '时间格式请填 HH:MM（例如 15:30）'
              : '时间格式请填 HH:MM 或 YYYY-MM-DD HH:MM',
        );
        return;
      }
      normTime = t;
    }
    setState(() {
      _inlineError = null;
      _submitting = true;
    });
    try {
      final next = await widget.api.addPetReminder(
        label: label,
        kind: _kind,
        time: normTime,
        everyMinutes: every,
      );
      if (!mounted) return;
      if (next != null) {
        Navigator.of(context).pop(next);
      } else {
        setState(() {
          _submitting = false;
          _inlineError = '添加失败：节点未返回最新状态';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _inlineError = '添加失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: MobileTheme.bgCard,
      title: const Text('新增灵宠定时提醒'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _labelCtrl,
              decoration: const InputDecoration(
                labelText: '提醒内容',
                hintText: '例如：下午喝杯温水 / 站起来走走',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (final entry in const <(String, String)>[
                  ('daily', '每天'),
                  ('once', '单次'),
                  ('interval', '间隔'),
                ])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Material(
                        color: _kind == entry.$1
                            ? MobileTheme.accent
                            : MobileTheme.bgSubtle,
                        borderRadius: BorderRadius.circular(10),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _kind = entry.$1;
                              _inlineError = null;
                            });
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              entry.$2,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _kind == entry.$1
                                    ? MobileTheme.onAccent
                                    : MobileTheme.textSoft,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_kind == 'interval')
              TextField(
                controller: _intervalCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '每隔多少分钟（5~720）',
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _timeCtrl,
                      decoration: InputDecoration(
                        labelText: _kind == 'daily'
                            ? '时间（HH:MM）'
                            : '时间（HH:MM 或日期+时间）',
                        hintText: '15:30',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: '选择时间',
                    onPressed: _pickTime,
                    icon: const Icon(Icons.access_time_rounded, size: 19),
                  ),
                ],
              ),
            if (_inlineError != null) ...[
              const SizedBox(height: 10),
              Text(
                _inlineError!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: MobileTheme.coral,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: MobileTheme.onAccent,
                  ),
                )
              : const Text('添加'),
        ),
      ],
    );
  }
}
