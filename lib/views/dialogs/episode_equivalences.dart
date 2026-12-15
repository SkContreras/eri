import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/models/tmdb.dart';

class EpisodeEquivalences extends StatefulWidget {
  const EpisodeEquivalences({
    super.key,
    required this.graph,
    required this.tmdb,
    required this.initial,
    required this.save,
  });
  final OfficialAnimeStructure graph;
  final TMDBDetail tmdb;
  final List<OfficialEpisodeEquivalence> initial;
  final Future<bool> Function(List<OfficialEpisodeEquivalence>) save;

  @override
  State<EpisodeEquivalences> createState() => _EpisodeEquivalencesState();
}

class _EpisodeEquivalencesState extends State<EpisodeEquivalences> {
  late final _rows = {for (final e in widget.initial) e.anilistId: e};
  bool _saving = false, _failed = false;
  String _t(String es, String en) =>
      Localizations.localeOf(context).languageCode == 'es' ? es : en;
  void _change(OfficialInstallment release, int? season, [int first = 1]) {
    setState(() {
      _failed = false;
      if (season == null) {
        _rows.remove(release.id);
        return;
      }
      _rows[release.id] = OfficialEpisodeEquivalence(
        anilistId: release.id,
        tmdbId: widget.tmdb.id,
        season: season,
        firstEpisode: first,
        count: release.count!,
      );
    });
  }

  Widget _release(OfficialInstallment release) {
    final entry = _rows[release.id], count = release.count;
    final seasons =
        widget.tmdb.seasonNumbers
            .where(
              (n) =>
                  n > 0 &&
                  count != null &&
                  count > 0 &&
                  (widget.tmdb.seasonEpisodeCounts[n] ?? 0) >= count,
            )
            .toSet()
            .toList()
          ..sort();
    final max = entry == null
        ? 0
        : (widget.tmdb.seasonEpisodeCounts[entry.season] ?? 0) -
              entry.count +
              1;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(release.title, style: Theme.of(context).textTheme.titleSmall),
          if (seasons.isEmpty)
            Text(
              _t(
                'Falta un conteo compatible de episodios.',
                'No matching episode count.',
              ),
            )
          else ...[
            DropdownButton<int>(
              key: ValueKey('season-${release.id}'),
              isExpanded: true,
              value: entry?.season ?? 0,
              items: [
                DropdownMenuItem(
                  value: 0,
                  child: Text(_t('Automática', 'Automatic')),
                ),
                for (final s in seasons)
                  DropdownMenuItem(
                    value: s,
                    child: Text(
                      '${_t("Temporada", "Season")} $s · ${widget.tmdb.seasonEpisodeCounts[s]} ep.',
                    ),
                  ),
              ],
              onChanged: (v) => _change(release, v == 0 ? null : v),
            ),
            if (entry != null)
              DropdownButton<int>(
                key: ValueKey('range-${release.id}'),
                isExpanded: true,
                value: entry.firstEpisode,
                menuMaxHeight: 280,
                items: [
                  for (int start = 1; start <= max; start++)
                    DropdownMenuItem(
                      value: start,
                      child: Text(
                        '${_t("Episodios", "Episodes")} $start – ${start + entry.count - 1}',
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) _change(release, entry.season, v);
                },
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final ok = await widget.save(_rows.values.toList());
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop(true);
        return;
      }
    } catch (_) {}
    if (mounted)
      setState(() {
        _saving = false;
        _failed = true;
      });
  }

  @override
  Widget build(BuildContext context) {
    final valid = UnifiedCatalogStore.validEquivalences(
      widget.graph,
      widget.tmdb,
      _rows.values.toList(),
    );
    return AlertDialog(
      title: Text(_t('Equivalencias de episodios', 'Episode mappings')),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: AbsorbPointer(
            absorbing: _saving,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.tmdb.title),
                Text(
                  _t(
                    'Elige la temporada de TMDB y el rango que corresponde a cada entrega de AniList.',
                    'Select the TMDB season and range for each AniList release.',
                  ),
                ),
                for (final r in widget.graph.releases) _release(r),
                if (!valid || _failed)
                  Text(
                    _failed
                        ? _t('No se pudo guardar.', 'Could not save.')
                        : _t(
                            'Revisa los rangos. Hay episodios superpuestos o fuera de la temporada.',
                            'Check for overlapping or out-of-season episodes.',
                          ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => setState(_rows.clear),
          child: Text(_t('Restablecer', 'Reset')),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(_t('Cancelar', 'Cancel')),
        ),
        FilledButton(
          onPressed: _saving || !valid ? null : _submit,
          child: Text(_t('Guardar', 'Save')),
        ),
      ],
    );
  }
}
