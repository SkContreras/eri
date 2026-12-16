import 'dart:convert';

import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/data/services/episode_ordinal.dart';
import 'package:jiruhub/data/services/anime_lists_mapping.dart';
import 'package:jiruhub/data/services/episode_timeline.dart';
import 'package:jiruhub/data/services/source_quality.dart';
export 'package:jiruhub/data/services/source_quality.dart';
export 'package:jiruhub/data/services/hls_source_manifest.dart';
export 'package:jiruhub/data/services/episode_timeline.dart';
export 'package:jiruhub/data/services/episode_ordinal.dart' show EpisodeOrdinal,EpisodeEdition;

/// Stable across source changes and TV catalog renumbering.
typedef CatalogSourceKey = ({String package,String url});

class CatalogSourceDetail {
  const CatalogSourceDetail({required this.package,required this.version,
    required this.name,required this.url,required this.detail,this.releaseHint,this.verifiedRelease=false,
    this.releaseDate,this.reportedCount,this.reportedId});
  final String package,version,name,url;
  final ExtensionDetail detail;
  final int? releaseHint,reportedCount,reportedId;
  final String? releaseDate;
  final bool verifiedRelease;
  CatalogSourceKey get key=>(package:package,url:url);
}

enum CatalogAudio { unknown, sub, dub, latino, castellano, japanese, other }

final _groupAudio=Expando<CatalogAudio>();
CatalogAudio catalogAudio(ExtensionEpisodeGroup group)=>
  _groupAudio[group]??= _readCatalogAudio(group);
CatalogAudio _readCatalogAudio(ExtensionEpisodeGroup group){
  final value=(group.audioLabel??group.title).toLowerCase();
  if(RegExp(r'\b(?:latino|latin american)\b').hasMatch(value))return CatalogAudio.latino;
  if(RegExp(r'\bcastellano\b').hasMatch(value))return CatalogAudio.castellano;
  if(RegExp(r'\b(?:subtitulado|subbed|sub)\b').hasMatch(value))return CatalogAudio.sub;
  if(RegExp(r'\b(?:doblado|dubbed|dub)\b').hasMatch(value))return CatalogAudio.dub;
  if(RegExp(r'\b(?:japon[eé]s|japanese|raw)\b').hasMatch(value))return CatalogAudio.japanese;
  return group.audioLabel==null?CatalogAudio.unknown:CatalogAudio.other;
}

class EpisodeDestination {
  EpisodeDestination(this.source,this.group,this.index,{this.timeline});
  final CatalogSourceDetail source;
  final int group,index;
  final EpisodeTimelineBinding? timeline;
  ExtensionEpisodeGroup get episodeGroup=>source.detail.episodes![group];
  ExtensionEpisode get episode=>episodeGroup.urls[index];
  late final CatalogAudio audio=catalogAudio(episodeGroup);
  late final EpisodeEdition edition=timeline?.edition??episodeEdition(episode,episodeGroup,source.detail.title);
  String get audioLabel=>episodeGroup.audioLabel??audio.name;
}

class CanonicalEpisode {
  CanonicalEpisode({required this.key,required this.release,required this.number,
    required this.section,required this.destinations,this.tvEpisodes=const []});
  final CanonicalEpisodeKey key;
  final OfficialInstallment release;
  final int number;
  final List<TvEpisodeRef> tvEpisodes;
  int? get artworkNumber=>tvEpisodes.length==1?tvEpisodes.single.episode:irregular||tvEpisodes.length>1?null:number;
  String get displayNumber=>EpisodeOrdinal.fromKey(key.number)?.irregular==true
    ?EpisodeOrdinal.fromKey(key.number)!.label:tvEpisodes.length>1?tvEpisodes.map((e)=>e.episode).join('+'):number.toString();
  bool get irregular=>EpisodeOrdinal.fromKey(key.number)?.irregular==true;
  /// A mapped TV season, otherwise an AniList release section.
  final String section;
  final List<EpisodeDestination> destinations;
}
class CanonicalSection {
  const CanonicalSection(this.id,this.season,this.release);
  final String id;
  final int? season;
  final OfficialInstallment release;
  bool get specials=>id.startsWith('specials:');
}

/// Screen-owned cache for source projections over the fixed official graph.
/// A source that introduces extra canonical keys or TV claims is replayed
/// normally, as are all subsequent sources (their mapping can depend on it).
class CatalogProjectionCache {
  OfficialAnimeStructure? _structure;
  TMDBDetail? _tmdb;
  Map<int,AnimeListsMapping>? _crosswalks;
  String? _equivalences;
  final _rows=<CatalogSourceDetail,Map<CanonicalEpisodeKey,List<EpisodeDestination>>>{};
  int hits=0, misses=0;

  void clear(){
    _rows.clear();
    _structure=null;_tmdb=null;_crosswalks=null;_equivalences=null;
    hits=0;misses=0;
  }

  void _prepare(OfficialAnimeStructure structure,TMDBDetail? tmdb,
      Iterable<OfficialEpisodeEquivalence> equivalences,Map<int,AnimeListsMapping> crosswalks,
      List<CatalogSourceDetail> sources){
    final signature=jsonEncode(equivalences.map((e)=>e.toJson()).toList());
    if(!identical(_structure,structure)||!identical(_tmdb,tmdb)||
        !identical(_crosswalks,crosswalks)||_equivalences!=signature){
      clear();
      _structure=structure;_tmdb=tmdb;_crosswalks=crosswalks;_equivalences=signature;
    }
    final active=sources.toSet();
    _rows.removeWhere((source,_)=>!active.contains(source));
  }
}

class UnifiedEpisodeCatalog {
  UnifiedEpisodeCatalog._(this.structure,this.sections,this.episodes);
  final OfficialAnimeStructure structure;
  final List<CanonicalSection> sections;
  final List<CanonicalEpisode> episodes;

  static bool _completeGroup(Set<int> numbers,int regularCount,Set<String> urls,int count)=>
    count>0&&numbers.length==count&&regularCount==count&&
      numbers.every((n)=>n<=count)&&urls.length==count;

  /// Exact aliases must identify one release. A hint never overrides a
  /// conflicting title or a conflicting group/episode count.
  static OfficialInstallment? identify(OfficialAnimeStructure structure,CatalogSourceDetail source){
    OfficialInstallment? resolve(Set<int> counts)=>OfficialInstallment.resolveTitle(
      structure.releases,source.detail.title,date:source.releaseDate,
      count:source.reportedCount,hint:source.reportedId,
      verifiedId:source.verifiedRelease?source.releaseHint:null,detailCounts:counts,
      titleMatches:structure.sourceTitleMatches);
    // The playlist is only needed to disambiguate otherwise unresolved aliases.
    final release=resolve(const {})??resolve(OfficialInstallment.detailCounts(source.detail))??
        ((source.reportedId==null||source.reportedId==structure.root.id)&&
         structure.root.agreesWithDate(source.releaseDate)&&
         structure.matchesWholePlaylist(source.detail,reportedCount:source.reportedCount)
           ?structure.root:null);
    if(release==null||source.releaseHint!=null&&source.releaseHint!=release.id)return null;
    return release;
  }

  static UnifiedEpisodeCatalog build(OfficialAnimeStructure structure,TMDBDetail? tmdb,
      Iterable<CatalogSourceDetail> sources,
      {Iterable<OfficialEpisodeEquivalence> equivalences=const [],Map<int,AnimeListsMapping> crosswalks=const {},
        Iterable<EpisodeTimelineBinding> timelines=const [],CatalogProjectionCache? projectionCache}){
    final sourceList=sources.toList(growable:false);
    final reviewedEquivalences=equivalences.toList(growable:false);
    projectionCache?._prepare(structure,tmdb,reviewedEquivalences,crosswalks,sourceList);
    final mapping=structure.placements(tmdb,equivalences:reviewedEquivalences);
    final sections=<String,CanonicalSection>{};
    final identities=<CanonicalEpisodeKey,({OfficialInstallment release,int number,String section})>{};
    final tvClaims=<(int,int),Set<CanonicalEpisodeKey>>{};
    final tvByKey=<CanonicalEpisodeKey,List<TvEpisodeRef>>{};
    final reviewed=reviewedEquivalences.map((e)=>e.anilistId).toSet();
    var claimRevision=0;
    AnimeListsMapping? crosswalk(OfficialInstallment release){
      final row=crosswalks[release.id];
      return row!=null&&row.tmdbId==tmdb?.id&&row.anidbId==release.anidbId&&
        tmdb?.mediaType=='tv'&&!reviewed.contains(release.id)?row:null;
    }
    List<TvEpisodeRef> validTargets(Iterable<TvEpisodeRef> targets)=>targets.where((t)=>
      tmdb?.seasonNumbers.contains(t.season)==true&&t.episode>0&&
      (tmdb!.seasonEpisodeCounts[t.season]==null||t.episode<=tmdb.seasonEpisodeCounts[t.season]!)).toList();
    void claim(CanonicalEpisodeKey key,List<TvEpisodeRef> targets){
      claimRevision++;
      tvByKey[key]=List.unmodifiable(targets);
      for(final t in targets)(tvClaims[(t.season,t.episode)]??={}).add(key);
    }
    void insertRegular(OfficialInstallment release,int n){
        final key=(releaseId:release.id,number:n);
        if(identities.containsKey(key))return;
        final placement=mapping[release.id],external=crosswalk(release);
        final fallbackSection=placement==null?'release:${release.id}':'season:${placement.season}';
        final fallbackNumber=n+(placement?.firstEpisode??1)-1;
        final rawTargets=external?.targets(1,n)??(placement==null?const <TvEpisodeRef>[]:
          [(season:placement.season,episode:fallbackNumber)]);
        final targets=validTargets(rawTargets);
        final valid=targets.length==rawTargets.length?targets:const <TvEpisodeRef>[];
        final season=valid.isNotEmpty&&valid.every((t)=>t.season==valid.first.season)?valid.first.season:null;
        final section=external==null?fallbackSection:season==null?'release:${release.id}':'season:$season';
        sections.putIfAbsent(section,()=>CanonicalSection(section,external==null?placement?.season:season,release));
        identities[key]=(release:release,number:valid.firstOrNull?.episode??(external==null?fallbackNumber:n),section:section);
        claim(key,valid);
    }
    for(final release in structure.releases){
      if (release.upcoming) continue;
      final count=(release.airing?release.knownCount:(release.count??0)).clamp(0,2000).toInt();
      for(var n=1;n<=count;n++)insertRegular(release,n);
    }
    final destinations=<CanonicalEpisodeKey,List<EpisodeDestination>>{};
    CanonicalEpisodeKey? uniqueTvKey(int season,int episode){
      final keys=tvClaims[(season,episode)];
      if(keys?.length!=1)return null;
      final key=keys!.single;
      return tvByKey[key]?.length==1?key:null;
    }
    final identified=<CatalogSourceDetail,OfficialInstallment?>{};
    OfficialInstallment? releaseFor(CatalogSourceDetail source)=>
      identified.putIfAbsent(source,()=>identify(structure,source));
    var fixedGraph=true;
    for(final source in sourceList){
      final cached=fixedGraph?projectionCache?._rows[source]:null;
      if(cached!=null){
        projectionCache!.hits++;
        for(final entry in cached.entries){
          (destinations[entry.key]??=[]).addAll(entry.value);
        }
        continue;
      }
      if(projectionCache!=null)projectionCache.misses++;
      final release=releaseFor(source);
      if(release==null)continue;
      final beforeKeys=identities.length,beforeSections=sections.length,beforeClaims=claimRevision;
      final groups=source.detail.episodes??const <ExtensionEpisodeGroup>[];
      final candidates=<CanonicalEpisodeKey,List<EpisodeDestination>>{};
      void add(CanonicalEpisodeKey key,int group,int index){
        if(!identities.containsKey(key))return;
        (candidates[key]??=[]).add(EpisodeDestination(source,group,index));
      }
      final placement=mapping[release.id];
      final title=SeasonTitle.parse(AnimeTitleEvidence.withoutYear(source.detail.title),allowRoman:true);
      final cours=release.finished&&release.count!=null&&title.part==null&&
          (structure.releases.length==1||placement!=null||title.season!=null)
        ?SeasonResolver.courOffsets(source.detail,release.count!,season:placement?.season??title.season)
        :const <int,int>{};
      Map<int,List<SeasonSlice>>? resolvedSeasons;
      List<SeasonSlice> slicesFor(int group){
        var byGroup=resolvedSeasons;
        if(byGroup==null){
          byGroup=<int,List<SeasonSlice>>{};
          for(final slice in SeasonResolver.resolve(source.detail,tmdb,regularOnly:true)){
            (byGroup[slice.group]??=[]).add(slice);
          }
          resolvedSeasons=byGroup;
        }
        return byGroup[group]??const [];
      }
      for(var g=0;g<groups.length;g++){
        final group=groups[g],label=SeasonTitle.parse(groups[g].title);
        final expected=group.seasonNumber??label.season;
        final specialGroup=expected==0||RegExp(r'\b(?:specials?|especial(?:es)?|ova|oad|extras?)\b',caseSensitive:false).hasMatch(group.title);
        // A movie, remake or recap group is not a numbered special list.
        if(label.special&&!specialGroup)continue;
        if(group.seasonNumber!=null&&label.season!=null&&group.seasonNumber!=label.season)continue;
        final count=release.count;
        final known=release.knownCount;
        final ordinals=group.urls.map(EpisodeOrdinal.read).toList(growable:false);
        final regularIndices=[for(var i=0;i<ordinals.length;i++)if(ordinals[i]?.regular==true)i];
        final releaseNumbers=regularIndices.map((i)=>ordinals[i]!.key).toList();
        final numbers=releaseNumbers.toSet();
        final urls=regularIndices.map((i)=>group.urls[i].url.trim()).where((u)=>u.isNotEmpty).toSet();
        final limit=count??(release.airing?known:null);
        final partial=source.verifiedRelease&&limit!=null&&releaseNumbers.isNotEmpty&&
          releaseNumbers.every((n)=>n>0&&n<=limit)&&numbers.length==regularIndices.length&&
          regularIndices.every((i)=>group.urls[i].url.trim().isNotEmpty)&&
          regularIndices.map((i)=>group.urls[i].url).toSet().length==regularIndices.length;
        final seasonCompatible=expected==null||expected==(placement?.season??title.season);
        final external=crosswalk(release);
        final directCompatible=external==null||expected==null||
          releaseNumbers.every((n){final t=external.targets(1,n);return t.length==1&&t.single.season==expected&&t.single.episode==n;});
        final installmentScoped=release.id!=structure.root.id||structure.releases.length==1||
          (placement!=null&&placement.count==tmdb?.seasonEpisodeCounts[placement.season]&&expected==placement.season);
        final complete=(count!=null&&_completeGroup(numbers,regularIndices.length,urls,count))||
          (release.airing&&known>0&&_completeGroup(numbers,regularIndices.length,urls,known));
        // Specials with an explicit release scope may be projected; a generic
        // root catalog containing several releases cannot assign them safely.
        if(installmentScoped&&(source.verifiedRelease||complete)&&
            (seasonCompatible || expected == 0)){
          final irregular=<int,List<int>>{};
          for(var i=0;i<group.urls.length;i++){
            final ordinal=specialGroup?EpisodeOrdinal.read(group.urls[i],specialGroup:true):ordinals[i];
            if(ordinal==null||!ordinal.irregular||group.urls[i].url.trim().isEmpty)continue;
            (irregular[ordinal.key]??=[]).add(i);
          }
          for(final e in irregular.entries){
            if(e.value.length!=1)continue;
            final key=(releaseId:release.id,number:e.key),ordinal=EpisodeOrdinal.fromKey(e.key)!;
            final mapped=ordinal.specialNumber==null?const <TvEpisodeRef>[]:
              validTargets(external?.targets(0,ordinal.specialNumber!)??const []);
            final season=mapped.length==1?mapped.single.season:null;
            final section='specials:'+release.id.toString()+(season==null?'':':$season');
            sections.putIfAbsent(section,()=>CanonicalSection(section,season,release));
            identities.putIfAbsent(key,()=>(release:release,number:mapped.firstOrNull?.episode??e.key,section:section));
            if(mapped.isNotEmpty)claim(key,mapped);
            add(key,g,e.value.single);
          }
        }
        if(specialGroup)continue;
        if(cours.containsKey(g)&&seasonCompatible&&external==null){
          for(final i in regularIndices){
            add((releaseId:release.id,number:ordinals[i]!.key+cours[g]!),g,i);
          }
          continue;
        }
        if(seasonCompatible&&directCompatible&&(label.part==null||label.part==title.part)&&
            (complete||partial&&installmentScoped)){
          for(final i in regularIndices){
            final n=ordinals[i]!.key;
            if(release.airing&&n>known&&!partial)continue;
            final key=(releaseId:release.id,number:n);
            if(release.airing&&partial&&n<=2000){
              insertRegular(release,n);
            }
            add(key,g,i);
          }
          continue;
        }
        // Whole-series catalogs must corroborate the *root* and exact
        // TV season boundaries before crossing an installment boundary.
        if(release.id!=structure.root.id||!structure.complete)continue;
        if (tvClaims.isEmpty) {
          // Keep the source playlist intact. Only change the canonical
          // destination, never infer a season from the total alone.
          final ends = structure.absoluteSeasonEnds;
          if (ends.isEmpty || expected != null || label.part != null ||
              title.season != null || title.part != null || title.special ||
              mapping.isNotEmpty || reviewed.isNotEmpty || crosswalks.isNotEmpty ||
              ordinals.any((o)=>o==null) ||
              !_completeGroup(numbers, regularIndices.length, urls, ends.last)) continue;
          if (tmdb != null) {
            final knownSeasons = tmdb.seasonNumbers.where((s) => s > 0).toSet();
            if (tmdb.mediaType != 'tv' || knownSeasons.length != ends.length ||
                !SeasonTitle.matches(source.detail.title, SeasonResolver.aliases(tmdb)) ||
                knownSeasons.any((s) => s > ends.length ||
                    tmdb.seasonEpisodeCounts[s] != structure.releases[s - 1].count)) continue;
          }
          for (final index in regularIndices) {
            final absolute = ordinals[index]!.key;
            final season = ends.indexWhere((end) => absolute <= end);
            final offset = season == 0 ? 0 : ends[season - 1];
            add((releaseId: structure.releases[season].id, number: absolute - offset), g, index);
          }
          continue;
        }
        for(final slice in slicesFor(g).where((s)=>s.season!=null&&s.artworkOffset!=null)){
          final count=tmdb?.seasonEpisodeCounts[slice.season];
          final numbers=slice.indices.map((i)=>slice.episodeNumber(group.urls[i])).whereType<int>().toSet();
          final explicit=expected!=null&&expected==slice.season&&label.part==null&&source.verifiedRelease;
          if(count==null||numbers.length!=slice.indices.length||(!explicit&&numbers.length!=count)||
            numbers.any((n)=>n<1||n>count))continue;
          for(final i in slice.indices){
            final key=uniqueTvKey(slice.season!,slice.episodeNumber(group.urls[i])!);
            if(key!=null&&group.urls[i].url.trim().isNotEmpty)add(key,g,i);
          }
        }
      }
      final projected=<CanonicalEpisodeKey,List<EpisodeDestination>>{};
      for(final entry in candidates.entries){
        // Duplicate same-language groups are not silently chosen. Different
        // known audio variants remain independent candidates.
        final byAudio=<String,List<EpisodeDestination>>{};
        for(final row in entry.value){
          (byAudio['${row.audio.name}:${row.audio==CatalogAudio.other?row.audioLabel.toLowerCase():''}:${row.edition.name}']??=[]).add(row);
        }
        for(final rows in byAudio.values){
          if(rows.length==1){
            (destinations[entry.key]??=[]).add(rows.single);
            if(fixedGraph&&projectionCache!=null)(projected[entry.key]??=[]).add(rows.single);
          }
        }
      }
      final stable=beforeKeys==identities.length&&beforeSections==sections.length&&beforeClaims==claimRevision;
      if(fixedGraph&&stable&&projectionCache!=null)projectionCache._rows[source]=projected;
      if(!stable)fixedGraph=false;
    }
    // Reviewed timeline bindings take precedence only for the exact source
    // version and physical entries the user checked. Never infer cut times.
    final availableSources={for(final s in sourceList)s.key:s};
    final valid=<EpisodeTimelineBinding>[];
    for(final binding in timelines.take(500)){
      final source=availableSources[(package:binding.package,url:binding.detailUrl)];
      if(source==null||!binding.matches(source.package,source.version,source.url)||
        releaseFor(source)==null||!binding.validatesDetail(source.detail))continue;
      final release=structure.releases.where((r)=>r.id==binding.key.releaseId).firstOrNull;
      if(release==null)continue;
      final ordinal=EpisodeOrdinal.fromKey(binding.key.number)!;
      if(ordinal.regular&&!identities.containsKey(binding.key))continue;
      final audios=binding.segments.map((s)=>catalogAudio(source.detail.episodes![s.group])).toSet();
      if(audios.length!=1)continue;
      valid.add(binding);
    }
    final accepted=valid.where((a)=>!valid.any((b)=>!identical(a,b)&&a.conflicts(b))).toList();
    final replaced=<(CatalogSourceKey,int,int)>{
      for(final b in accepted)
        for(final segment in b.segments)
          ((package:b.package,url:b.detailUrl),segment.group,segment.index),
    };
    if(replaced.isNotEmpty){
      for(final rows in destinations.values){
        rows.removeWhere((d)=>replaced.contains((d.source.key,d.group,d.index)));
      }
    }
    for(final b in accepted){
      final source=availableSources[(package:b.package,url:b.detailUrl)]!;
      final release=structure.releases.firstWhere((r)=>r.id==b.key.releaseId);
      if(!identities.containsKey(b.key)){
        final section='specials:'+release.id.toString();
        sections.putIfAbsent(section,()=>CanonicalSection(section,null,release));
        identities[b.key]=(release:release,number:b.key.number,section:section);
      }
      final first=b.segments.first;
      (destinations[b.key]??=[]).add(EpisodeDestination(source,first.group,first.index,timeline:b));
    }
    final episodes=<CanonicalEpisode>[];
    for(final entry in identities.entries){
      final row=entry.value;
      episodes.add(CanonicalEpisode(key:entry.key,release:row.release,number:row.number,
        section:row.section,destinations:List.unmodifiable(destinations[entry.key]??const []),
        tvEpisodes:List.unmodifiable(tvByKey[entry.key]??const [])));
    }
    return UnifiedEpisodeCatalog._(structure,List.unmodifiable(sections.values),
      List.unmodifiable(episodes));
  }

  late final _byKey={for(final e in episodes)e.key:e};
  CanonicalEpisode? episodeFor(CanonicalEpisodeKey key)=>_byKey[key];
  final _sectionsCache=<String,List<CanonicalEpisode>>{};
  List<CanonicalEpisode> forSection(String id)=>_sectionsCache.putIfAbsent(id,()=>
    List.unmodifiable(episodes.where((e)=>e.section==id).toList()
      ..sort((a,b)=>a.irregular&&b.irregular
        ?EpisodeOrdinal.fromKey(a.key.number)!.order.compareTo(EpisodeOrdinal.fromKey(b.key.number)!.order)
        :a.number.compareTo(b.number))));
  late final bool playable=episodes.any((e)=>e.destinations.isNotEmpty);
  late final sourceSummary=_sourceSummary();
  ({Map<String,CatalogSourceDetail> sources,Set<CatalogAudio> audios,Set<EpisodeEdition> editions}) _sourceSummary(){
    final sources=<String,CatalogSourceDetail>{};
    final audios=<CatalogAudio>{},editions=<EpisodeEdition>{};
    for(final e in episodes){
      for(final d in e.destinations){
        sources.putIfAbsent(d.source.package,()=>d.source);
        audios.add(d.audio);editions.add(d.edition);
      }
    }
    return (sources:Map.unmodifiable(sources),audios:Set.unmodifiable(audios),editions:Set.unmodifiable(editions));
  }

  final _playlists=<(CatalogSourceKey,int),({Map<int,CanonicalEpisodeKey> keys,Map<int,EpisodeEdition> editions})>{};
  ({Map<int,CanonicalEpisodeKey> keys,Map<int,EpisodeEdition> editions}) _playlist(EpisodeDestination target)=>
    _playlists.putIfAbsent((target.source.key,target.group),(){
      final keys=<int,CanonicalEpisodeKey>{},editions=<int,EpisodeEdition>{};
      for(final e in episodes){
        for(final d in e.destinations){
          if(d.timeline!=null||d.source.key!=target.source.key||d.group!=target.group)continue;
          keys[d.index]=e.key;editions[d.index]=d.edition;
        }
      }
      return (keys:Map.unmodifiable(keys),editions:Map.unmodifiable(editions));
    });
  Map<int,EpisodeEdition> playlistEditions(EpisodeDestination target)=>_playlist(target).editions;
  Map<int,CanonicalEpisodeKey> playlistKeys(EpisodeDestination target)=>_playlist(target).keys;

  final _coverageCache=<(CatalogAudio?,EpisodeEdition?),Map<String,double>>{};
}

class SourcePreference {
  const SourcePreference({this.mode=SourceMode.auto,this.package,this.audio,this.edition,this.recover=true});
  final SourceMode mode;
  final String? package;
  final CatalogAudio? audio;
  final EpisodeEdition? edition;
  final bool recover;
  bool get canRecover=>recover&&mode!=SourceMode.manual;
}

/// Route result: a player requested a compatible replacement. The next
/// player must wait until the current native player has actually disposed.
class CatalogPlaybackRecovery {
  const CatalogPlaybackRecovery(this.key,this.released,{this.segmentCompleted=false});
  final CanonicalEpisodeKey key;
  final Future<void> released;
  final bool segmentCompleted;
}

bool compatibleRecoveryAudio(EpisodeDestination a,EpisodeDestination b)=>
  a.audio!=CatalogAudio.unknown&&a.audio==b.audio&&
  (a.audio!=CatalogAudio.other||a.audioLabel==b.audioLabel)&&
  a.edition!=EpisodeEdition.unknown&&a.edition==b.edition;

abstract final class SourceSelection {
  static double score(EpisodeDestination destination,SourcePreference preference,SourceObservation history,
      {StreamQuality? advertised,int? extractionMs,double coverage=.5}){
    final result=SourceScore.evaluate(history,advertised:advertised,extractionMs:extractionMs,
      coverage:coverage,knownAudio:destination.audio!=CatalogAudio.unknown);
    return result.value(preference.mode)+(preference.mode==SourceMode.favorite&&destination.source.package==preference.package?2:0);
  }
  static bool matches(EpisodeDestination d,SourcePreference preference)=>
    (preference.audio==null||d.audio==preference.audio)&&
    (preference.edition==null||d.edition==preference.edition)&&
    (preference.mode!=SourceMode.manual||d.source.package==preference.package);
  static Map<String,double> coverageFor(UnifiedEpisodeCatalog catalog,SourcePreference preference,
      {bool Function(EpisodeDestination)? available}){
    if(available==null){
      final key=(preference.audio,preference.edition);
      final hit=catalog._coverageCache[key];
      if(hit!=null)return hit;
      final result=Map<String,double>.unmodifiable(_coverage(catalog,preference));
      // Only a few combinations are useful while the user changes filters.
      if(catalog._coverageCache.length>=8)catalog._coverageCache.remove(catalog._coverageCache.keys.first);
      catalog._coverageCache[key]=result;
      return result;
    }
    return _coverage(catalog,preference,available:available);
  }
  static Map<String,double> _coverage(UnifiedEpisodeCatalog catalog,SourcePreference preference,
      {bool Function(EpisodeDestination)? available}){
    final result=<String,double>{},total=catalog.episodes.length;
    if(total==0)return result;
    for(final e in catalog.episodes){
      final seen=e.destinations.where((d)=>(preference.audio==null||d.audio==preference.audio)&&
        (preference.edition==null||d.edition==preference.edition)&&(available?.call(d)??true))
        .map((d)=>d.source.package).toSet();
      for(final p in seen){result[p]=(result[p]??0)+1/total;}
    }
    return result;
  }
  static List<EpisodeDestination> rank(Iterable<EpisodeDestination> candidates,
      SourcePreference preference,SourceObservation Function(EpisodeDestination) observation,
      {Map<String,double> coverage=const {},String? origin}){
    final rows=candidates.where((d)=>matches(d,preference)).toList();
    final scores={for(final d in rows)d:score(d,preference,observation(d),
      coverage:coverage[d.source.package]??.5)};
    rows.sort((a,b){
      final delta=scores[b]!.compareTo(scores[a]!);
      if(delta!=0)return delta;
      if(a.source.package==origin&&b.source.package!=origin)return -1;
      if(b.source.package==origin&&a.source.package!=origin)return 1;
      return (a.source.package,a.source.url,a.group,a.index).toString()
        .compareTo((b.source.package,b.source.url,b.group,b.index).toString());
    });
    return rows;
  }
}
