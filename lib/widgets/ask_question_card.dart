import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../models/swarm_models.dart';

final RegExp _optionLineRe = RegExp(r'^\s*[-*]\s*\[(\d+)\]\s+(.+)$');
final RegExp _recPrefixRe = RegExp(
  r'^\s*(?:\(\s*recommended\s*\)|（\s*推荐\s*）|\(\s*推荐\s*\))\s*',
  caseSensitive: false,
);
final RegExp _recSuffixRe = RegExp(
  r'\s*(?:\(\s*recommended\s*\)|（\s*推荐\s*）|\(\s*推荐\s*\))\s*$',
  caseSensitive: false,
);

/// 解析 agy / ACP 格式化的 `ask_question` Markdown 文本为结构化题目（1:1 对齐 `AskQuestionCard.jsx`）。
List<AskQuestionItem> parseAskQuestionsText(String rawText) {
  final lines = rawText.replaceAll('\r\n', '\n').split('\n');
  final questions = <AskQuestionItem>[];
  final pendingHeading = <String>[];
  String? curId;
  String? curQuestion;
  var curMulti = false;
  var curOptions = <AskQuestionOption>[];

  void flushCurrent() {
    if (curQuestion != null && curOptions.isNotEmpty) {
      questions.add(
        AskQuestionItem(
          id: curId ?? 'q${questions.length + 1}',
          question: curQuestion!,
          isMultiSelect: curMulti,
          isOther: true,
          options: List<AskQuestionOption>.from(curOptions),
        ),
      );
    }
    curId = null;
    curQuestion = null;
    curMulti = false;
    curOptions = <AskQuestionOption>[];
  }

  for (final rawLine in lines) {
    final line = rawLine.trim();
    final m = _optionLineRe.firstMatch(rawLine);
    if (m != null) {
      if (curQuestion == null) {
        final filtered = pendingHeading
            .where((s) => s.isNotEmpty && !RegExp(r'^[-=]{3,}$').hasMatch(s))
            .toList();
        final tail = filtered.length > 2
            ? filtered.sublist(filtered.length - 2)
            : filtered;
        final headingText = tail
            .join(' ')
            .replaceFirst(RegExp(r'^#+\s*'), '')
            .replaceFirst(
              RegExp(r'^(?:Q\d+[:：.\s]+|\d+[.)、]\s*)', caseSensitive: false),
              '',
            )
            .trim();
        pendingHeading.clear();
        curId = 'q${questions.length + 1}';
        curQuestion = headingText.isNotEmpty
            ? headingText
            : '问题 ${questions.length + 1}';
        curMulti = RegExp(
          r'多选|select all|multi[- ]?select',
          caseSensitive: false,
        ).hasMatch(headingText);
      }
      curOptions.add(AskQuestionOption(label: m.group(2)!.trim()));
      continue;
    }

    if (line.isEmpty) {
      if (curQuestion != null) flushCurrent();
      continue;
    }

    if (curQuestion != null) {
      flushCurrent();
    }
    pendingHeading.add(line);
  }
  flushCurrent();

  return questions
      .where((q) => q.question.isNotEmpty && q.options.length >= 2)
      .toList();
}

/// 检测会话末尾是否存在待用户选择的 `ask_question`。
PendingAskQuestion? extractPendingAskQuestions(
  List<ChatMessage> messages,
  bool isRunning,
) {
  if (isRunning || messages.isEmpty) return null;
  final last = messages.last;
  if (last.role != 'assistant' || last.streaming) return null;

  if (last.askQuestions.isNotEmpty) {
    return PendingAskQuestion(
      messageId: last.id.isNotEmpty ? last.id : 'ask',
      questions: last.askQuestions,
    );
  }

  final hasPendingAskTool = last.tools.any(
    (t) =>
        t.title.toLowerCase().contains('ask_question') &&
        t.status.toLowerCase() != 'completed',
  );
  if (!hasPendingAskTool) return null;

  final parsed = parseAskQuestionsText(last.text);
  if (parsed.isEmpty) return null;
  return PendingAskQuestion(
    messageId: last.id.isNotEmpty ? last.id : 'ask',
    questions: parsed,
  );
}

class _OptionDisplay {
  const _OptionDisplay({
    required this.title,
    required this.desc,
    required this.recommended,
  });

  final String title;
  final String desc;
  final bool recommended;
}

_OptionDisplay _splitOptionDisplay(AskQuestionOption opt) {
  var rawLabel = opt.label.trim();
  final explicitDesc = opt.description.trim();
  final recommended =
      _recPrefixRe.hasMatch(rawLabel) || _recSuffixRe.hasMatch(rawLabel);
  rawLabel =
      rawLabel.replaceFirst(_recPrefixRe, '').replaceFirst(_recSuffixRe, '').trim();

  if (explicitDesc.isNotEmpty) {
    return _OptionDisplay(
      title: rawLabel,
      desc: explicitDesc,
      recommended: recommended,
    );
  }

  final zhIdx = rawLabel.indexOf('：');
  final enIdx = rawLabel.indexOf(': ');
  var splitIdx = -1;
  var sepLen = 1;
  if (zhIdx > 0 && zhIdx <= 60) {
    splitIdx = zhIdx;
    sepLen = 1;
  } else if (enIdx > 0 && enIdx <= 60) {
    splitIdx = enIdx;
    sepLen = 2;
  }

  if (splitIdx > 0 && rawLabel.length - splitIdx > 12) {
    return _OptionDisplay(
      title: rawLabel.substring(0, splitIdx).trim(),
      desc: rawLabel.substring(splitIdx + sepLen).trim(),
      recommended: recommended,
    );
  }
  return _OptionDisplay(title: rawLabel, desc: '', recommended: recommended);
}

class AskQuestionSubmission {
  const AskQuestionSubmission({
    required this.text,
    required this.answers,
  });

  final String text;
  final Map<String, List<String>> answers;
}

/// 原生 Apple 风格交互式提问卡片（支持单选/多选、推荐标记、自定义补充说明，复用于助理页与工作台会话页）。
class AskQuestionCard extends StatefulWidget {
  const AskQuestionCard({
    super.key,
    required this.keyId,
    required this.questions,
    required this.onSubmit,
    this.onDismiss,
    this.disabled = false,
  });

  final String keyId;
  final List<AskQuestionItem> questions;
  final Future<void> Function(AskQuestionSubmission submission) onSubmit;
  final Future<void> Function()? onDismiss;
  final bool disabled;

  @override
  State<AskQuestionCard> createState() => _AskQuestionCardState();
}

class _AskQuestionCardState extends State<AskQuestionCard> {
  final Map<String, List<int>> _selectedMap = <String, List<int>>{};
  final Map<String, TextEditingController> _customCtrls =
      <String, TextEditingController>{};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _syncControllers();
  }

  @override
  void didUpdateWidget(covariant AskQuestionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyId != widget.keyId) {
      _selectedMap.clear();
      for (final c in _customCtrls.values) {
        c.clear();
      }
      _submitting = false;
    }
    _syncControllers();
  }

  void _syncControllers() {
    final ids = widget.questions.map((q) => q.id).toSet();
    for (final q in widget.questions) {
      _customCtrls.putIfAbsent(q.id, () {
        final ctrl = TextEditingController();
        ctrl.addListener(() {
          if (mounted) setState(() {});
        });
        return ctrl;
      });
    }
    final staleKeys =
        _customCtrls.keys.where((k) => !ids.contains(k)).toList();
    for (final k in staleKeys) {
      _customCtrls.remove(k)?.dispose();
    }
  }

  @override
  void dispose() {
    for (final c in _customCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _toggleOption(String qid, int idx, bool isMulti) {
    if (widget.disabled || _submitting) return;
    HapticFeedback.selectionClick();
    setState(() {
      final cur = List<int>.from(_selectedMap[qid] ?? const <int>[]);
      if (isMulti) {
        if (cur.contains(idx)) {
          cur.remove(idx);
        } else {
          cur.add(idx);
          cur.sort();
        }
        _selectedMap[qid] = cur;
      } else {
        _selectedMap[qid] = cur.contains(idx) ? <int>[] : <int>[idx];
      }
    });
  }

  int get _answeredCount {
    var count = 0;
    for (final q in widget.questions) {
      final sel = _selectedMap[q.id] ?? const <int>[];
      final custom = _customCtrls[q.id]?.text.trim() ?? '';
      if (sel.isNotEmpty || custom.isNotEmpty) count++;
    }
    return count;
  }

  Future<void> _handleSubmit() async {
    if (_answeredCount == 0 || widget.disabled || _submitting) return;
    HapticFeedback.lightImpact();
    setState(() => _submitting = true);
    try {
      final answers = <String, List<String>>{};
      final lines = <String>[];
      final multiQ = widget.questions.length > 1;

      for (var qIdx = 0; qIdx < widget.questions.length; qIdx++) {
        final q = widget.questions[qIdx];
        final selIdxs = _selectedMap[q.id] ?? const <int>[];
        final custom = _customCtrls[q.id]?.text.trim() ?? '';
        final chosenLabels = <String>[];
        for (final idx in selIdxs) {
          if (idx >= 0 && idx < q.options.length) {
            chosenLabels.add(q.options[idx].label.trim());
          }
        }

        final ansList = <String>[...chosenLabels];
        if (custom.isNotEmpty) ansList.add(custom);
        answers[q.id] = ansList;

        var formatted = '';
        if (chosenLabels.isNotEmpty && custom.isNotEmpty) {
          formatted = selIdxs.length == 1
              ? '${selIdxs.first + 1}. ${chosenLabels.first}\n补充说明：$custom'
              : '${chosenLabels.join("；")}\n补充说明：$custom';
        } else if (chosenLabels.isNotEmpty) {
          formatted = selIdxs.length == 1
              ? '${selIdxs.first + 1}. ${chosenLabels.first}'
              : [
                  for (var i = 0; i < chosenLabels.length; i++)
                    '${selIdxs[i] + 1}. ${chosenLabels[i]}',
                ].join('；');
        } else if (custom.isNotEmpty) {
          formatted = custom;
        }

        if (formatted.isNotEmpty) {
          lines.add(multiQ ? 'Q${qIdx + 1} (${q.question}): $formatted' : formatted);
        }
      }

      FocusManager.instance.primaryFocus?.unfocus();
      await widget.onSubmit(
        AskQuestionSubmission(
          text: lines.join('\n'),
          answers: answers,
        ),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    if (widget.questions.isEmpty) return const SizedBox.shrink();

    final answered = _answeredCount;
    final canSubmit = answered > 0 && !widget.disabled && !_submitting;

    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      constraints: const BoxConstraints(maxHeight: 330),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MobileTheme.accentBorder, width: 1.0),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 6),
            child: Row(
              children: [
                Icon(
                  Icons.help_outline_rounded,
                  size: 16,
                  color: MobileTheme.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.questions.length > 1
                        ? '需要你的选择 ($answered/${widget.questions.length})'
                        : '需要你的选择',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                ),
                if (widget.onDismiss != null)
                  InkWell(
                    onTap: _submitting ? null : () => widget.onDismiss!(),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        '跳过',
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var qIdx = 0; qIdx < widget.questions.length; qIdx++) ...[
                    if (qIdx > 0) const SizedBox(height: 10),
                    _buildQuestionBlock(widget.questions[qIdx], qIdx),
                  ],
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 9),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: MobileTheme.border.withValues(alpha: 0.6),
                  width: 0.6,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    answered == 0 ? '请先点选至少一个选项或填写回答' : '点提交立即回复',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: MobileTheme.textMuted,
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: canSubmit ? _handleSubmit : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: MobileTheme.accent,
                    foregroundColor: MobileTheme.onAccent,
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                  ),
                  child: Text(
                    _submitting ? '提交中…' : '确认提交',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuestionBlock(AskQuestionItem q, int qIdx) {
    final selIdxs = _selectedMap[q.id] ?? const <int>[];
    final ctrl = _customCtrls[q.id]!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (q.header.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: MobileTheme.accentBg,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  q.header,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: MobileTheme.accent,
                  ),
                ),
              ),
            Text(
              widget.questions.length > 1
                  ? '${qIdx + 1}. ${q.question}'
                  : q.question,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: MobileTheme.text,
              ),
            ),
            if (q.isMultiSelect)
              Text(
                '可多选',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: MobileTheme.accent,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        for (var oIdx = 0; oIdx < q.options.length; oIdx++) ...[
          _buildOptionTile(q, oIdx, selIdxs.contains(oIdx)),
          const SizedBox(height: 5),
        ],
        if (q.isOther)
          TextField(
            controller: ctrl,
            obscureText: q.isSecret,
            enabled: !widget.disabled && !_submitting,
            style: TextStyle(fontSize: 12.5, color: MobileTheme.text),
            decoration: InputDecoration(
              isDense: true,
              hintText: selIdxs.isNotEmpty
                  ? '补充说明（可选，会随所选方案一并发出）'
                  : '或直接输入其他自定义回答…',
              hintStyle: TextStyle(fontSize: 12, color: MobileTheme.textMuted),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              filled: true,
              fillColor: MobileTheme.bgSubtle,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildOptionTile(AskQuestionItem q, int oIdx, bool checked) {
    final disp = _splitOptionDisplay(q.options[oIdx]);
    return InkWell(
      onTap: () => _toggleOption(q.id, oIdx, q.isMultiSelect),
      borderRadius: BorderRadius.circular(11),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: checked ? MobileTheme.accentBg : MobileTheme.bgSubtle,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: checked
                ? MobileTheme.accent
                : disp.recommended
                    ? MobileTheme.accentBorder
                    : MobileTheme.border.withValues(alpha: 0.65),
            width: checked ? 1.2 : 0.8,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                q.isMultiSelect
                    ? (checked
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded)
                    : (checked
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded),
                size: 17,
                color: checked ? MobileTheme.accent : MobileTheme.textMuted,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          disp.title,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: MobileTheme.text,
                          ),
                        ),
                      ),
                      if (disp.recommended) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5.5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: MobileTheme.jadeBg,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '推荐',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: MobileTheme.jade,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (disp.desc.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      disp.desc,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
