import 'dart:async';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/settings/settings_tile.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

class SettingsRadiosTile<T> extends StatefulWidget {
  const SettingsRadiosTile({
    super.key,
    this.icon,
    required this.title,
    this.buildSubtitle,
    required this.itemNameValue,
    this.disabledValues = const <Never>{},
    required this.applyValue,
    required this.buildGroupValue,
    this.trailing = const Icon(Icons.chevron_right),
    this.isCard = false,
    this.enabled = true,
  });
  final Widget? icon;
  final String title;
  final String Function()? buildSubtitle;
  final FutureOr<void> Function(T value) applyValue;
  final Map<String, T> itemNameValue;
  final Set<T> disabledValues;
  final T Function() buildGroupValue;
  final Widget trailing;
  final bool isCard, enabled;
  @override
  State<SettingsRadiosTile<T>> createState() => _SettingsRadiosTileState<T>();
}

class _SettingsRadiosTileState<T> extends State<SettingsRadiosTile<T>> {
  bool _saving = false, _choosing = false, _failed = false;
  // Legacy or platform-specific persisted values may no longer be listed.
  // Show an unset selection instead of asserting or rewriting the setting.
  List<MapEntry<String, T>> get _items {
    final seen = <T>{};
    return widget.itemNameValue.entries
        .where((e) => seen.add(e.value))
        .toList();
  }

  Future<void> _apply(T value) async {
    if (_saving ||
        !widget.enabled ||
        !widget.itemNameValue.containsValue(value) ||
        widget.disabledValues.contains(value) ||
        value == widget.buildGroupValue()) {
      return;
    }
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.applyValue(value);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _choose() async {
    if (_saving || _choosing || !widget.enabled || _items.isEmpty) return;
    _choosing = true;
    try {
      final selected = await showDialog<T>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(widget.title),
          scrollable: true,
          content: RadioGroup<T>(
            groupValue: widget.buildGroupValue(),
            onChanged: (value) => Navigator.of(context).pop(value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in _items)
                  RadioListTile<T>(
                    title: Text(item.key),
                    value: item.value,
                    enabled: !widget.disabledValues.contains(item.value),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('common.cancel'.i18n),
            ),
          ],
        ),
      );
      if (mounted && selected != null) await _apply(selected);
    } finally {
      _choosing = false;
    }
  }

  String _subtitle({bool showSelection = true}) {
    final current = _items
        .where((e) => e.value == widget.buildGroupValue())
        .firstOrNull
        ?.key;
    return [
      if (widget.buildSubtitle != null) widget.buildSubtitle!(),
      if (current == null)
        'settings.choice-unavailable'.i18n
      else if (showSelection)
        current,
      if (_failed) 'settings.save-failed'.i18n,
    ].where((s) => s.isNotEmpty).join('\n');
  }

  Widget _buildAndroid(BuildContext context) => SettingsTile(
    isCard: widget.isCard,
    icon: widget.icon,
    title: widget.title,
    buildSubtitle: _subtitle,
    compactTrailing: true,
    trailing: _saving
        ? const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : widget.trailing,
    onTap: widget.enabled && !_saving && _items.isNotEmpty ? _choose : null,
  );

  Widget _buildDesktop(BuildContext context) {
    final items = _items, current = widget.buildGroupValue();
    final value = items.any((e) => e.value == current) ? current : null;
    return SettingsTile(
      isCard: widget.isCard,
      icon: widget.icon,
      title: widget.title,
      buildSubtitle: () => _subtitle(showSelection: false),
      trailing: _saving
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: fluent.ComboBox<T>(
                isExpanded: true,
                icon: const Icon(Icons.expand_more_rounded, size: 18),
                items: [
                  for (final item in items)
                    fluent.ComboBoxItem<T>(
                      value: item.value,
                      enabled: !widget.disabledValues.contains(item.value),
                      child: Tooltip(
                        message: item.key,
                        child: Text(
                          item.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
                value: value,
                onChanged: !widget.enabled || items.isEmpty
                    ? null
                    : (v) {
                        if (v != null) _apply(v);
                      },
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) => PlatformBuildWidget(
    androidBuilder: _buildAndroid,
    desktopBuilder: _buildDesktop,
  );
}
