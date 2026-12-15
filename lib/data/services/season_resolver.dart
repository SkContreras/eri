import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/data/services/episode_ordinal.dart';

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
    r'(?:[\s:–—-]+|^)(?:(?:season|temporada|s)\s*(\d{1,3})|(\d{1,3})(?:st|nd|rd|th|ª|º|ra|da|ta|a)?\s*(?:season|temporada))\s*$',
    caseSensitive: false);
  static final _roman = RegExp(r'\s+(II|III|IV|V|VI|VII|VIII|IX|X|XI|XII|XIII|XIV|XV|XVI|XVII|XVIII|XIX|XX)$');
  static final _separator = RegExp(r'[\s:–—-]+$');

  static SeasonTitle parse(String title, {bool allowRoman = false}) {
    var base = AnimeTitleEvidence.clean(title);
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
        season = AnimeTitleEvidence.romans.indexOf(r.group(1)!);
        base = base.substring(0, r.start).trim();
      }
    }
    return SeasonTitle(base, season: season, part: part, special: special);
  }

  static String key(String title) => AnimeTitleEvidence.clean(title).replaceAll('×','x').toLowerCase()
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
  static int? number(ExtensionEpisode episode)=>EpisodeOrdinal.read(episode)?.regularNumber;

  /// Restarted numbering is safe only for complementary, explicitly ordered
  /// parts, in the same audio/edition, with a complete unique set of URLs.
  static Map<int,int> courOffsets(ExtensionDetail detail,int total,{int? season}){
    final groups=detail.episodes;
    if(groups==null||groups.length<2||total<=0||total>2000)return const {};
    final byPart=<int,({int group,int length})>{};
    final urls=<String>{};
    final families=<(String,String?,String?,int?)>{};
    for(var i=0;i<groups.length;i++){
      final group=groups[i],label=SeasonTitle.parse(group.title);
      final part=label.part;
      if(part==null)continue;
      final named=group.seasonNumber??label.season;
      if(part<=0||label.special||byPart.containsKey(part)||named==0||
         named!=null&&season!=null&&season!=named||
         group.seasonNumber!=null&&label.season!=null&&label.season!=group.seasonNumber)return const {};
      families.add((SeasonTitle.key(label.base),group.audioLabel,group.edition,named));
      final numbers=<int>{};
      for(final ep in group.urls){
        final ordinal=EpisodeOrdinal.read(ep);
        if(ordinal==null)return const {};
        if(!ordinal.regular)continue;
        if(ep.url.trim().isEmpty||!urls.add(ep.url.trim())||!numbers.add(ordinal.key))return const {};
      }
      if(numbers.isEmpty||numbers.any((n)=>n>numbers.length))return const {};
      byPart[part]=(group:i,length:numbers.length);
    }
    if(byPart.length<2||families.length!=1||urls.length!=total)return const {};
    final offsets=<int,int>{};
    var offset=0;
    for(int i=1;i<=byPart.length;i++){
      final part=byPart[i];
      if(part==null)return const {};
      offsets[part.group]=offset;
      offset+=part.length;
    }
    return offsets;
  }

  static List<String> aliases(TMDBDetail? tmdb) => tmdb == null ? const [] :
      [tmdb.title, tmdb.originalTitle,...tmdb.alternativeTitles]
        .where((title) => title.trim().isNotEmpty).toSet().toList();

  static List<SeasonSlice> resolve(ExtensionDetail detail, TMDBDetail? tmdb,
      {Iterable<String> extraAliases = const [],bool regularOnly=false,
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

    final onlySeason=officialPlacement?.season??title.season??(seasons.length==1?seasons.first:null);
    final totalForParts=officialPlacement?.count??counts[onlySeason];
    final parts=seriesMatches&&onlySeason!=null&&totalForParts!=null&&title.part==null
      ?courOffsets(detail,totalForParts,season:onlySeason):const <int,int>{};
    final result = <SeasonSlice>[];
    for (var g = 0; g < groups.length; g++) {
      final group = groups[g];
      final allIndices = List<int>.generate(group.urls.length, (i) => i);
      final indices=(regularOnly||group.urls.any((e)=>EpisodeOrdinal.read(e)?.irregular==true))
        ?allIndices.where((i)=>number(group.urls[i])!=null).toList():allIndices;
      final extras=regularOnly?const <int>[]:allIndices.where((i)=>number(group.urls[i])==null).toList();
      if(extras.isNotEmpty&&indices.isNotEmpty&&indices.length!=allIndices.length){
        result.add(SeasonSlice(group:g,indices:extras));
      }
      if(indices.isEmpty&&!regularOnly){
        result.add(SeasonSlice(group:g,indices:allIndices));continue;
      }
      final label = SeasonTitle.parse(group.title);
      final values = group.urls.map(number).toList();
      final numbers = indices.map((i)=>values[i]).whereType<int>().toSet();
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
      if(parts[g] case final offset?){
        add(season:onlySeason,offset:1-(officialPlacement?.firstEpisode??1)-offset,part:part);
        continue;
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
            } else if (absoluteFits && covers(absolute + 1, size)) {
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
