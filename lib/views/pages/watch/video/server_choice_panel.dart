import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/server_choices.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';

/// The embedded browser needs inline controls. Native playback uses the same
/// choices inside a dialog. All callbacks receive the original extension key.
class ServerChoicePanel extends StatefulWidget {
  const ServerChoicePanel({super.key, required this.names, required this.current,
      required this.source, this.package, required this.icon, required this.site,
      required this.engines, required this.quality, required this.select});
  final List<String> names;
  final String current, source, site;
  final String? icon, package;
  final EpisodeEngines engines;
  final String Function(String) quality;
  final ValueChanged<String> select;

  @override
  State<ServerChoicePanel> createState() => _ServerChoicePanelState();
}

class _ServerChoicePanelState extends State<ServerChoicePanel> {
  bool saving = false;
  bool failed = false;

  Future<void> pin(String? key) async {
    setState(() { saving = true; failed = false; });
    try {
      await widget.engines.pin(key);
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final favorite = widget.engines.matchFavorite(widget.names);
    final theme = Theme.of(context);
    return SingleChildScrollView(padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SourceIcon(widget.source, widget.icon, size: 22, package: widget.package, webSite: widget.site),
          const SizedBox(width: 10),
          Expanded(child: Text(widget.source, style: theme.textTheme.titleMedium,
              overflow: TextOverflow.ellipsis)),
        ]),
        if (EpisodeEngines.supported)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(
              es ? 'Usar el favorito cuando esté disponible en esta fuente.'
                 : 'Use the favorite when available on this source.',
              style: theme.textTheme.bodySmall)),
        if (failed) Text(es ? 'No se guardó la preferencia.' : 'Could not save preference.'),
        for (final group in ServerChoices.grouped(widget.names).entries) ...[
          Padding(padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Text(group.key.isEmpty ? (es ? 'Servidores' : 'Servers') : group.key,
                style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary))),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final key in group.value)
              InputChip(
                selected: key == widget.current,
                tooltip: widget.quality(key),
                label: Text(ServerChoices.label(key), maxLines: 1, overflow: TextOverflow.ellipsis),
                onPressed: () => widget.select(key),
                deleteIcon: Icon(key == favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 19, color: key == favorite ? Colors.amber : null),
                deleteButtonTooltipMessage: key == favorite
                    ? (es ? 'Quitar favorito' : 'Unpin server')
                    : (es ? 'Marcar como favorito' : 'Pin server'),
                onDeleted: !EpisodeEngines.supported || saving ? null
                    : () => pin(key == favorite ? null : key),
              ),
          ]),
        ],
      ]));
  }
}
