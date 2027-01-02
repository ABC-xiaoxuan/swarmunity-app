import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/v170_models.dart';
import '../widgets/top_toast.dart';

/// 原生「定时提醒与周期巡检（Routines）」管理页，对齐上游 `RoutinesModal.jsx`。
class RoutinesPage extends StatefulWidget {
  const RoutinesPage({
    super.key,
    required this.api,
    this.onStateChanged,
  });

  final SwarmApiClient api;
  final ValueChanged<RoutinesState>? onStateChanged;

  @override
  State<RoutinesPage> createState() => _RoutinesPageState();
}

class _RoutinesPageState extends State<RoutinesPage> {
  RoutinesState? _state;
  bool _loading = true;
  bool _togglingPauseAll = false;
  final Set<String> _busyIds = <String>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final st = await widget.api.fetchRoutines(includeDone: true);
      if (!mounted) return;
      setState(() {
        _state = st;
        _loading = false;
      });
      widget.onStateChanged?.call(st);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _togglePauseAll() async {
    final cur = _state;
    if (cur == null || _togglingPauseAll) return;
    HapticFeedback.selectionClick();
    setState(() => _togglingPauseAll = true);
    try {
      final next = await widget.api.pauseAllRoutines(!cur.pausedAll);
      if (!mounted) return;
      setState(() {
        _state = next;
        _togglingPauseAll = false;
      });
      widget.onStateChanged?.call(next);
      TopToast.show(
        context,
        next.pausedAll ? '已全局暂停全部定时提醒' : '已恢复全部定时提醒',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _togglingPauseAll = false);
      TopToast.show(context, '切换失败：$e', isError: true);
    }
  }

  Future<void> _toggleOne(RoutineItem item, bool enabled) async {
    if (_busyIds.contains(item.id)) return;
    HapticFeedback.selectionClick();
    setState(() => _busyIds.add(item.id));
    try {
      final next = await widget.api.patchRoutine(
        item.id,
        <String, dynamic>{'enabled': enabled},
      );
      if (!mounted) return;
      setState(() {
        _state = next;
        _busyIds.remove(item.id);
      });
      widget.onStateChanged?.call(next);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyIds.remove(item.id));
      TopToast.show(context, '更新失败：$e', isError: true);
    }
  }

  Future<void> _runNow(RoutineItem item) async {
    if (_busyIds.contains(item.id)) return;
    HapticFeedback.mediumImpact();
    setState(() => _busyIds.add(item.id));
    try {
      await widget.api.runRoutineNow(item.id);
      if (!mounted) return;
      TopToast.show(context, '已立即触发「${item.displayTitle}」');
      await _load();
    } catch (e) {
      if (!mounted) return;
      TopToast.show(context, '立即执行失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busyIds.remove(item.id));
    }
  }

  Future<void> _deleteOne(RoutineItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MobileTheme.bgCard,
        title: const Text('删除定时提醒？'),
        content: Text('确定删除「${item.displayTitle}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: MobileTheme.coral),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busyIds.add(item.id));
    try {
      final next = await widget.api.deleteRoutine(item.id);
      if (!mounted) return;
      setState(() {
        _state = next;
        _busyIds.remove(item.id);
      });
      widget.onStateChanged?.call(next);
      TopToast.show(context, '已删除定时提醒');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busyIds.remove(item.id));
      TopToast.show(context, '删除失败：$e', isError: true);
    }
  }

  Future<void> _openEditor({RoutineItem? editing}) async {
    final next = await showModalBottomSheet<RoutinesState>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _RoutineEditorSheet(
        api: widget.api,
        editing: editing,
      ),
    );
    if (next != null && mounted) {
      setState(() => _state = next);
      widget.onStateChanged?.call(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final st = _state;
    final items = st?.routines ?? const <RoutineItem>[];
    final history = st?.history ?? const <RoutineHistoryItem>[];

    return Scaffold(
      backgroundColor: MobileTheme.bg,
      appBar: AppBar(
        backgroundColor: MobileTheme.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          '定时提醒与巡检',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: MobileTheme.text,
          ),
        ),
        actions: [
          if (st != null)
            TextButton.icon(
              onPressed: _togglingPauseAll ? null : _togglePauseAll,
              icon: Icon(
                st.pausedAll
                    ? Icons.play_arrow_rounded
                    : Icons.pause_circle_outline_rounded,
                size: 17,
                color: st.pausedAll ? MobileTheme.jade : MobileTheme.amber,
              ),
              label: Text(
                st.pausedAll ? '恢复全部' : '暂停全部',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: st.pausedAll ? MobileTheme.jade : MobileTheme.amber,
                ),
              ),
            ),
          IconButton(
            tooltip: '新建定时提醒',
            onPressed: () => _openEditor(),
            icon: Icon(Icons.add_circle_rounded, color: MobileTheme.accent),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: MobileTheme.accent),
            )
          : _error != null && st == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: MobileTheme.accent,
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 36),
                    children: [
                      if (st?.pausedAll == true)
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: MobileTheme.amberBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: MobileTheme.amberBorder),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.pause_circle_filled_rounded,
                                  size: 18, color: MobileTheme.amber),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '已开启全局暂停，所有定时提醒暂不触发。',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: MobileTheme.amber,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (items.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            color: MobileTheme.bgCard,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: MobileTheme.border.withValues(alpha: 0.72),
                            ),
                          ),
                          child: Column(
                            children: [
                              Icon(Icons.alarm_add_rounded,
                                  size: 36, color: MobileTheme.textMuted),
                              const SizedBox(height: 8),
                              Text(
                                '还没有定时提醒或周期巡检',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: MobileTheme.text,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '支持到点推送通知，或自动唤醒办公机助理执行巡检与总结。',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: MobileTheme.textMuted,
                                ),
                              ),
                              const SizedBox(height: 14),
                              FilledButton.icon(
                                onPressed: () => _openEditor(),
                                icon: const Icon(Icons.add_rounded, size: 17),
                                label: const Text('新建第一条定时提醒'),
                              ),
                            ],
                          ),
                        )
                      else
                        for (final r in items) ...[
                          _buildRoutineCard(r),
                          const SizedBox(height: 10),
                        ],
                      if (history.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Text(
                          '最近触发记录（${history.length}）',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.textSoft,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          decoration: BoxDecoration(
                            color: MobileTheme.bgCard,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: MobileTheme.border.withValues(alpha: 0.72),
                            ),
                          ),
                          child: Column(
                            children: [
                              for (var i = 0;
                                  i < history.take(10).length;
                                  i++) ...[
                                if (i > 0)
                                  Divider(
                                    height: 0.6,
                                    indent: 14,
                                    color: MobileTheme.border,
                                  ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 9),
                                  child: Row(
                                    children: [
                                      Icon(
                                        history[i].ok
                                            ? Icons.check_circle_rounded
                                            : Icons.error_outline_rounded,
                                        size: 15,
                                        color: history[i].ok
                                            ? MobileTheme.jade
                                            : MobileTheme.coral,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          history[i].title.isNotEmpty
                                              ? history[i].title
                                              : history[i].text,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: MobileTheme.text,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        history[i].triggeredLocal,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: MobileTheme.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
    );
  }

  Widget _buildRoutineCard(RoutineItem r) {
    final busy = _busyIds.contains(r.id);
    final isDone = r.status == 'completed' || r.status == 'expired';
    final isPrompt = r.actionMode == 'assistant_prompt';

    return Material(
      color: MobileTheme.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(
          color: MobileTheme.border.withValues(alpha: 0.72),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: isDone
                              ? MobileTheme.textMuted
                              : MobileTheme.text,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _pill(
                            r.scheduleSummary,
                            MobileTheme.accent,
                            MobileTheme.accentBg,
                          ),
                          _pill(
                            isPrompt ? '唤醒助理执行' : '仅提醒通知',
                            isPrompt
                                ? MobileTheme.indigo
                                : MobileTheme.textSoft,
                            isPrompt
                                ? MobileTheme.indigoBg
                                : MobileTheme.bgSubtle,
                          ),
                          if (isDone)
                            _pill(
                              r.status == 'completed' ? '已完成' : '已过期',
                              MobileTheme.textMuted,
                              MobileTheme.bgSubtle,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!isDone)
                  Switch.adaptive(
                    value: r.enabled,
                    activeTrackColor: MobileTheme.accent,
                    onChanged: busy ? null : (v) => _toggleOne(r, v),
                  ),
              ],
            ),
            if (r.text.isNotEmpty && r.text != r.displayTitle) ...[
              const SizedBox(height: 6),
              Text(
                r.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: MobileTheme.textSoft,
                ),
              ),
            ],
            if (r.nextRunLocal.isNotEmpty && !isDone) ...[
              const SizedBox(height: 5),
              Text(
                '下次执行：${r.nextRunLocal}${r.runCount > 0 ? ' · 已运行 ${r.runCount} 次' : ''}',
                style: TextStyle(fontSize: 11.5, color: MobileTheme.textMuted),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                TextButton.icon(
                  onPressed: busy ? null : () => _runNow(r),
                  icon: const Icon(Icons.play_arrow_rounded, size: 16),
                  label: const Text('立即执行'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                TextButton.icon(
                  onPressed: busy ? null : () => _openEditor(editing: r),
                  icon: const Icon(Icons.edit_rounded, size: 15),
                  label: const Text('编辑'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: busy ? null : () => _deleteOne(r),
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 15, color: MobileTheme.coral),
                  label: Text('删除', style: TextStyle(color: MobileTheme.coral)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(String label, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

class _RoutineEditorSheet extends StatefulWidget {
  const _RoutineEditorSheet({
    required this.api,
    this.editing,
  });

  final SwarmApiClient api;
  final RoutineItem? editing;

  @override
  State<_RoutineEditorSheet> createState() => _RoutineEditorSheetState();
}

class _RoutineEditorSheetState extends State<_RoutineEditorSheet> {
  late String _kind; // once | recurring
  late String _actionMode; // notify | assistant_prompt
  late String _scheduleType; // daily | weekdays | interval
  late final TextEditingController _titleCtrl;
  late final TextEditingController _textCtrl;
  late final TextEditingController _delayCtrl;
  late final TextEditingController _timeCtrl;
  late final TextEditingController _intervalCtrl;
  bool _saving = false;

  bool get _isEditing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.editing;
    _kind = e?.kind ?? 'recurring';
    _actionMode = e?.actionMode ?? 'assistant_prompt';
    _scheduleType =
        (e?.scheduleType.isNotEmpty == true) ? e!.scheduleType : 'daily';
    _titleCtrl = TextEditingController(text: e?.title ?? '');
    _textCtrl = TextEditingController(text: e?.text ?? '');
    _delayCtrl = TextEditingController(text: '30m');
    _timeCtrl = TextEditingController(
      text: (e?.timeOfDay.isNotEmpty == true) ? e!.timeOfDay : '09:30',
    );
    _intervalCtrl = TextEditingController(
      text: (e != null && e.intervalMinutes > 0) ? '${e.intervalMinutes}' : '60',
    );
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _textCtrl.dispose();
    _delayCtrl.dispose();
    _timeCtrl.dispose();
    _intervalCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) {
      TopToast.show(context, '请填写提醒内容或助理指令', isError: true);
      return;
    }
    setState(() => _saving = true);
    try {
      RoutinesState next;
      if (_isEditing) {
        final patch = <String, dynamic>{
          'title': _titleCtrl.text.trim(),
          'text': text,
          'action_mode': _actionMode,
        };
        if (_kind == 'recurring') {
          patch['schedule_type'] = _scheduleType;
          if (_scheduleType == 'interval') {
            patch['interval_minutes'] =
                int.tryParse(_intervalCtrl.text.trim()) ?? 60;
          } else {
            patch['time_of_day'] = _timeCtrl.text.trim();
          }
        } else if (_delayCtrl.text.trim().isNotEmpty) {
          patch['delay'] = _delayCtrl.text.trim();
        }
        next = await widget.api.patchRoutine(widget.editing!.id, patch);
      } else {
        next = await widget.api.createRoutine(
          kind: _kind,
          title: _titleCtrl.text.trim(),
          text: text,
          actionMode: _actionMode,
          delay: _kind == 'once' ? _delayCtrl.text.trim() : '',
          scheduleType: _kind == 'recurring' ? _scheduleType : '',
          timeOfDay: (_kind == 'recurring' && _scheduleType != 'interval')
              ? _timeCtrl.text.trim()
              : '',
          intervalMinutes:
              (_kind == 'recurring' && _scheduleType == 'interval')
                  ? (int.tryParse(_intervalCtrl.text.trim()) ?? 60)
                  : 0,
        );
      }
      if (!mounted) return;
      TopToast.show(context, _isEditing ? '已保存修改' : '已创建定时提醒');
      Navigator.of(context).pop(next);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      TopToast.show(context, '保存失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: MobileTheme.textMuted.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _isEditing ? '编辑定时提醒' : '新建定时提醒 / 巡检',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 10),
              if (!_isEditing)
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment<String>(value: 'recurring', label: Text('周期循环')),
                    ButtonSegment<String>(value: 'once', label: Text('一次性提醒')),
                  ],
                  selected: <String>{_kind},
                  onSelectionChanged: (s) => setState(() => _kind = s.first),
                ),
              const SizedBox(height: 10),
              if (_kind == 'once') ...[
                TextField(
                  controller: _delayCtrl,
                  decoration: const InputDecoration(
                    labelText: '延迟时间（如 15m / 1h / 2h30m）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: const ['15m', '30m', '1h', '2h'].map((d) {
                    return ActionChip(
                      label: Text(d, style: const TextStyle(fontSize: 12)),
                      onPressed: () => setState(() => _delayCtrl.text = d),
                    );
                  }).toList(growable: false),
                ),
              ] else ...[
                Wrap(
                  spacing: 6,
                  children: const [
                    ('daily', '每天'),
                    ('weekdays', '工作日'),
                    ('interval', '固定间隔'),
                  ].map((pair) {
                    return ChoiceChip(
                      label: Text(pair.$2, style: const TextStyle(fontSize: 12)),
                      selected: _scheduleType == pair.$1,
                      onSelected: (_) =>
                          setState(() => _scheduleType = pair.$1),
                    );
                  }).toList(growable: false),
                ),
                const SizedBox(height: 8),
                if (_scheduleType == 'interval')
                  TextField(
                    controller: _intervalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '每隔多少分钟执行一次（最少 15 分钟）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  )
                else
                  TextField(
                    controller: _timeCtrl,
                    decoration: const InputDecoration(
                      labelText: '执行时间（24 小时制，如 09:30 或 18:00）',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                children: const [
                  ('assistant_prompt', '到点让助理执行'),
                  ('notify', '仅发提醒通知'),
                ].map((pair) {
                  return ChoiceChip(
                    label: Text(pair.$2, style: const TextStyle(fontSize: 12)),
                    selected: _actionMode == pair.$1,
                    onSelected: (_) => setState(() => _actionMode = pair.$1),
                  );
                }).toList(growable: false),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(
                  labelText: '标题（可选）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _textCtrl,
                maxLines: 3,
                minLines: 2,
                decoration: InputDecoration(
                  labelText: _actionMode == 'assistant_prompt'
                      ? '到点发给助理的指令内容'
                      : '提醒文案内容',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? '保存中…' : '保存'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
