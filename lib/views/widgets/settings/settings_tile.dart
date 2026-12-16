import 'dart:async';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/utils/i18n.dart';

class SettingsTile extends StatefulWidget {
  const SettingsTile({
    super.key,
    this.icon,
    required this.title,
    this.trailing,
    this.buildSubtitle,
    this.onTap,
    this.isCard = false,
    this.compactTrailing = false,
  });
  final Widget? icon;
  final String title;
  final String Function()? buildSubtitle;
  final FutureOr<void> Function()? onTap;
  final Widget? trailing;
  final bool isCard, compactTrailing;

  @override
  State<SettingsTile> createState() => _SettingsTileState();
}

class _SettingsTileState extends State<SettingsTile> {
  bool _busy = false, _failed = false;
  Future<void> _tap() async {
    if (_busy || widget.onTap == null) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await widget.onTap!();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? get _subtitle {
    final original = widget.buildSubtitle?.call();
    if (!_failed) return original == null || original.isEmpty ? null : original;
    return [
      if (original != null && original.isNotEmpty) original,
      'settings.action-failed'.i18n,
    ].join('\n');
  }

  Widget? get _trailing => _busy
      ? const SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      : widget.trailing ??
            (widget.onTap == null
                ? null
                : const Icon(Icons.chevron_right, size: 20));
  Widget _buildAndroid(BuildContext context) =>
      _responsive(context, desktop: false);
  Widget _buildDesktop(BuildContext context) =>
      _responsive(context, desktop: true);

  Widget _responsive(BuildContext context, {required bool desktop}) {
    final subtitle = _subtitle;
    final description = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.title,
          softWrap: true,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle,
            softWrap: true,
            style: TextStyle(
              fontSize: 13,
              height: 1.42,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    Widget content = LayoutBuilder(
      builder: (context, constraints) {
        final trailing = _trailing;
        // Keep controls inside the available width, including nested expanders.
        // At narrow widths use a second line rather than hiding consent text.
        final compact = widget.compactTrailing || trailing is Icon;
        final stacked =
            constraints.maxWidth < (compact ? 240 : 420) ||
            MediaQuery.textScalerOf(context).scale(14) > 19;
        final label = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.icon != null) ...[
              widget.icon!,
              const SizedBox(width: 12),
            ],
            Expanded(child: description),
          ],
        );
        if (trailing == null) return label;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              label,
              const SizedBox(height: 10),
              Align(alignment: AlignmentDirectional.centerEnd, child: trailing),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: label),
            const SizedBox(width: 16),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * (compact ? .32 : .44),
              ),
              child: trailing,
            ),
          ],
        );
      },
    );

    if (widget.onTap != null) {
      content = Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: _busy ? null : _tap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
            child: content,
          ),
        ),
      );
    }

    if (widget.isCard) {
      return desktop
          ? fluent.Card(child: content)
          : Card(
              child: Padding(padding: const EdgeInsets.all(12), child: content),
            );
    }
    return Padding(
      padding: EdgeInsets.symmetric(vertical: widget.onTap != null ? 2 : 10),
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
