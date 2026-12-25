import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/pet_sprite_cache.dart';
import '../core/swarm_api_client.dart';
import '../models/pet_models.dart';
import '../widgets/floating_spirit_pet.dart';

/// 参考 `usage_receipt_sheet.dart` 打造的「灵宠与天气」原生半屏双页签面板：
/// 页签 1：实时天气 + 动态大肥鱼互动舞台 + 四维状态条 + 5 项互动 + 6 套节日换装 + 今日小结；
/// 页签 2：健康提醒参数同步 + 自定义定时提醒增删改 + 本机悬浮/通知开关。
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

  Future<void> _refreshAll({bool forceWeather = false}) async {
    if (_loadingWeather) return;
    setState(() => _loadingWeather = true);
    final results = await Future.wait<dynamic>([
      widget.api.fetchPetState(),
      widget.api.fetchPetWeather(force: forceWeather),
      widget.api.fetchPetRecap(),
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
      _loadingWeather = false;
    });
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
        _showSnack(bubble);
      } else {
        setState(() => _busyAction = false);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyAction = false);
      _showSnack('操作失败：$e', isError: true);
    }
  }

  Future<void> _patchConfig(
    Map<String, dynamic> patch, {
    String? toast,
    bool refreshWeather = false,
  }) async {
    try {
      final next = await widget.api.patchPetConfig(patch);
      if (!mounted) return;
      if (next != null) {
        setState(() => _state = next);
        widget.onStateUpdated(next);
        if (toast != null) _showSnack(toast);
        if (refreshWeather) {
          await _refreshAll(forceWeather: true);
        }
      }
    } catch (e) {
      if (!mounted) return;
      _showSnack('保存失败：$e', isError: true);
    }
  }

  Future<void> _openEditConfigDialog() async {
    final cfg = _state.config;
    final cityCtrl = TextEditingController(text: cfg.weatherCity);
    final birthCtrl = TextEditingController(text: cfg.birthdayMmdd);
    final waterMinCtrl = TextEditingController(text: '${cfg.waterMinutes}');
    final waterGoalCtrl = TextEditingController(text: '${cfg.waterGoal}');
    final sedMinCtrl = TextEditingController(text: '${cfg.sedentaryMinutes}');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('调整天气与健康提醒'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: cityCtrl,
                decoration: const InputDecoration(
                  labelText: '天气城市（留空自动定位）',
                  hintText: '例如：深圳 / 上海',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: birthCtrl,
                decoration: const InputDecoration(
                  labelText: '生日（MM-DD，到日自动换生日帽）',
                  hintText: '例如：05-20',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: waterMinCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '喝水提醒间隔（分钟，0 关闭）',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: waterGoalCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '每日喝水目标（杯）',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: sedMinCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '久坐提醒间隔（分钟，0 关闭）',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('保存同步'),
          ),
        ],
      ),
    );
    if (saved != true || !mounted) return;

    final nextCity = cityCtrl.text.trim();
    final cityChanged = nextCity != cfg.weatherCity;
    await _patchConfig(
      <String, dynamic>{
        'weather_city': nextCity,
        'birthday_mmdd': birthCtrl.text.trim(),
        'water_minutes': int.tryParse(waterMinCtrl.text.trim()) ?? cfg.waterMinutes,
        'water_goal': int.tryParse(waterGoalCtrl.text.trim()) ?? cfg.waterGoal,
        'sedentary_minutes':
            int.tryParse(sedMinCtrl.text.trim()) ?? cfg.sedentaryMinutes,
      },
      toast: '已同步灵宠与天气设置',
      refreshWeather: cityChanged,
    );
  }

  Future<void> _openAddReminderDialog() async {
    final labelCtrl = TextEditingController();
    final timeCtrl = TextEditingController(text: '15:30');
    final intervalCtrl = TextEditingController(text: '60');
    String kind = 'daily';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: MobileTheme.bgCard,
          title: const Text('新增灵宠定时提醒'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: labelCtrl,
                decoration: const InputDecoration(
                  labelText: '提醒内容',
                  hintText: '例如：下午喝杯温水 / 站起来走走',
                ),
              ),
              const SizedBox(height: 10),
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
                        child: ChoiceChip(
                          label: Text(entry.$2),
                          selected: kind == entry.$1,
                          showCheckmark: false,
                          onSelected: (_) => setDlg(() => kind = entry.$1),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (kind == 'interval')
                TextField(
                  controller: intervalCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '每隔多少分钟（5~720）',
                  ),
                )
              else
                TextField(
                  controller: timeCtrl,
                  decoration: InputDecoration(
                    labelText: kind == 'daily' ? '时间（HH:MM）' : '时间（HH:MM 或 YYYY-MM-DD HH:MM）',
                    hintText: '15:30',
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('添加'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final label = labelCtrl.text.trim();
    if (label.isEmpty) return;

    try {
      final next = await widget.api.addPetReminder(
        label: label,
        kind: kind,
        time: kind == 'interval' ? '' : timeCtrl.text.trim(),
        everyMinutes: kind == 'interval'
            ? (int.tryParse(intervalCtrl.text.trim()) ?? 60)
            : 0,
      );
      if (!mounted || next == null) return;
      setState(() => _state = next);
      widget.onStateUpdated(next);
      _showSnack('已添加提醒并同步到电脑');
    } catch (e) {
      if (!mounted) return;
      _showSnack('添加失败：$e', isError: true);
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
                        : () => _refreshAll(forceWeather: true),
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

            // 胶囊双页签
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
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
                      onTap: () => setState(() => _tab = 0),
                    ),
                    _PetSegTab(
                      label: '提醒与设置',
                      selected: _tab == 1,
                      onTap: () => setState(() => _tab = 1),
                    ),
                  ],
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
                  GestureDetector(
                    onTap: () => _runAction(
                      'pat',
                      anim: 'joy',
                      bubble: '嘿嘿～摸头好舒服，鲸鱼耳都要抖起来啦 ✨',
                    ),
                    child: Container(
                      width: 92,
                      height: 92,
                      decoration: BoxDecoration(
                        color: MobileTheme.bgSubtle,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      alignment: Alignment.center,
                      child: WhaleGirlSpriteView(
                        spriteCache: widget.spriteCache,
                        animState: _previewAnim,
                        festivalId: activeFest,
                        size: 80,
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
                  return GestureDetector(
                    onTap: () => _patchConfig(
                      <String, dynamic>{'festival_theme': opt.id},
                      toast: '已切换为「${opt.label}」并同步电脑端',
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6.5,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? MobileTheme.accent
                            : MobileTheme.bgSubtle,
                        borderRadius: BorderRadius.circular(10),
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
    final hasRainAlert = wx != null && (wx.rainSoon || wx.snowSoon || wx.alerts.isNotEmpty);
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
        _PetCard(
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '显示桌面悬浮大肥鱼',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '在会话与清禾页悬浮显示，可拖动或贴边半隐藏',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                value: _floatingVisible,
                activeThumbColor: Colors.white,
                activeTrackColor: MobileTheme.jade,
                onChanged: (v) async {
                  setState(() => _floatingVisible = v);
                  await widget.onToggleFloatingVisible(v);
                },
              ),
              Divider(height: 1, color: MobileTheme.border),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '喝水 / 久坐 / 下雨手机通知',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: MobileTheme.text,
                  ),
                ),
                subtitle: Text(
                  '接入安卓系统通知栏及时提醒',
                  style: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
                ),
                value: _notificationsEnabled,
                activeThumbColor: Colors.white,
                activeTrackColor: MobileTheme.jade,
                onChanged: (v) async {
                  setState(() => _notificationsEnabled = v);
                  await widget.onToggleNotificationsEnabled(v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _PetCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '健康提醒与天气配置（双端同步）',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _openEditConfigDialog,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('编辑'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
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
        const SizedBox(height: 14),
        _PetCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '自定义定时提醒（${_state.reminders.length}）',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  const Spacer(),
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
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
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
                        Switch(
                          value: rem.enabled,
                          activeThumbColor: Colors.white,
                          activeTrackColor: MobileTheme.jade,
                          onChanged: (v) async {
                            try {
                              final next = await widget.api.patchPetReminder(
                                rem.id,
                                enabled: v,
                              );
                              if (!mounted || next == null) return;
                              setState(() => _state = next);
                              widget.onStateUpdated(next);
                            } catch (e) {
                              _showSnack('更新失败：$e', isError: true);
                            }
                          },
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () async {
                            try {
                              final next =
                                  await widget.api.deletePetReminder(rem.id);
                              if (!mounted || next == null) return;
                              setState(() => _state = next);
                              widget.onStateUpdated(next);
                            } catch (e) {
                              _showSnack('删除失败：$e', isError: true);
                            }
                          },
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: MobileTheme.coral,
                          ),
                        ),
                      ],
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
  });

  final Widget child;
  final Color? borderColor;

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
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: child,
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
    return GestureDetector(
      onTap: busy ? null : onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: primary ? MobileTheme.accent : MobileTheme.bgSubtle,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: primary ? MobileTheme.onAccent : MobileTheme.text,
          ),
        ),
      ),
    );
  }
}
