import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../models/swarm_models.dart';

/// 1:1 复刻 Web `PredictionBar.jsx`：
/// 支持加载态、展开/收起折叠、含笔记角标、置信度、多条切换、填入、⚡直接发、重新预判、忽略与 💤 建议休眠。
class PredictionBar extends StatefulWidget {
  const PredictionBar({
    super.key,
    required this.prediction,
    this.predicting = false,
    required this.onFill,
    required this.onSendDirect,
    this.onParkSession,
    required this.onDismiss,
    required this.onRefresh,
  });

  final SessionPrediction? prediction;
  final bool predicting;
  final void Function(String text) onFill;
  final void Function(String text) onSendDirect;
  final VoidCallback? onParkSession;
  final VoidCallback onDismiss;
  final VoidCallback onRefresh;

  @override
  State<PredictionBar> createState() => _PredictionBarState();
}

class _PredictionBarState extends State<PredictionBar> {
  int _idx = 0;
  bool _expanded = true;

  @override
  void didUpdateWidget(covariant PredictionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.prediction?.turnKey != widget.prediction?.turnKey) {
      _idx = 0;
      _expanded = true;
    } else if (oldWidget.prediction?.generatedAt !=
        widget.prediction?.generatedAt) {
      _idx = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final pred = widget.prediction;
    final isReplyReady = pred?.isReplyReady == true;
    final isParkReady = pred?.isParkReady == true;

    if (!isReplyReady && !isParkReady) {
      if (!widget.predicting) return const SizedBox.shrink();
      return Container(
        margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: MobileTheme.indigoBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: MobileTheme.indigoBorder),
        ),
        child: Row(
          children: [
            const Text('🔮', style: TextStyle(fontSize: 13)),
            const SizedBox(width: 6),
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: MobileTheme.indigo,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '正在结合历史与笔记判断是否需要推进…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: MobileTheme.textSoft),
              ),
            ),
          ],
        ),
      );
    }

    if (isParkReady) {
      return _buildParkBar(pred!);
    }
    return _buildReplyBar(pred!);
  }

  Widget _buildParkBar(SessionPrediction pred) {
    final reason = pred.parkReason.isNotEmpty
        ? pred.parkReason
        : '当前阶段已告一段落，继续发消息易造成空转';

    if (!_expanded) {
      return Container(
        margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: MobileTheme.bgCard,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: MobileTheme.borderStrong),
        ),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _expanded = true);
                },
                child: Row(
                  children: [
                    Text(
                      '💤 建议先休眠',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.textSoft,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        reason,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: MobileTheme.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.onParkSession != null)
              _MiniBtn(label: '休眠', onTap: widget.onParkSession!),
            const SizedBox(width: 4),
            _MiniBtn(
              label: '展开 ▴',
              onTap: () => setState(() => _expanded = true),
            ),
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MobileTheme.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '💤 建议先休眠',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: MobileTheme.text,
                ),
              ),
              const Spacer(),
              if (widget.onParkSession != null) ...[
                _MiniBtn(
                  label: '💤 休眠',
                  accent: true,
                  onTap: widget.onParkSession!,
                ),
                const SizedBox(width: 5),
              ],
              _MiniIconBtn(
                icon: Icons.refresh_rounded,
                loading: widget.predicting,
                tooltip: '重新评估',
                onTap: widget.onRefresh,
              ),
              _MiniBtn(
                label: '收起 ▾',
                onTap: () => setState(() => _expanded = false),
              ),
              const SizedBox(width: 4),
              _MiniBtn(label: '忽略', muted: true, onTap: widget.onDismiss),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            reason,
            style: TextStyle(
              fontSize: 12.5,
              color: MobileTheme.textSoft,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReplyBar(SessionPrediction pred) {
    final options = pred.options;
    final cur = options[_idx % options.length];

    if (!_expanded) {
      return Container(
        margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: MobileTheme.indigoBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: MobileTheme.indigoBorder),
        ),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _expanded = true);
                },
                child: Row(
                  children: [
                    Text(
                      '🔮 猜你会说',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.indigo,
                      ),
                    ),
                    if (options.length > 1) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 0.5,
                        ),
                        decoration: BoxDecoration(
                          color: MobileTheme.indigo.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${options.length}',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.indigo,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        cur.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: MobileTheme.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
            _MiniBtn(
              label: '展开 ▴',
              accent: true,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _expanded = true);
              },
            ),
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: MobileTheme.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MobileTheme.indigoBorder),
        boxShadow: [
          BoxShadow(
            color: MobileTheme.shadowColor,
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶行：标签 + 含笔记 + 置信度 + 控制按钮（自适应紧凑排布，窄屏零溢出）
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 4,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '🔮 猜你会说',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: MobileTheme.indigo,
                      ),
                    ),
                    if (pred.basedOnNotes)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 0.5,
                        ),
                        decoration: BoxDecoration(
                          color: MobileTheme.amberBg,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: MobileTheme.amberBorder),
                        ),
                        child: Text(
                          '笔记',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: MobileTheme.amber,
                          ),
                        ),
                      ),
                    Text(
                      '${cur.confidencePct}%',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (options.length > 1)
                _MiniBtn(
                  label: '换(${(_idx % options.length) + 1}/${options.length})',
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _idx = (_idx + 1) % options.length);
                  },
                ),
              _MiniIconBtn(
                icon: Icons.refresh_rounded,
                loading: widget.predicting,
                tooltip: '重新预判',
                onTap: widget.onRefresh,
              ),
              _MiniBtn(
                label: '收起',
                onTap: () => setState(() => _expanded = false),
              ),
              _MiniBtn(label: '忽略', muted: true, onTap: widget.onDismiss),
            ],
          ),
          const SizedBox(height: 6),
          // 猜测文本主体（点击可填入）
          GestureDetector(
            onTap: () => widget.onFill(cur.text),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: MobileTheme.bgSubtle,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                cur.text,
                style: TextStyle(
                  fontSize: 13,
                  color: MobileTheme.text,
                  height: 1.42,
                ),
              ),
            ),
          ),
          if (cur.reason.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '理由：${cur.reason}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: MobileTheme.textMuted),
            ),
          ],
          const SizedBox(height: 7),
          // 操作按钮：填入 + ⚡ 直接发
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton(
                onPressed: () => widget.onFill(cur.text),
                style: OutlinedButton.styleFrom(
                  foregroundColor: MobileTheme.indigo,
                  side: BorderSide(color: MobileTheme.indigoBorder),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  '填入微调',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => widget.onSendDirect(cur.text),
                style: FilledButton.styleFrom(
                  backgroundColor: MobileTheme.accent,
                  foregroundColor: MobileTheme.onAccent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  '⚡ 直接发',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
    required this.label,
    required this.onTap,
    this.accent = false,
    this.muted = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool accent;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: accent ? FontWeight.w700 : FontWeight.w500,
            color: accent
                ? MobileTheme.accent
                : muted
                    ? MobileTheme.textMuted
                    : MobileTheme.textSoft,
          ),
        ),
      ),
    );
  }
}

class _MiniIconBtn extends StatelessWidget {
  const _MiniIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.loading = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: loading ? null : onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: loading
            ? SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: MobileTheme.accent,
                ),
              )
            : Icon(icon, size: 15, color: MobileTheme.textSoft),
      ),
    );
  }
}
