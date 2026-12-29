import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';

class DateTileDialog extends StatelessWidget {
  const DateTileDialog({
    super.key,
    required this.title,
    required this.value,
    required this.onChange,
    required this.onClear,
  });

  final String title;
  final DateTime? value;
  final ValueChanged<DateTime> onChange;
  final VoidCallback onClear;

  Future<void> _pick(BuildContext context) async {
    final first = DateTime(1900);
    final last = DateTime(2100, 12, 31);
    final current = value;
    final selected = await showDatePicker(
      context: context,
      initialDate:
          current == null || current.isBefore(first) || current.isAfter(last)
          ? null
          : current,
      firstDate: first,
      lastDate: last,
      cancelText: 'common.cancel'.i18n,
    );
    if (context.mounted && selected != null) onChange(selected);
  }

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).cardColor,
    child: Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: () => _pick(context),
            child: Center(
              child: Text(value?.toIso8601String().split('T').first ?? title),
            ),
          ),
        ),
        if (value != null)
          IconButton(
            tooltip: 'common.clear'.i18n,
            onPressed: onClear,
            icon: const Icon(Icons.close, size: 18),
          ),
      ],
    ),
  );
}
