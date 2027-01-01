import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

class FontFamilyField extends StatelessWidget {
  const FontFamilyField({
    super.key,
    required this.value,
    required this.fontFamilies,
    required this.onChanged,
    this.emptyLabel = '系统默认（微软雅黑 UI）',
  });

  final String? value;
  final List<String> fontFamilies;
  final ValueChanged<String?> onChanged;
  final String emptyLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _open(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: theme.dividerColor),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                value ?? emptyLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontFamily: value,
                  fontFamilyFallback: AppTheme.cjkFontFamilyFallback,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.unfold_more_rounded, size: 18, color: theme.hintColor),
          ],
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    final picked = await showDialog<String?>(
      context: context,
      builder: (_) => FontFamilyPickerDialog(
        value: value,
        fontFamilies: fontFamilies,
        emptyLabel: emptyLabel,
      ),
    );
    if (picked == FontFamilyPickerDialog.kCancel) return;
    onChanged(picked);
  }
}

class FontFamilyPickerDialog extends StatefulWidget {
  const FontFamilyPickerDialog({
    super.key,
    required this.value,
    required this.fontFamilies,
    required this.emptyLabel,
  });

  final String? value;
  final List<String> fontFamilies;
  final String emptyLabel;

  static const String kCancel = '\u0000cancel';

  @override
  State<FontFamilyPickerDialog> createState() => _FontFamilyPickerDialogState();
}

class _FontFamilyPickerDialogState extends State<FontFamilyPickerDialog> {
  final TextEditingController _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> get _filtered {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return widget.fontFamilies;
    return widget.fontFamilies
        .where((f) => f.toLowerCase().contains(q))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _search.text.trim();
    final filtered = _filtered;
    final showDefault = query.isEmpty ||
        widget.emptyLabel.toLowerCase().contains(query.toLowerCase());
    final maxH = (MediaQuery.sizeOf(context).height - 100).clamp(320.0, 540.0);

    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 440, maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '选择界面字体',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _search,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: '搜索系统字体（如 微软雅黑 / Segoe / Consolas）',
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除',
                              icon: const Icon(Icons.close_rounded, size: 18),
                              onPressed: _search.clear,
                            ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: (filtered.isEmpty && !showDefault)
                  ? Center(
                      child: Text(
                        '没有匹配的字体',
                        style: TextStyle(fontSize: 13, color: theme.hintColor),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: filtered.length + (showDefault ? 1 : 0),
                      itemBuilder: (ctx, idx) {
                        if (showDefault && idx == 0) {
                          return _FontOptionRow(
                            label: widget.emptyLabel,
                            fontFamily: null,
                            selected: widget.value == null,
                            onTap: () => Navigator.pop(ctx, null),
                          );
                        }
                        final family = filtered[showDefault ? idx - 1 : idx];
                        return _FontOptionRow(
                          label: family,
                          fontFamily: family,
                          selected: widget.value == family,
                          onTap: () => Navigator.pop(ctx, family),
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      query.isEmpty
                          ? '共 ${widget.fontFamilies.length} 个系统字体'
                          : '匹配 ${filtered.length} 个',
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(context, FontFamilyPickerDialog.kCancel),
                    child: const Text('取消'),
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

class _FontOptionRow extends StatelessWidget {
  const _FontOptionRow({
    required this.label,
    required this.fontFamily,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String? fontFamily;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        color: selected ? AppTheme.seedColor.withValues(alpha: 0.14) : Colors.transparent,
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontFamily: fontFamily,
                  fontFamilyFallback: AppTheme.cjkFontFamilyFallback,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  color: selected ? AppTheme.seedColor : null,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Aa 123 中文',
              style: TextStyle(
                fontSize: 12,
                fontFamily: fontFamily,
                fontFamilyFallback: AppTheme.cjkFontFamilyFallback,
                color: selected ? AppTheme.seedColor : theme.hintColor,
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 8),
              const Icon(Icons.check_rounded, size: 18, color: AppTheme.seedColor),
            ],
          ],
        ),
      ),
    );
  }
}
