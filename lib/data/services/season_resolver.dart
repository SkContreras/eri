import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';

/// Distinguish release title, season and split cour. A suffix is evidence,
/// never a reason to merge unrelated works or discard the original name.
class SeasonTitle {
  const SeasonTitle(this.base, {this.season, this.part, this.special = false});
  final String base;
  final int? season, part;
  final bool special;

  static final _special = RegExp(
    r'\b(?:specials?|especial(?:es)?|ova|oad|extras?|movies?|pel[ií]culas?|recap|spin[- ]?off|remake)\b',
    caseSensitive: false);
  static final _part = RegExp(r'(?:[\s:–—-]+|^)(?:part(?:e)?|cour)\s*(\d{1,2})\s*$', caseSensitive: false);
  static final _season = RegExp(
    r'(?:[\s:–—-]+|^)(?:(?:season|temporada|s)\s*(\d{1,3})|(\d{1,3})(?:st|nd|rd|th|ª|º)?\s*(?:season|temporada))\s*$',
    caseSensitive: false);
  static final _roman = RegExp(r'\s+(II|III|IV|V|VI|VII|VIII|IX|X)$');
  static final _separator = RegExp(r'[\s:–—-]+$');

  static SeasonTitle parse(String title, {bool allowRoman = false}) {
    var base = title.trim();
    final special = _special.hasMatch(base);
    int? part, season;
    final p = _part.firstMatch(base);
    if (p != null) {
      part = int.tryParse(p.group(1)!);
      base = base.substring(0, p.start).replaceFirst(_separator, '').trim();
    }
    final s = _season.firstMatch(base);
    if (s != null) {
      season = int.tryParse(s.group(1) ?? s.group(2)!);
      base = base.substring(0, s.start).replaceFirst(_separator, '').trim();
    } else if (allowRoman) {
      final r = _roman.firstMatch(base);
      if (r != null) {
        season = const {'II':2,'III':3,'IV':4,'V':5,'VI':6,'VII':7,'VIII':8,'IX':9,'X':10}[r.group(1)];
        base = base.substring(0, r.start).trim();
      }
    }
    return SeasonTitle(base, season: season, part: part, special: special);
  }

  static String key(String title) => title.trim().toLowerCase()
      .replaceAll(RegExp(r'[\s\p{P}]+', unicode: true), '');
  static bool matches(String title, Iterable<String> aliases) {
    final parsed = parse(title, allowRoman: true);
    final base = key(parsed.base);
    return !parsed.special && base.isNotEmpty &&
      aliases.any((alias) => key(alias) == base || key(alias) == key(title));
  }
}

/// A view over a real extension group. Never rewrite the original playlist or
/// group index: playback and legacy progress must still use their source keys.
/// Null artworkOffset means the season may be known, but its episode mapping
/// is not (for example a second cour whose local numbering restarts at one).
class SeasonSlice {
  SeasonSlice({required this.group, required Iterable<int> indices,
    this.season, this.part, this.artworkOffset})
      : indices = List.unmodifiable(indices);
  final int group;
  final List<int> indices;
  final int? season, part, artworkOffset;

  int? episodeNumber(ExtensionEpisode episode) {
    final number = SeasonResolver.number(episode);
    final offset = artworkOffset;
    if (number == null || offset == null || number <= offset) return null;
    return number - offset;
  }
}

/// Deterministic season projection. Unknown and incomplete groups remain
/// playable exactly as before. In particular, identical episode counts in
/// multiple seasons are not evidence of an equivalence.
abstract final class SeasonResolver {
  static int? number(ExtensionEpisode episode) {
    final explicit = episode.episodeNumber;
    if (explicit != null && explicit > 0) return explicit;
    final match = RegExp(r'^(?:(?:episodio|episode|ep\.?|cap[ií]tulo|cap\.?)\s*)?(\d{1,5})$',
      caseSensitive: false).firstMatch(episode.name.trim());
    final n = int.tryParse(match?.group(1) ?? '');
    return n != null && n > 0 ? n : null;
  }

  static List<String> aliases(TMDBDetail? tmdb) => tmdb == null ? const [] :
      [tmdb.title, tmdb.originalTitle].where((title) => title.trim().isNotEmpty).toSet().toList();

  static List<SeasonSlice> resolve(ExtensionDetail detail, TMDBDetail? tmdb,
      {Iterable<String> extraAliases = const [],
       ({int season,int firstEpisode,int count})? officialPlacement}) {
    final groups = detail.episodes ?? const <ExtensionEpisodeGroup>[];
    final seasons = tmdb?.mediaType == 'tv' ?
      tmdb!.seasonNumbers.where((n) => n > 0).toSet().toList() : <int>[];
    seasons.sort();
    final counts = tmdb?.seasonEpisodeCounts ?? const <int,int>{};
    final title = SeasonTitle.parse(detail.title, allowRoman: true);
    final seriesMatches = tmdb?.mediaType == 'tv' &&
      (SeasonTitle.matches(detail.title, aliases(tmdb)) ||
       extraAliases.any((a)=>SeasonTitle.key(a)==SeasonTitle.key(detail.title)));
    final completeCounts = seasons.isNotEmpty && seasons.every((n) => (counts[n] ?? 0) > 0);
    final offsets = <int,int>{};
    var total = 0;
    if (completeCounts) {
      for (final s in seasons) {
        offsets[s] = total;
        total += counts[s]!;
      }
    }

    final result = <SeasonSlice>[];
    for (var g = 0; g < groups.length; g++) {
      final group = groups[g];
      final indices = List<int>.generate(group.urls.length, (i) => i);
      final label = SeasonTitle.parse(group.title);
      final values = group.urls.map(number).toList();
      final numbers = values.whereType<int>().toSet();
      final unique = numbers.length == indices.length && numbers.isNotEmpty;
      bool covers(int start, int count) =>
          unique && numbers.length == count &&
          numbers.every((n) => n >= start && n < start + count);

      final named = group.seasonNumber ?? label.season;
      final part = label.part ?? (title.season == null || named == null || named == title.season ? title.part : null);
      final conflict = (group.seasonNumber != null && label.season != null &&
          group.seasonNumber != label.season) ||
          (named != null && title.season != null && named != title.season);
      final explicit = named ?? title.season;

      void add({int? season, int? offset, int? part, Iterable<int>? only}) {
        result.add(SeasonSlice(group:g, indices:only ?? indices,
          season:season, part:part, artworkOffset:offset));
      }
      if (label.special || title.special || conflict) {
        add(); continue;
      }
      final official=officialPlacement;
      if (official!=null && seriesMatches && seasons.contains(official.season) &&
          (explicit==null||explicit==official.season) && covers(1,official.count)) {
        add(season:official.season,offset:1-official.firstEpisode,part:part);continue;
      }
      if (explicit != null) {
        // Preserve explicit season labels even without TMDB credentials.
        final size = counts[explicit];
        int? offset;
        if (seriesMatches && seasons.contains(explicit) && unique && (part ?? 1) == 1) {
          if (size == null) {
            // Legacy cached metadata: only an ordinary local 1..N list.
            if (covers(1, numbers.length)) offset = 0;
          } else {
            final absolute = offsets[explicit];
            final relativeFits = numbers.every((n) => n <= size);
            final absoluteFits = absolute != null &&
                numbers.every((n) => n > absolute && n <= absolute + size);
            if (relativeFits && (!absoluteFits || numbers.contains(1) || absolute == 0)) {
              offset = 0;
            } else if (absoluteFits && !relativeFits) {
              offset = absolute;
            } else if (absoluteFits && absolute != null && covers(absolute + 1, size)) {
              offset = absolute;
            }
          }
        }
        add(season:explicit, offset:offset, part:part); continue;
      }
      if (!seriesMatches || part != null || !unique) {
        // The single-season legacy fallback is safe only for a matching title.
        add(part:part); continue;
      }
      if (completeCounts && seasons.length > 1 && covers(1, total)) {
        // Absolute numbering for a complete, gap-free series: preserve raw
        // indices while projecting each interval into its canonical season.
        for (final season in seasons) {
          final start = offsets[season]!;
          final count = counts[season]!;
          add(season:season, offset:start,
            only:indices.where((i) => values[i]! > start && values[i]! <= start + count));
        }
        continue;
      }
      final matching = seasons.where((s) =>
          counts[s] != null && covers(1, counts[s]!)).toList();
      if (matching.length == 1) {
        add(season:matching.single, offset:0); continue;
      }
      if (seasons.length == 1 && covers(1, numbers.length) &&
          (counts[seasons.single] == null || numbers.length <= counts[seasons.single]!)) {
        add(season:seasons.single, offset:0); continue;
      }
      add();
    }
    return List.unmodifiable(result);
  }
}
