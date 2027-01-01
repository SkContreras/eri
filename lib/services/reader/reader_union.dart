import 'dart:async';
import 'dart:convert';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'reader_languages.dart';

typedef ReaderHit = ({Extension source, ExtensionListItem item});
typedef ReadingEdition = ({
  ReaderHit hit,
  ExtensionDetail detail,
  int group,
  List<ExtensionEpisode> rows,
});

double? chapterNumber(ExtensionEpisode ep) {
  final match = RegExp(
    r'^(?:cap(?:[ií]tulo)?\.?|chapter|ch\.?|episodio|episode)?\s*#?(\d+(?:[.,]\d+)?)(?:\s|:|$)',
    caseSensitive: false,
  ).firstMatch(ep.name.trim());
  return match == null
      ? ep.episodeNumber?.toDouble()
      : double.tryParse(match[1]!.replaceAll(',', '.'));
}

String baseLanguage(String value) {
  final code = languageCode(value).split('-').first;
  return const {
        'español': 'es',
        'español latino': 'es',
        'spanish': 'es',
        'english': 'en',
        'inglés': 'en',
      }[code] ??
      code;
}

class ReaderPlan {
  ReaderPlan(this.primary, this.chapters);
  Future<List<ReadingEdition>>? pending;
  final ReadingEdition primary;
  final List<ExtensionEpisode> chapters;
  static final owners = Expando<Extension>('reader source');
  static ExtensionService resolve(
    ExtensionEpisode ep,
    ExtensionService original,
  ) {
    final owner = owners[ep];
    if (owner == null) return original;
    final runtime = ExtensionUtils.runtimes[owner.package];
    if (runtime == null ||
        !identical(runtime.extension, owner) ||
        !SearchSourceAccess.canOpen(owner.package, requireAvailable: true)) {
      throw StateError('La fuente ${owner.name} ya no está disponible');
    }
    return runtime;
  }

  ExtensionDetail apply() {
    final old = primary.detail.episodes![primary.group];
    final copy = ExtensionDetail.fromJson(
      jsonDecode(jsonEncode(primary.detail)) as Map<String, dynamic>,
    );
    copy.episodes![primary.group] = ExtensionEpisodeGroup(
      title: old.title,
      edition: old.edition,
      urls: chapters,
    );
    return copy;
  }
}

ReaderPlan? combineEditions(List<ReadingEdition> editions, String language) {
  final candidates = editions
      .where(
        (e) =>
            e.rows.isNotEmpty &&
            e.detail.episodes![e.group].edition != 'reader-web',
      )
      .toList();
  if (candidates.isEmpty) return null;
  String lang(ReadingEdition e) {
    final g = e.detail.episodes![e.group];
    return baseLanguage(languageGroup(g) ? g.title : e.hit.source.lang);
  }

  int score(ReadingEdition e) {
    final ns = e.rows.map(chapterNumber).whereType<double>().toSet();
    return (lang(e) == baseLanguage(language) ? 10000000 : 0) +
        (ns.contains(1) ? 1000000 : 0) +
        (ns.isEmpty ? e.rows.length : ns.length);
  }

  candidates.sort((a, b) {
    final d = score(b).compareTo(score(a));
    return d != 0 ? d : a.hit.source.package.compareTo(b.hit.source.package);
  });
  final first = candidates.first;
  final merged = <double, ExtensionEpisode>{};
  final extras = <ExtensionEpisode>[];
  for (final e in candidates) {
    if (lang(e) != lang(first)) continue;
    // Volumes, single pages and unrelated specials do not share chapter numbering.
    if (!identical(e.rows, first.rows) &&
        !e.rows.any((row) => chapterNumber(row) != null))
      continue;
    for (final row in e.rows) {
      final n = chapterNumber(row);
      if (n == null) {
        if (identical(e.rows, first.rows)) extras.add(row);
        continue;
      }
      if (merged.containsKey(n)) continue;
      final numText = n == n.truncate() ? n.toInt().toString() : n.toString();
      final ep = ExtensionEpisode(
        name: 'Capítulo $numText',
        url: row.url,
        title: row.title,
        thumbnail: row.thumbnail,
        episodeNumber: n == n.truncate() && n > 0 ? n.toInt() : null,
      );
      ReaderPlan.owners[ep] = e.hit.source;
      merged[n] = ep;
    }
    if (merged.isEmpty) break;
  }
  final keys = merged.keys.toList()..sort();
  return ReaderPlan(first, [for (final n in keys) merged[n]!, ...extras]);
}

Future<ReaderPlan?> inspectEditions(
  List<ReaderHit> hits,
  String language,
  bool Function(Extension) live, {
  int? workId,
  void Function(ReadingEdition)? ready,
}) async {
  final choices = <ReadingEdition>[];
  await Future.wait(
    hits.map((hit) async {
      try {
        if (!live(hit.source)) return;
        final runtime = ExtensionUtils.runtimes[hit.source.package]!;
        final detail = await runtime
            .detail(hit.item.url)
            .timeout(const Duration(seconds: 8));
        if (!live(hit.source) ||
            workId != null &&
                detail.anilistId != null &&
                detail.anilistId != workId)
          return;
        final groups = detail.episodes ?? [];
        await Future.wait(
          List.generate(groups.length, (i) async {
            final g = groups[i];
            var rows = g.urls;
            if (rows.isEmpty &&
                g.edition == 'reader-language' &&
                baseLanguage(g.title) == baseLanguage(language)) {
              try {
                rows = await runtime
                    .readerChapters(hit.item.url, g.title)
                    .timeout(const Duration(seconds: 7));
              } catch (_) {
                return;
              }
            }
            if (rows.isNotEmpty && live(hit.source)) {
              final e = (hit: hit, detail: detail, group: i, rows: rows);
              choices.add(e);
              ready?.call(e);
            }
          }),
        );
      } catch (_) {}
    }),
  );
  choices.removeWhere((e) => !live(e.hit.source));
  return combineEditions(choices, language);
}

/// Search and chapter extraction overlap. A preferred edition starting at
/// chapter one gets a short comparison window, independent of slow providers.
class ReadingRace {
  ReadingRace(this.language, {this.grace = const Duration(milliseconds: 280)});
  final String language;
  final Duration grace;
  final editions = <ReadingEdition>[];
  final _open = Completer<void>();
  Timer? _timer;
  bool _done = false;
  void add(ReadingEdition e) {
    if (_done || e.rows.isEmpty) return;
    final g = e.detail.episodes![e.group];
    if (g.edition == 'reader-web') return;
    editions.add(e);
    final lang = languageGroup(g) ? g.title : e.hit.source.lang;
    if (baseLanguage(lang) != baseLanguage(language)) return;
    final starts = e.rows.any((r) => chapterNumber(r) == 1);
    if (starts || _timer == null) {
      if (starts && !_fast) {
        _timer?.cancel();
        _timer = null;
        _fast = true;
      }
      _timer ??= Timer(
        starts ? grace : const Duration(milliseconds: 1150),
        _finish,
      );
    }
  }

  bool _fast = false;
  void _finish() {
    if (_open.isCompleted) return;
    _timer?.cancel();
    _open.complete();
  }

  Future<ReaderPlan?> run(
    Future<void> all,
    bool Function(Extension) live,
  ) async {
    final end = all
        .timeout(const Duration(seconds: 14), onTimeout: () {})
        .whenComplete(() {
          _done = true;
          _finish();
        });
    await _open.future.timeout(const Duration(seconds: 7), onTimeout: _finish);
    final plan = combineEditions(
      editions.where((e) => live(e.hit.source)).toList(),
      language,
    );
    if (plan != null && !_done)
      plan.pending = end.then((_) => editions.toList());
    return plan;
  }
}
