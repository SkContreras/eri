import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/data/services/episode_ordinal.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/models/official_stream.dart';

typedef OfficialSeasonPlacement = ({int season,int firstEpisode,int count});

/// An AniList release is not necessarily a TV season.
class OfficialInstallment {
  OfficialInstallment({required this.id,required this.title,required List<String> aliases,
    required this.format,required this.count,required this.date,required this.finished,
    required this.prequels,required this.sequels,required this.related,
    this.relationsKnown=true,this.upcoming=false,this.malId,this.airedCount,this.airing=false,this.anidbId,
    this.cover,this.backdrop,this.description,this.durationSeconds,this.streams=const [],
    this.genres=const [],this.studios=const [],this.averageScore})
    :aliases=List.unmodifiable(aliases);
  final int id;
  final int? count,malId, airedCount, anidbId;
  final bool airing;
  int get knownCount=>finished?(count??0):airing?(airedCount??0):0;
  final String title,format;
  final String? date;
  /// Artwork belongs to this release, rather than to the series root.
  final String? cover,backdrop,description;
  final int? durationSeconds,averageScore;
  final List<String> genres,studios;
  final List<OfficialStream> streams;
  final bool finished,relationsKnown,upcoming;
  final List<String> aliases;
  final Set<int> prequels,sequels,related;
  bool get regular=>const {'TV','TV_SHORT','ONA'}.contains(format);
  late final Set<String> bases=Set.unmodifiable(aliases.map((a)=>SeasonTitle.parse(a,allowRoman:true))
    .where((a)=>!a.special&&a.base.isNotEmpty).map((a)=>SeasonTitle.key(a.base)));
  late final _aliasKeys=<String>{
    for(final alias in aliases)...[
      AnimeTitleEvidence.variant(alias),
      if(AnimeTitleEvidence.year(alias) case final year?)
        if(date?.startsWith(year.toString())==true)
          AnimeTitleEvidence.variant(AnimeTitleEvidence.withoutYear(alias)),
    ],
  }..remove('');
  bool exactTitle(String value){
    if (!AnimeTitleEvidence.compatibleAlias(value, format, [title])) return false;
    final year=AnimeTitleEvidence.year(value);
    if(year!=null&&(date==null||!date!.startsWith(year.toString())))return false;
    return _aliasKeys.contains(AnimeTitleEvidence.variant(year==null?value:AnimeTitleEvidence.withoutYear(value)));
  }

  bool agreesWithDate(String? value){
    final parsed=ExtensionListItem.readReleaseDate(value);
    return parsed==null||date==null||AnimeTitleEvidence.datesAgree(parsed,date!)||AnimeTitleEvidence.samePremiere(parsed,date);
  }
  bool agreesWithCount(int? value)=>value==null||count==null||value==count||
      airing&&value<=count!;
  bool confirmsDate(String? value){
    final parsed=ExtensionListItem.readReleaseDate(value);
    return parsed!=null&&date!=null&&(date!.startsWith(parsed)||AnimeTitleEvidence.samePremiere(date,parsed));
  }

  /// Counts only unique sequences starting at episode one.
  static Set<int> detailCounts(ExtensionDetail detail){
    final counts=<int>{};
    for(final group in detail.episodes??const <ExtensionEpisodeGroup>[]){
      final numbers=<int>{},urls=<String>{};
      var regular=0;
      for(final ep in group.urls){
        final n=SeasonResolver.number(ep);
        if(n==null)continue;
        regular++;
        numbers.add(n);
        if(ep.url.trim().isNotEmpty)urls.add(ep.url.trim());
      }
      if(regular>0&&numbers.length==regular&&urls.length==regular&&numbers.every((n)=>n<=regular))counts.add(regular);
    }
    return counts;
  }

  /// Disambiguate shared aliases with independent evidence; an untrusted
  /// source ID is a veto, never proof of identity.
  static OfficialInstallment? resolveTitle(Iterable<OfficialInstallment> candidates,String title,
      {String? date,int? count,int? hint,int? verifiedId,Set<int> detailCounts=const {},
       bool Function(OfficialInstallment, String)? titleMatches}){
    final aliases=<int,OfficialInstallment>{
      for(final row in candidates)
        if(titleMatches?.call(row,title)??row.exactTitle(title))row.id:row,
    };
    final matches=<int,OfficialInstallment>{
      for(final row in aliases.values)
        if(row.agreesWithDate(date)&&row.agreesWithCount(count))row.id:row,
    };
    if(matches.isEmpty)return null;
    if(verifiedId!=null){
      final row=matches[verifiedId];
      return row!=null&&(hint==null||hint==row.id)?row:null;
    }
    if(matches.length==1){
      final row=matches.values.single;
      // A missing date/count does not prove the remaining candidate when
      // other aliases were excluded by that evidence.
      if(aliases.length>1&&!row.confirmsDate(date)&&
        !(count!=null&&row.count==count)&&
        !(row.finished&&detailCounts.length==1&&detailCounts.contains(row.count)))return null;
      return hint==null||hint==row.id?row:null;
    }
    // Reward independent confirmation. Missing data never adds points.
    final scores=<int,int>{};
    for(final row in matches.values){
      scores[row.id]=40+(row.confirmsDate(date)?30:0)+
        (count!=null&&row.count==count?25:0);
    }
    final order=scores.keys.toList()..sort((a,b)=>scores[b]!.compareTo(scores[a]!));
    if(scores[order.first]!-scores[order[1]]!>=25){
      return hint==null||hint==order.first?matches[order.first]:null;
    }
    // A complete numbered playlist can distinguish finished releases with
    // different totals, but not an airing or unknown-length alternative.
    if(detailCounts.length!=1||matches.values.any((r)=>!r.finished||r.count==null))return null;
    final confirmed=matches.values.where((r)=>detailCounts.contains(r.count)).toList();
    if(confirmed.length!=1)return null;
    final row=confirmed.single;
    return hint==null||hint==row.id?row:null;
  }

  static OfficialInstallment? decode(Object? value){
    if(value is! Map<Object?,Object?>||value['isAdult']!=false)return null;
    final id=value['id'],format=value['format'],titles=value['title'];
    if(id is! int||id<=0||format is! String||titles is! Map<Object?,Object?>)return null;
    final names=<String>{
      for(final k in ['userPreferred','romaji','english','native'])
        if(titles[k] case final String s when s.trim().isNotEmpty)s.trim(),
      if(value['synonyms'] case final List<Object?> list)
        ...list.whereType<String>().map((s)=>s.trim()).where((s)=>s.isNotEmpty),
    };
    if(names.isEmpty)return null;
    final pre=<int>{},next=<int>{},related=<int>{};
    final relations=value['relations'];
    final edges=relations is Map<Object?,Object?>?relations['edges']:null;
    if(edges is List<Object?>){
      for(final edge in edges.whereType<Map<Object?,Object?>>()){
        final node=edge['node'];
        if(node is! Map<Object?,Object?>||node['type']!='ANIME'||node['isAdult']==true)continue;
        final target=node['id'];
        if(target is! int||target<=0||target==id)continue;
        if(edge['relationType']=='PREQUEL'){pre.add(target);}
        else if(edge['relationType']=='SEQUEL'){next.add(target);}
        else{related.add(target);}
      }
    }
    final date=value['startDate'];
    String? start;
    if(date is Map<Object?,Object?>&&date['year'] is int){
      final parts=[date['year'],if(date['month'] is int&&date['month']!=0)date['month'],
        if(date['month'] is int&&date['month']!=0&&date['day'] is int&&date['day']!=0)date['day']];
      start=ExtensionListItem.readReleaseDate(parts.map((n)=>n.toString().padLeft(2,'0')).join('-'));
    }
    final count=value['episodes'],mal=value['idMal'],nextAiring=value['nextAiringEpisode'];
    final studios=value['studios'];
    final nodes=studios is Map?studios['nodes']:null;
    final score=value['averageScore'];
    final artwork=value['coverImage'],duration=value['duration'];
    String? text(Object? value)=>value is String&&value.trim().isNotEmpty?value.trim():null;
    final nextNumber=nextAiring is Map<Object?,Object?>?nextAiring['episode']:null;
    final airing=value['status']=='RELEASING';
    final aired=airing&&nextNumber is int&&nextNumber>0&&nextNumber<=20001
      ?(nextNumber-1).clamp(0,count is int&&count>0?count:20000).toInt():null;
    return OfficialInstallment(id:id,title:names.first,aliases:List.unmodifiable(names),
      format:format,count:count is int&&count>0?count:null,malId:mal is int&&mal>0?mal:null,
      airing:airing,airedCount:aired,upcoming:value['status']=='NOT_YET_RELEASED',
      anidbId:value['sameeriAniDbId'] is int?value['sameeriAniDbId'] as int:null,
      cover:artwork is Map<Object?,Object?>?text(artwork['extraLarge']??artwork['large']):null,
      streams:OfficialStream.decode(value['externalLinks']),
      genres:List.unmodifiable(ExtensionListItem.readTags(value['genres'])),
      studios:List.unmodifiable(<String>{if(nodes is List)for(final node in nodes.whereType<Map<Object?,Object?>>())
        if(text(node['name']) case final name?)name}),
      averageScore:score is int&&score>=0&&score<=100?score:null,
      backdrop:text(value['bannerImage']),description:text(value['description']),
      durationSeconds:duration is int&&duration>0&&duration<=600?duration*60:null,
      date:start,finished:value['status']=='FINISHED',relationsKnown:edges is List<Object?>,
      prequels:Set.unmodifiable(pre),sequels:Set.unmodifiable(next),related:Set.unmodifiable(related));
  }
}

class OfficialAnimeStructure {
  OfficialAnimeStructure._(this.seedId,List<OfficialInstallment> releases,Set<int> related,this.complete)
    :releases=List.unmodifiable(releases),relatedIds=Set.unmodifiable(related);
  final int seedId;
  final List<OfficialInstallment> releases;
  final Set<int> relatedIds;
  final bool complete;
  OfficialInstallment get root=>releases.first;
  OfficialInstallment get seed=>releases.firstWhere((r)=>r.id==seedId);

  late final Map<int, int> _wholeSeasonReleases = _findWholeSeasonReleases();

  Map<int, int> _findWholeSeasonReleases() {
    if (!complete || releases.length < 2) return const {};
    final claims = <int, Set<({int releaseId, int? part})>>{};
    final mainSeriesSeasons = <int>{};
    for (final row in releases) {
      for (final alias in row.aliases) {
        final title = SeasonTitle.parse(AnimeTitleEvidence.withoutYear(alias), allowRoman: true);
        final season = title.season;
        if (season == null || season < 2 || title.special) continue;
        (claims[season] ??= {}).add((releaseId: row.id, part: title.part));
        if (root.exactTitle(title.base)) mainSeriesSeasons.add(season);
      }
    }
    return {
      for (final entry in claims.entries)
        if (mainSeriesSeasons.contains(entry.key) && entry.value.length == 1 &&
            entry.value.single.part == null && entry.value.single.releaseId != root.id)
          entry.key: entry.value.first.releaseId,
    };
  }

  /// For compact selectors only. A release's position in the sequel graph
  /// alone cannot prove that it is a new season (it can be a second cour).
  int? displaySeason(int id) {
    if (!complete || releases.length < 2) return null;
    if (id == root.id && _wholeSeasonReleases[2] == releases[1].id &&
        !SeasonTitle.parse(root.title, allowRoman: true).special &&
        SeasonTitle.parse(root.title, allowRoman: true).part == null) {
      return 1;
    }
    final labels = _wholeSeasonReleases.entries.where((e) => e.value == id);
    return labels.length == 1 ? labels.single.key : null;
  }

  /// Completed numbered seasons or uniquely linked renamed runs can supply absolute
  /// episode boundaries without an external season mapping.
  late final List<int> absoluteSeasonEnds = _absoluteSeasonEnds();

  List<int> _absoluteSeasonEnds() {
    if (!complete || releases.length < 2) return const [];
    final ends = <int>[];
    var total = 0;
    for (var i = 0; i < releases.length; i++) {
      final row = releases[i];
      // A newly announced sequel must not erase the mapping for a complete
      // run of aired seasons. Unknown, airing or interrupted runs stay ambiguous.
      if (row.upcoming) {
        if (ends.length < 2 || !releases.skip(i).every((r) => r.upcoming)) {
          return const [];
        }
        break;
      }
      final count = row.count;
      final previous=i>0?releases[i-1]:null;
      final renamed=previous!=null&&previous.bases.intersection(row.bases).isEmpty&&
        compatible(previous,row)&&!SeasonTitle.parse(previous.title).special;
      if ((row.format != 'TV'&&row.format!='ONA') || !row.finished || count == null ||
          count <= 0 || count > 2000 || !row.relationsKnown ||
          (i > 0 && !renamed && _wholeSeasonReleases[i + 1] != row.id)) return const [];
      final label = SeasonTitle.parse(AnimeTitleEvidence.withoutYear(row.title));
      if (label.special || label.part != null ||
          (label.season != null && label.season != i + 1)) return const [];
      total += count;
      ends.add(total);
    }
    return List.unmodifiable(ends);
  }

  /// One TV season can have multiple official releases. Only consecutive
  /// numbered parts of the same title and season qualify, even if later
  /// seasons of the series have already been announced or released.
  List<OfficialInstallment> _parts(OfficialInstallment first) {
    if (!complete || first.format != 'TV' && first.format != 'ONA') return const [];
    final start = releases.indexWhere((r) => r.id == first.id);
    if (start < 0) return const [];
    SeasonTitle label(OfficialInstallment r) =>
        SeasonTitle.parse(AnimeTitleEvidence.withoutYear(r.title), allowRoman: true);
    final head = label(first);
    if (head.special || (head.part ?? 1) != 1) return const [];
    final parts = <OfficialInstallment>[first];
    for (final row in releases.skip(start + 1)) {
      final next = label(row);
      if (next.season != head.season || next.part == null ||
          SeasonTitle.key(next.base) != SeasonTitle.key(head.base)) break;
      final previous = parts.last;
      if (next.special || next.part != parts.length + 1 || row.format != first.format ||
          previous.sequels.length != 1 || row.prequels.length != 1 ||
          !previous.sequels.contains(row.id) || !row.prequels.contains(previous.id) ||
          previous.date == null || row.date == null ||
          previous.date!.compareTo(row.date!) >= 0) return const [];
      parts.add(row);
    }
    if (parts.length < 2 || parts.any((r) => !r.finished || !r.relationsKnown ||
        r.knownCount <= 0 || r.knownCount > 2000)) return const [];
    return parts;
  }

  /// Proves each audio group independently. Never infer a split using the
  /// length of a different group, or when title, IDs or reported totals differ.
  List<OfficialInstallment> playlistRun(OfficialInstallment first,
      ExtensionDetail detail, ExtensionEpisodeGroup group, {int? reportedCount}) {
    // A numbered prologue or recap keeps its original position in the
    // provider playlist, but it does not count toward a regular season.
    final ordinals = group.urls.map(EpisodeOrdinal.read).toList(growable: false);
    if (ordinals.any((o) => o == null)) return const [];
    final n = ordinals.where((o) => o!.regular).length;
    if (n == 0 || !first.exactTitle(detail.title) || !first.agreesWithDate(detail.premiere) ||
        detail.malId != null && detail.malId != first.malId ||
        detail.anilistId != null && detail.anilistId != first.id ||
        reportedCount != null && reportedCount != n ||
        detail.episodeCount != null && detail.episodeCount != n) return const [];
    final title = SeasonTitle.parse(detail.title, allowRoman: true);
    final label = SeasonTitle.parse(group.title);
    if (title.special || title.part != null || label.special || label.part != null ||
        group.seasonNumber != null || label.season != null) return const [];
    final whole = first.id == root.id && title.season == null &&
        absoluteSeasonEnds.isNotEmpty && absoluteSeasonEnds.last == n;
    final rows = whole ? releases.take(absoluteSeasonEnds.length).toList() : _parts(first);
    if (rows.length < 2 || rows.fold<int>(0, (sum, r) => sum + r.knownCount) != n) return const [];
    final numbers = <int>{};
    final urls = <String>{};
    for (final (index, ep) in group.urls.indexed) {
      final ordinal = ordinals[index]!;
      if (ordinal.regular && (ordinal.key > n || !numbers.add(ordinal.key)) ||
          ep.url.trim().isEmpty || !urls.add(ep.url.trim())) return const [];
    }
    return rows;
  }

  bool matchesWholePlaylist(ExtensionDetail detail, {int? reportedCount}) =>
      (detail.episodes ?? const <ExtensionEpisodeGroup>[]).any((group) =>
          playlistRun(seed, detail, group, reportedCount: reportedCount).isNotEmpty);

  /// Sources may append the official season number to another official name
  /// of the series. Require an explicit, unique whole season in the graph.
  bool sourceTitleMatches(OfficialInstallment release, String value) {
    if (release.exactTitle(value)) return true;
    final year = AnimeTitleEvidence.year(value);
    if (year != null && release.date?.startsWith(year.toString()) != true) return false;
    final title = SeasonTitle.parse(AnimeTitleEvidence.withoutYear(value));
    return !title.special && title.part == null &&
        _wholeSeasonReleases[title.season] == release.id && root.exactTitle(title.base);
  }

  static bool compatible(OfficialInstallment a,OfficialInstallment b){
    if(!a.regular||!b.regular)return false;
    if(a.bases.intersection(b.bases).isNotEmpty)return true;
    // A renamed continuation needs a single reciprocal link, with known
    // chronology. Never use the name of a remote seed to bridge a branch.
    bool follows(OfficialInstallment before,OfficialInstallment after)=>
      before.sequels.length==1&&before.sequels.contains(after.id)&&
      after.prequels.length==1&&after.prequels.contains(before.id)&&
      before.date!=null&&after.date!=null&&before.date!.compareTo(after.date!)<0&&
      !SeasonTitle.parse(before.title).special&&!SeasonTitle.parse(after.title).special;
    return follows(a,b)||follows(b,a);
  }
  static bool chronological(OfficialInstallment a,OfficialInstallment b)=>
    a.date==null||b.date==null||a.date!.compareTo(b.date!)<=0;

  /// Only a reciprocal, unambiguous same-series chain becomes a continuation.
  /// Movies, spin-offs, unrelated titles and ambiguous branches stay separate.
  static OfficialAnimeStructure build(OfficialInstallment seed,Iterable<OfficialInstallment> candidates){
    return buildIndexed(seed, {for (final item in candidates) item.id: item});
  }

  /// A full catalog can share a single lookup table across all its seeds.
  /// Keep the explicit seed authoritative even with duplicate candidate IDs.
  static OfficialAnimeStructure buildIndexed(
    OfficialInstallment seed, Map<int, OfficialInstallment> byId,
  ) {
    OfficialInstallment? lookup(int id) => id == seed.id ? seed : byId[id];
    final chain=<OfficialInstallment>[seed],used=<int>{seed.id};
    var complete=seed.relationsKnown;
    for(final backwards in [true,false]){
      while(true){
        final current=backwards?chain.first:chain.last;
        final links=backwards?current.prequels:current.sequels;
        if(!current.relationsKnown||links.any((id)=>lookup(id)==null))complete=false;
        final plausible=links.map(lookup).whereType<OfficialInstallment>()
          .where((row)=>compatible(current,row)).toList();
        if(plausible.isEmpty){
          if(links.map(lookup).whereType<OfficialInstallment>().any((r)=>r.regular)){
            complete=false;
          }
          break;
        }
        if(plausible.length!=1){complete=false;break;}
        final row=plausible.single;
        final valid=backwards?row.sequels.contains(current.id)&&chronological(row,current):
          row.prequels.contains(current.id)&&chronological(current,row);
        if(!valid||!used.add(row.id)){complete=false;break;}
        if(backwards){chain.insert(0,row);}else{chain.add(row);}
      }
    }
    final related=<int>{for(final row in chain)...row.related,
      for(final row in chain)...row.prequels,for(final row in chain)...row.sequels}..removeAll(used);
    return OfficialAnimeStructure._(seed.id,chain,related,complete);
  }

  bool corroborates(ExtensionDetail detail){
    if(!sourceTitleMatches(seed,detail.title)&&!detail.altTitles.any((t)=>sourceTitleMatches(seed,t)))return false;
    final counts=<int>{if(seed.finished&&seed.count!=null)seed.count!,if(seed.airing&&seed.knownCount>0)seed.knownCount};
    if (matchesWholePlaylist(detail)) return true;
    if(seed.id==root.id&&complete&&releases.every((r)=>r.finished&&r.count!=null)){
      counts.add(releases.fold<int>(0,(sum,r)=>sum+r.count!));
    }
    if(seed.finished&&seed.count!=null&&SeasonResolver.courOffsets(detail,seed.count!).isNotEmpty)return true;
    return (detail.episodes??const <ExtensionEpisodeGroup>[]).any((group){
      final regular=group.urls.where((e)=>SeasonResolver.number(e)!=null).toList();
      final numbers=regular.map(SeasonResolver.number).whereType<int>().toSet();
      return numbers.length==regular.length&&numbers.isNotEmpty&&counts.contains(numbers.length)&&
        numbers.every((n)=>n<=numbers.length)&&regular.map((e)=>e.url.trim())
        .where((u)=>u.isNotEmpty).toSet().length==numbers.length;
    });
  }

  /// Use explicit cross-provider mappings when available. Otherwise require
  /// root alias + first-air date + season dates + matching finished counts.
  Map<int,OfficialSeasonPlacement> placements(TMDBDetail? tmdb,
      {Iterable<OfficialEpisodeEquivalence> equivalences=const [],
       Map<int,String> seasonDates=const {}}){
    if(tmdb==null||tmdb.mediaType!='tv'||!root.regular)return const {};
    final result=<int,OfficialSeasonPlacement>{};
    final seasons=tmdb.seasonNumbers.where((n)=>n>0).toSet().toList()..sort();
    final counts=tmdb.seasonEpisodeCounts;
    final dates={...tmdb.seasonAirDates,...seasonDates};
    final claimed=<(int,int)>{};
    for(final e in equivalences.where((e)=>e.tmdbId==tmdb.id&&releases.any((r)=>r.id==e.anilistId))){
      final release=releases.firstWhere((r)=>r.id==e.anilistId);
      if(!seasons.contains(e.season)||e.firstEpisode<=0||e.count<=0||e.count!=release.count||
        (counts[e.season]??0)<e.firstEpisode+e.count-1||result.containsKey(e.anilistId))return const {};
      for(var n=e.firstEpisode;n<e.firstEpisode+e.count;n++){
        if(!claimed.add((e.season,n)))return const {};
      }
      result[e.anilistId]=(season:e.season,firstEpisode:e.firstEpisode,count:e.count);
    }
    final reviewed=Map<int,OfficialSeasonPlacement>.unmodifiable(result);
    if(!complete||!root.aliases.any((a)=>SeasonResolver.aliases(tmdb)
        .any((t)=>SeasonTitle.key(t)==SeasonTitle.key(a)))||!AnimeTitleEvidence.samePremiere(root.date,tmdb.releaseDate))return result;
    var cursor=0;
    for(var i=0;i<seasons.length&&cursor<releases.length;i++){
      final season=seasons[i],target=counts[season];
      final date=dates[season]??(i==0?tmdb.releaseDate:null);
      if(target==null||target<=0||date==null||!AnimeTitleEvidence.samePremiere(releases[cursor].date,date))break;
      final nextDate=i+1<seasons.length?dates[seasons[i+1]]:null;
      final pending=<int,OfficialSeasonPlacement>{};
      var count=0;
      // An airing release can occupy the final season if its premiere and
      // explicit season label agree and no subsequent release shares it.
      final active=releases[cursor];
      final activeName=SeasonTitle.parse(active.title,allowRoman:true);
      if(i==seasons.length-1&&cursor==releases.length-1&&active.airing&&active.knownCount>0&&
          (activeName.season==season||seasons.length==1)&&active.knownCount<=target&&
          (active.count==null||target<=active.count!)){
        pending[active.id]=(season:season,firstEpisode:1,count:active.count??target);
        if(!result.containsKey(active.id))result.addAll(pending);
        break;
      }
      while(cursor<releases.length&&count<target){
        final release=releases[cursor],size=release.count;
        final name=SeasonTitle.parse(release.title,allowRoman:true);
        if(!release.finished||size==null||release.date==null||
          (name.season!=null&&name.season!=season)||
          (nextDate!=null&&release.date!.compareTo(nextDate)>=0)||count+size>target)break;
        pending[release.id]=(season:season,firstEpisode:count+1,count:size);
        count+=size;cursor++;
      }
      if(count!=target)break;
      for(final entry in pending.entries){
        if(result.containsKey(entry.key)&&result[entry.key]!=entry.value)return reviewed;
        for(var n=entry.value.firstEpisode;n<entry.value.firstEpisode+entry.value.count;n++){
          if(claimed.contains((entry.value.season,n))&&result[entry.key]!=entry.value)return reviewed;
        }
      }
      result.addAll(pending);
    }

    // Recover later whole seasons when an earlier placement is unresolved.
    // A split season still needs a complete sequence or a reviewed mapping.
    final premieres = {
      for (final season in seasons)
        season:
            dates[season] ?? (season == seasons.first ? tmdb.releaseDate : null),
    };
    for (final season in seasons) {
      final date = premieres[season], count = counts[season];
      if (date == null ||
          date.length != 10 ||
          count == null ||
          count <= 0 ||
          premieres.values.where((value) => AnimeTitleEvidence.samePremiere(value,date)).length != 1 ||
          result.values.any((placement) => placement.season == season)) {
        continue;
      }
      final laterDates = premieres.values
          .whereType<String>()
          .where((value) => value.compareTo(date) > 0)
          .toList()
        ..sort();
      final next = laterDates.firstOrNull;
      final candidates = releases.where((release) {
        final start = release.date;
        return start != null && (start.compareTo(date) >= 0 || AnimeTitleEvidence.samePremiere(start,date)) &&
            (next == null || start.compareTo(next) < 0 && !AnimeTitleEvidence.samePremiere(start,next));
      }).toList();
      if (candidates.length != 1) continue;
      final release = candidates.single;
      final name = SeasonTitle.parse(release.title, allowRoman: true);
      if (!AnimeTitleEvidence.samePremiere(release.date,date) ||
          !release.finished ||
          release.count != count ||
          result.containsKey(release.id) ||
          name.special ||
          name.part != null ||
          (name.season != null && name.season != season)) {
        continue;
      }
      result[release.id] = (season: season, firstEpisode: 1, count: count);
    }
    return Map.unmodifiable(result);
  }
}

/// Adapter for reviewed external mappings. No dataset is bundled by default.
class OfficialEpisodeEquivalence {
  const OfficialEpisodeEquivalence({required this.anilistId,required this.tmdbId,
    required this.season,required this.firstEpisode,required this.count});
  final int anilistId,tmdbId,season,firstEpisode,count;
  Map<String,int> toJson()=>{'anilistId':anilistId,'tmdbId':tmdbId,'season':season,'firstEpisode':firstEpisode,'count':count};
  static OfficialEpisodeEquivalence? decode(Object? raw){
    if(raw is! Map<Object?,Object?>)return null;
    final a=raw['anilistId'],t=raw['tmdbId'],s=raw['season'],f=raw['firstEpisode'],n=raw['count'];
    if(a is! int||t is! int||s is! int||f is! int||n is! int||a<=0||t<=0||s<=0||f<=0||n<=0||n>2000)return null;
    return OfficialEpisodeEquivalence(anilistId:a,tmdbId:t,season:s,firstEpisode:f,count:n);
  }
}

typedef InstallmentLoader=Future<OfficialInstallment?> Function(int id);
abstract final class OfficialSeriesLoader {
  static const maxNodes=48;
  static Future<OfficialAnimeStructure> load(OfficialInstallment seed,InstallmentLoader fetch,
      {required bool Function() current})async{
    final nodes=<int,OfficialInstallment>{seed.id:seed},seen=<int>{seed.id};
    final queue=<OfficialInstallment>[seed],clock=Stopwatch()..start();
    // Prequel and sequel can load together. Keep discovery order and
    // a bounded breadth-first window around the selected release.
    var cursor=0;
    while(cursor<queue.length&&seen.length<maxNodes&&current()&&
        clock.elapsed<const Duration(seconds:15)){
      final frontier=<int>[];
      final parents=<int,OfficialInstallment>{};
      while(cursor<queue.length&&seen.length<maxNodes){
        final row=queue[cursor++];
        for(final id in {...row.prequels,...row.sequels}){
          if(seen.length>=maxNodes)break;
          if(seen.add(id)){frontier.add(id);parents[id]=row;}
        }
      }
      for(var i=0;i<frontier.length&&current()&&clock.elapsed<const Duration(seconds:15);i+=2){
        final loaded=await Future.wait(frontier.skip(i).take(2).map((id)async{
          try{
            final remaining=const Duration(seconds:15)-clock.elapsed;
            if(remaining<=Duration.zero||!current())return null;
            final node=await fetch(id).timeout(remaining);
            return node?.id==id?node:null;
          }catch(_){return null;}
        }));
        if(!current())break;
        for(final node in loaded.whereType<OfficialInstallment>()){
          nodes[node.id]=node;
          if(OfficialAnimeStructure.compatible(parents[node.id]!,node))queue.add(node);
        }
      }
    }
    return OfficialAnimeStructure.build(seed,nodes.values);
  }
}
