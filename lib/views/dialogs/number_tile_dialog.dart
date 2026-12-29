import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';

class NumberTileDialog extends StatelessWidget {
  const NumberTileDialog({
    super.key,
    required this.title,
    required this.value,
    required this.onChange,
    required this.onClear,
    this.max,
    this.min,
    this.integerOnly = false,
  });

  final String title;
  final num? value, min, max;
  final bool integerOnly;
  final ValueChanged<double> onChange;
  final VoidCallback onClear;

  double? _parse(String text) {
    final number = double.tryParse(text.trim().replaceAll(',', '.'));
    if (number == null || !number.isFinite) return null;
    if (integerOnly && number != number.truncateToDouble()) return null;
    if (min != null && number < min!) return min!.toDouble();
    if (max != null && number > max!) return max!.toDouble();
    return number;
  }

  Future<void> _edit(BuildContext context) async {
    final initial = value?.toString() ?? '';
    var number = _parse(initial);
    // Closing the sheet cancels the draft. Only Clear returns a null value.
    final result = await showModalBottomSheet<({double? value})>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, update) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            20 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 20),
              TextFormField(
                initialValue: initial,
                autofocus: true,
                keyboardType: TextInputType.numberWithOptions(
                  decimal: !integerOnly,
                ),
                decoration: InputDecoration(
                  labelText: title,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (text) {
                  final parsed = _parse(text);
                  final changed = (parsed == null) != (number == null);
                  number = parsed;
                  if (changed) update(() {});
                },
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(sheet).pop((value: null)),
                    child: Text('common.clear'.i18n),
                  ),
                  FilledButton(
                    onPressed: number == null
                        ? null
                        : () => Navigator.of(sheet).pop((value: number)),
                    child: Text('common.confirm'.i18n),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || result == null) return;
    final saved = result.value;
    if (saved == null) {
      onClear();
    } else {
      onChange(saved);
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => _edit(context),
    child: ColoredBox(
      color: Theme.of(context).cardColor,
      child: Center(
        child: Text(
          value == null || value == min
              ? title
              : max == null
              ? '$value'
              : '$value/$max',
        ),
      ),
    ),
  );
}
