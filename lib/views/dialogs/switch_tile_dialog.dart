import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';

class SwitchTileDialog<T> extends StatefulWidget {
  const SwitchTileDialog({
    super.key,
    required this.title,
    required this.value,
    required this.buildOptions,
    required this.onSelected,
    required this.onClear,
  });
  final String title;
  final T? value;
  final Map<String, T> buildOptions;
  final ValueChanged<T> onSelected;
  final VoidCallback onClear;

  @override
  State<SwitchTileDialog<T>> createState() => _SwitchTileDialogState<T>();
}

class _SwitchTileDialogState<T> extends State<SwitchTileDialog<T>> {
  void _selectOption(BuildContext context, T value) {
    widget.onSelected(value);
    Navigator.pop(context);
  }

  Widget _buildContent() {
    if (widget.value == null) {
      return Text(widget.title);
    }
    return Text(
      widget.buildOptions.keys.firstWhere(
        (key) => widget.buildOptions[key] == widget.value,
        orElse: () => widget.title,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (context) => ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 20),
                child: Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              for (final entry in widget.buildOptions.entries)
                RadioListTile(
                  title: Text(entry.key),
                  value: entry.value,
                  groupValue: widget.value,
                  onChanged: (value) => _selectOption(context, entry.value),
                ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        widget.onClear();
                        Navigator.pop(context);
                      },
                      child: Text("common.clear".i18n),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
      child: Container(
        color: Theme.of(context).cardColor,
        child: Center(child: _buildContent()),
      ),
    );
  }
}
