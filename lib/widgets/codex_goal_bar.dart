import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/swarm_api_client.dart';
import '../models/swarm_models.dart';
import 'top_toast.dart';

/// Codex 会话顶部「目标进度条（Goal Mode）」，对齐上游 `CodexGoalBar.jsx`。
class CodexGoalBar extends StatelessWidget {
  const CodexGoalBar({
    super.key,
    required this.workId,
    required this.api,
    required this.goal,
    this.onChanged,
  });

  final String workId;
  final SwarmApiClient api;
  final CodexGoalState? goal;
  final VoidCallback? onChanged;

  static Future<void> openEditorSheet(
    BuildContext context, {
    required String workId,
    required SwarmApiClient api,
    CodexGoalState? currentGoal,
    VoidCallback? onChanged,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: MobileTheme.bg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _CodexGoalEditorSheet(
        workId: workId,
        api: api,
        currentGoal: currentGoal,
        onChanged: onChanged,
      ),
    );
  }

  String _fmtTokens(int v) {
    if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
    if (v >= 1000) return '${(v / 1000).toStringAsFixed(0)}k';
    return '$v';
  }

  @override
  Widget build(BuildContext context) {
    final g = goal;
    if (g == null || g.objective.isEmpty) return const SizedBox.shrink();

    final ratio = g.progressRatio;
    final statusColor = switch (g.status) {
      'completed' => MobileTheme.jade,
      'paused' => MobileTheme.amber,
      'cancelled' => MobileTheme.textMuted,
      _ => MobileTheme.accent,
    };

    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        openEditorSheet(
          context,
          workId: workId,
          api: api,
          currentGoal: g,
          onChanged: onChanged,
        );
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
        decoration: BoxDecoration(
          color: statusColor.withValues(alpha: 0.08),
          border: Border(
            bottom: BorderSide(color: statusColor.withValues(alpha: 0.28)),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.flag_rounded, size: 13.5, color: statusColor),
                const SizedBox(width: 5),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '目标 · ${g.statusLabel}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    g.objective,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: MobileTheme.text,
                    ),
                  ),
                ),
                if (g.tokenBudget != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    '${_fmtTokens(g.tokensUsed)}/${_fmtTokens(g.tokenBudget!)}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: statusColor,
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                Icon(
                  Icons.tune_rounded,
                  size: 14,
                  color: MobileTheme.textMuted,
                ),
              ],
            ),
            if (ratio != null) ...[
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: ratio,
                  minHeight: 3.5,
                  backgroundColor: statusColor.withValues(alpha: 0.16),
                  color: ratio > 0.85 ? MobileTheme.coral : statusColor,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CodexGoalEditorSheet extends StatefulWidget {
  const _CodexGoalEditorSheet({
    required this.workId,
    required this.api,
    this.currentGoal,
    this.onChanged,
  });

  final String workId;
  final SwarmApiClient api;
  final CodexGoalState? currentGoal;
  final VoidCallback? onChanged;

  @override
  State<_CodexGoalEditorSheet> createState() => _CodexGoalEditorSheetState();
}

class _CodexGoalEditorSheetState extends State<_CodexGoalEditorSheet> {
  late final TextEditingController _objCtrl;
  late final TextEditingController _budgetCtrl;
  late String _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _objCtrl = TextEditingController(text: widget.currentGoal?.objective ?? '');
    _budgetCtrl = TextEditingController(
      text: widget.currentGoal?.tokenBudget != null
          ? '${widget.currentGoal!.tokenBudget}'
          : '',
    );
    _status = widget.currentGoal?.status ?? 'active';
  }

  @override
  void dispose() {
    _objCtrl.dispose();
    _budgetCtrl.dispose();
    super.dispose();
  }

  int? _parseBudget(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.isEmpty) return null;
    final m = RegExp(r'^(\d+(?:\.\d+)?)\s*([km])?$').firstMatch(s);
    if (m == null) return -1;
    final val = double.tryParse(m.group(1) ?? '');
    if (val == null || val <= 0) return -1;
    final mult = switch (m.group(2)) {
      'm' => 1000000,
      'k' => 1000,
      _ => 1,
    };
    return (val * mult).round();
  }

  Future<void> _save() async {
    final obj = _objCtrl.text.trim();
    if (obj.isEmpty) {
      TopToast.show(context, '请填写目标描述', isError: true);
      return;
    }
    final budget = _parseBudget(_budgetCtrl.text);
    if (budget == -1) {
      TopToast.show(context, 'Token 预算格式如 500k、2m 或正整数', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.setManagedGoal(
        workId: widget.workId,
        objective: obj,
        status: _status,
        tokenBudget: budget,
        clearTokenBudget: budget == null && widget.currentGoal?.tokenBudget != null,
      );
      if (!mounted) return;
      widget.onChanged?.call();
      TopToast.show(context, '已更新 Codex 会话目标');
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '保存失败：$e', isError: true);
    }
  }

  Future<void> _clear() async {
    setState(() => _busy = true);
    try {
      await widget.api.deleteManagedGoal(widget.workId);
      if (!mounted) return;
      widget.onChanged?.call();
      TopToast.show(context, '已清除当前目标');
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      TopToast.show(context, '清除失败：$e', isError: true);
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
                'Codex 目标进度模式（Goal）',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: MobileTheme.text,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _objCtrl,
                maxLines: 3,
                minLines: 2,
                decoration: const InputDecoration(
                  labelText: '本会话要达成的目标描述',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _budgetCtrl,
                decoration: const InputDecoration(
                  labelText: 'Token 预算（可选，如 500k 或 2m，留空不限）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (widget.currentGoal != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: const [
                    ('active', '进行中'),
                    ('paused', '暂停'),
                    ('completed', '已完成'),
                  ].map((pair) {
                    return ChoiceChip(
                      label: Text(pair.$2, style: const TextStyle(fontSize: 12)),
                      selected: _status == pair.$1,
                      onSelected: (_) => setState(() => _status = pair.$1),
                    );
                  }).toList(growable: false),
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  if (widget.currentGoal != null) ...[
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: MobileTheme.coral,
                      ),
                      onPressed: _busy ? null : _clear,
                      child: const Text('移除目标'),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : _save,
                      child: Text(_busy ? '保存中…' : '保存目标'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
