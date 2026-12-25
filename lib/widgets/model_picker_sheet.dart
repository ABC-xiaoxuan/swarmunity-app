import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../models/swarm_models.dart';

/// 通用 Apple 风格可搜索模型选择底栏（供新建会话与单会话内切换模型复用，轻松适配 50+ 个模型）。
Future<String?> showSearchableModelPicker({
  required BuildContext context,
  required String engineLabel,
  required List<CatalogOption> models,
  required String selectedId,
  bool includeDefaultOption = true,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: MobileTheme.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _SearchableModelPickerSheet(
      engineLabel: engineLabel,
      models: models,
      selectedId: selectedId,
      includeDefaultOption: includeDefaultOption,
    ),
  );
}

class _SearchableModelPickerSheet extends StatefulWidget {
  const _SearchableModelPickerSheet({
    required this.engineLabel,
    required this.models,
    required this.selectedId,
    required this.includeDefaultOption,
  });

  final String engineLabel;
  final List<CatalogOption> models;
  final String selectedId;
  final bool includeDefaultOption;

  @override
  State<_SearchableModelPickerSheet> createState() =>
      _SearchableModelPickerSheetState();
}

class _SearchableModelPickerSheetState
    extends State<_SearchableModelPickerSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.models
        : widget.models
            .where(
              (m) =>
                  m.label.toLowerCase().contains(q) ||
                  m.id.toLowerCase().contains(q),
            )
            .toList();

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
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
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
              child: Row(
                children: [
                  Text(
                    '选择 ${widget.engineLabel} 模型',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: MobileTheme.text,
                    ),
                  ),
                  const Spacer(),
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
            if (widget.models.length > 6)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v),
                  style: TextStyle(fontSize: 14, color: MobileTheme.text),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: MobileTheme.bgCard,
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: MobileTheme.textMuted,
                    ),
                    hintText: '搜索模型名称或 ID（共 ${widget.models.length} 个）',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: MobileTheme.textMuted,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: MobileTheme.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: MobileTheme.border),
                    ),
                  ),
                ),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  Material(
                    color: MobileTheme.bgCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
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
                      children: [
                        if (widget.includeDefaultOption)
                          _PickerRow(
                            title: '使用引擎默认模型',
                            subtitle: '由后端按默认策略选择',
                            selected: widget.selectedId.isEmpty,
                            onTap: () => Navigator.of(context).pop(''),
                          ),
                        for (var i = 0; i < filtered.length; i++) ...[
                          if (widget.includeDefaultOption || i > 0)
                            Divider(
                              height: 0.6,
                              thickness: 0.6,
                              indent: 14,
                              color: MobileTheme.border,
                            ),
                          _PickerRow(
                            title: filtered[i].label,
                            subtitle: filtered[i].id != filtered[i].label
                                ? filtered[i].id
                                : null,
                            selected: widget.selectedId == filtered[i].id,
                            onTap: () =>
                                Navigator.of(context).pop(filtered[i].id),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (filtered.isEmpty && q.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 18),
                      child: Center(
                        child: Text(
                          '没有匹配「$q」的模型',
                          style: TextStyle(
                            fontSize: 13,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? MobileTheme.accent : MobileTheme.text,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 1.5),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: MobileTheme.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (selected)
              Icon(
                Icons.check_rounded,
                size: 19,
                color: MobileTheme.accent,
              ),
          ],
        ),
      ),
    );
  }
}
