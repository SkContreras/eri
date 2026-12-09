import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/data/services/episode_ordinal.dart';
import 'package:jiruhub/data/services/anime_lists_mapping.dart';
import 'package:jiruhub/data/services/episode_timeline.dart';
import 'dart:convert';
export 'package:jiruhub/data/services/episode_timeline.dart';
export 'package:jiruhub/data/services/episode_ordinal.dart' show EpisodeOrdinal,EpisodeEdition;

/// Stable across source changes and TV catalog renumbering.
typedef CatalogSourceKey = ({String package,String url});

class CatalogSourceDetail {
  const CatalogSourceDetail({required this.package,required this.version,
    required this.name,required this.url,required this.detail,this.releaseHint,this.verifiedRelease=false});
  final String package,version,name,url;
  final ExtensionDetail detail;
  final int? releaseHint;
  final bool verifiedRelease;
  CatalogSourceKey get key=>(package:package,url:url);
}

enum CatalogAudio { unknown, sub, dub, latino, castellano, japanese, other }

CatalogAudio catalogAudio(ExtensionEpisodeGroup group){
  final value=(group.audioLabel??group.title).toLowerCase();
  if(RegExp(r'\b(?:latino|latin american)\b').hasMatch(value))return CatalogAudio.latino;
  if(RegExp(r'\bcastellano\b').hasMatch(value))return CatalogAudio.castellano;
  if(RegExp(r'\b(?:subtitulado|subbed|sub)\b').hasMatch(value))return CatalogAudio.sub;
  if(RegExp(r'\b(?:doblado|dubbed|dub)\b').hasMatch(value))return CatalogAudio.dub;
  if(RegExp(r'\b(?:japon[eé]s|japanese|raw)\b').hasMatch(value))return CatalogAudio.japanese;
  return group.audioLabel==null?CatalogAudio.unknown:CatalogAudio.other;
}

class EpisodeDestination {
  const EpisodeDestination(this.source,this.group,this.index,{this.timeline});
  final CatalogSourceDetail source;
  final int group,index;
  final EpisodeTimelineBinding? timeline;
  String get progressScope=>timeline?.scope??jsonEncode([source.package,source.version,source.url,group,episode.url]);
  ExtensionEpisodeGroup get episodeGroup=>source.detail.episodes![group];
  ExtensionEpisode get episode=>episodeGroup.urls[index];
  CatalogAudio get audio=>catalogAudio(episodeGroup);
  EpisodeEdition get edition=>timeline?.edition??episodeEdition(episode,episodeGroup,source.detail.title);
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

class UnifiedEpisodeCatalog {
  UnifiedEpisodeCatalog._(this.structure,this.sections,this.episodes);
  final OfficialAnimeStructure structure;
  final List<CanonicalSection> sections;
  final List<CanonicalEpisode> episodes;

  static bool _completeGroup(ExtensionEpisodeGroup group,int count){
    final regular=group.urls.where((e)=>SeasonResolver.number(e)!=null).toList();
    final numbers=regular.map(SeasonResolver.number).whereType<int>().toSet();
    return count>0&&numbers.length==count&&regular.length==count&&
      numbers.every((n)=>n<=count)&&regular.map((e)=>e.url.trim())
        .where((u)=>u.isNotEmpty).toSet().length==count;
  }

  /// Exact aliases must identify one release. A hint never overrides a
  /// conflicting title or a conflicting group/episode count.
  static OfficialInstallment? identify(OfficialAnimeStructure structure,CatalogSourceDetail source){
    final matches=structure.releases.where((r)=>r.exactTitle(source.detail.title)).toList();
    if(matches.length!=1)return null;
    final release=matches.single;
    if(source.releaseHint!=null&&source.releaseHint!=release.id)return null;
    return release;
  }

  static UnifiedEpisodeCatalog build(OfficialAnimeStructure structure,TMDBDetail? tmdb,
      Iterable<CatalogSourceDetail> sources,
      {Iterable<OfficialEpisodeEquivalence> equivalences=const [],Map<int,AnimeListsMapping> crosswalks=const {},Iterable<EpisodeTimelineBinding> timelines=const []}){
    final mapping=structure.placements(tmdb,equivalences:equivalences);
    final sections=<String,CanonicalSection>{};
    final identities=<CanonicalEpisodeKey,({OfficialInstallment release,int number,String section})>{};
    final tvClaims=<(int,int),Set<CanonicalEpisodeKey>>{};
    final tvByKey=<CanonicalEpisodeKey,List<TvEpisodeRef>>{};
    final reviewed=equivalences.map((e)=>e.anilistId).toSet();
    AnimeListsMapping? crosswalk(OfficialInstallment release){
      final row=crosswalks[release.id];
      return row!=null&&row.tmdbId==tmdb?.id&&row.anidbId==release.anidbId&&
        tmdb?.mediaType=='tv'&&!reviewed.contains(release.id)?row:null;
    }
    List<TvEpisodeRef> validTargets(Iterable<TvEpisodeRef> targets)=>targets.where((t)=>
      tmdb?.seasonNumbers.contains(t.season)==true&&t.episode>0&&
      (tmdb!.seasonEpisodeCounts[t.season]==null||t.episode<=tmdb.seasonEpisodeCounts[t.season]!)).toList();
    void claim(CanonicalEpisodeKey key,List<TvEpisodeRef> targets){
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
    for(final source in sources){
      final release=identify(structure,source);
      if(release==null)continue;
      final groups=source.detail.episodes??const <ExtensionEpisodeGroup>[];
      final candidates=<CanonicalEpisodeKey,List<EpisodeDestination>>{};
      void add(CanonicalEpisodeKey key,int group,int index){
        if(!identities.containsKey(key))return;
        (candidates[key]??=[]).add(EpisodeDestination(source,group,index));
      }
      final placement=mapping[release.id];
      for(var g=0;g<groups.length;g++){
        final group=groups[g],label=SeasonTitle.parse(groups[g].title);
        final expected=group.seasonNumber??label.season;
        final specialGroup=expected==0||RegExp(r'\b(?:specials?|especial(?:es)?|ova|oad|extras?)\b',caseSensitive:false).hasMatch(group.title);
        // A movie, remake or recap group is not a numbered special list.
        if(label.special&&!specialGroup)continue;
        if(group.seasonNumber!=null&&label.season!=null&&group.seasonNumber!=label.season)continue;
        final title=SeasonTitle.parse(source.detail.title,allowRoman:true);
        final count=release.count;
        final known=release.knownCount;
        final regularIndices=[for(var i=0;i<group.urls.length;i++)if(SeasonResolver.number(group.urls[i])!=null)i];
        final releaseNumbers=regularIndices.map((i)=>SeasonResolver.number(group.urls[i])!).toList();
        final limit=count??(release.airing?known:null);
        final partial=source.verifiedRelease&&limit!=null&&releaseNumbers.isNotEmpty&&
          releaseNumbers.every((n)=>n>0&&n<=limit)&&releaseNumbers.toSet().length==regularIndices.length&&
          regularIndices.every((i)=>group.urls[i].url.trim().isNotEmpty)&&
          regularIndices.map((i)=>group.urls[i].url).toSet().length==regularIndices.length;
        final seasonCompatible=expected==null||expected==(placement?.season??title.season);
        final external=crosswalk(release);
        final directCompatible=external==null||expected==null||
          releaseNumbers.every((n){final t=external.targets(1,n);return t.length==1&&t.single.season==expected&&t.single.episode==n;});
        final installmentScoped=release.id!=structure.root.id||structure.releases.length==1||
          (placement!=null&&placement.count==tmdb?.seasonEpisodeCounts[placement.season]&&expected==placement.season);
        final complete=(count!=null&&_completeGroup(group,count))||(release.airing&&known>0&&_completeGroup(group,known));
        // Specials with an explicit release scope may be projected; a generic
        // root catalog containing several releases cannot assign them safely.
        if(installmentScoped&&(source.verifiedRelease||complete)&&
            (seasonCompatible||specialGroup&&expected==0||specialGroup&&expected==null)){
          final irregular=<int,List<int>>{};
          for(var i=0;i<group.urls.length;i++){
            final ordinal=EpisodeOrdinal.read(group.urls[i],specialGroup:specialGroup);
            if(ordinal==null||!ordinal.irregular||group.urls[i].url.trim().isEmpty)continue;
            (irregular[ordinal.key]??=[]).add(i);
          }
          for(final e in irregular.entries){
            if(e.value.length!=1)continue;
            final key=(releaseId:release.id,number:e.key),ordinal=EpisodeOrdinal.fromKey(e.key)!;
            final external=crosswalk(release);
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
        if(seasonCompatible&&directCompatible&&(label.part==null||label.part==title.part)&&
            (complete||partial&&installmentScoped)){
          for(final i in regularIndices){
            final n=SeasonResolver.number(group.urls[i])!;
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
        if(release.id!=structure.root.id||!structure.complete||tvClaims.isEmpty)continue;
        final slices=SeasonResolver.resolve(source.detail,tmdb,regularOnly:true);
        for(final slice in slices.where((s)=>s.group==g&&s.season!=null&&s.artworkOffset!=null)){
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
      for(final entry in candidates.entries){
        // Duplicate same-language groups are not silently chosen. Different
        // known audio variants remain independent candidates.
        final byAudio=<String,List<EpisodeDestination>>{};
        for(final row in entry.value){
          (byAudio['${row.audio.name}:${row.audio==CatalogAudio.other?row.audioLabel.toLowerCase():''}:${row.edition.name}']??=[]).add(row);
        }
        for(final rows in byAudio.values){
          if(rows.length==1)(destinations[entry.key]??=[]).add(rows.single);
        }
      }
    }
    // Reviewed timeline bindings take precedence only for the exact source
    // version and physical entries the user checked. Never infer cut times.
    final availableSources={for(final s in sources)s.key:s};
    final valid=<EpisodeTimelineBinding>[];
    for(final binding in timelines.take(500)){
      final source=availableSources[(package:binding.package,url:binding.detailUrl)];
      if(source==null||!binding.matches(source.package,source.version,source.url)||
        identify(structure,source)==null||!binding.validatesDetail(source.detail))continue;
      final release=structure.releases.where((r)=>r.id==binding.key.releaseId).firstOrNull;
      if(release==null)continue;
      final ordinal=EpisodeOrdinal.fromKey(binding.key.number)!;
      if(ordinal.regular&&!identities.containsKey(binding.key))continue;
      final audios=binding.segments.map((s)=>catalogAudio(source.detail.episodes![s.group])).toSet();
      if(audios.length!=1)continue;
      valid.add(binding);
    }
    final accepted=valid.where((a)=>!valid.any((b)=>!identical(a,b)&&a.conflicts(b))).toList();
    for(final b in accepted){
      final source=availableSources[(package:b.package,url:b.detailUrl)]!;
      for(final rows in destinations.values){
        rows.removeWhere((d)=>d.source.key==source.key&&b.segments.any((s)=>s.group==d.group&&s.index==d.index));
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

  List<CanonicalEpisode> forSection(String id)=>episodes.where((e)=>e.section==id).toList()
    ..sort((a,b)=>a.irregular&&b.irregular
      ?EpisodeOrdinal.fromKey(a.key.number)!.order.compareTo(EpisodeOrdinal.fromKey(b.key.number)!.order)
      :a.number.compareTo(b.number));
  bool get playable=>episodes.any((e)=>e.destinations.isNotEmpty);

  Map<int,EpisodeEdition> playlistEditions(EpisodeDestination target)=>{
    for(final e in episodes)for(final d in e.destinations)
      if(d.timeline==null&&d.source.key==target.source.key&&d.group==target.group)d.index:d.edition,
  };
  Map<int,CanonicalEpisodeKey> playlistKeys(EpisodeDestination target)=>{
    for(final e in episodes)
      for(final d in e.destinations)
        if(d.timeline==null&&d.source.key==target.source.key&&d.group==target.group)d.index:e.key,
  };
}

enum SourceMode { auto, quality, stability, data, favorite, manual }

class SourcePreference {
  const SourcePreference({this.mode=SourceMode.auto,this.package,this.audio,this.edition,this.recover=false});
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

/// Observations are local and version-scoped. Unknown resolution is null,
/// not an invented 1080p label. Playback attempts and successes are separate.
class SourceObservation {
  const SourceObservation({this.height,this.attempts=0,this.successes=0,this.startMs,this.updatedAt=0});
  final int? height,startMs;
  final int attempts,successes,updatedAt;
  double get reliability=>(successes+2)/(attempts+4);
  static SourceObservation decode(Object? raw){
    if(raw is! Map<Object?,Object?>)return const SourceObservation();
    final h=raw['height'],a=raw['attempts'],s=raw['successes'],ms=raw['startMs'],at=raw['at'];
    final attempts=a is int?a.clamp(0,1000).toInt():0;
    return SourceObservation(height:h is int&&h>0&&h<=4320?h:null,attempts:attempts,
      successes:s is int?s.clamp(0,attempts).toInt():0,startMs:ms is int&&ms>=0?ms:null,
      updatedAt:at is int?at:0);
  }
  Map<String,Object?> toJson()=>{'height':height,'attempts':attempts,'successes':successes,
    'startMs':startMs,'at':updatedAt};
}

abstract final class SourceSelection {
  static List<EpisodeDestination> rank(Iterable<EpisodeDestination> candidates,
      SourcePreference preference,SourceObservation Function(EpisodeDestination) observation,
      {Map<String,double> coverage=const {},String? origin}){
    final rows=candidates.where((d)=>
      (preference.audio==null||d.audio==preference.audio)&&
      (preference.edition==null||d.edition==preference.edition)&&
      (preference.mode!=SourceMode.manual||d.source.package==preference.package)).toList();
    double score(EpisodeDestination d){
      final o=observation(d);
      final q=o.height==null ? .45:(o.height!/1080).clamp(0.0,1.4).toDouble()/1.4;
      final speed=o.startMs==null ? .5:1/(1+o.startMs!/3000);
      final c=coverage[d.source.package]??.5;
      final value=switch(preference.mode){
        SourceMode.quality=>.70*q+.20*o.reliability+.05*speed+.05*c,
        SourceMode.stability=>.15*q+.65*o.reliability+.15*speed+.05*c,
        SourceMode.data=>.55*(o.height==null ? .35:1-q)+.35*o.reliability+.10*speed,
        _=>.40*q+.35*o.reliability+.15*speed+.10*c,
      };
      return value+(preference.mode==SourceMode.favorite&&d.source.package==preference.package?2:0);
    }
    rows.sort((a,b){
      final delta=score(b).compareTo(score(a));
      if(delta!=0)return delta;
      if(a.source.package==origin&&b.source.package!=origin)return -1;
      if(b.source.package==origin&&a.source.package!=origin)return 1;
      return (a.source.package,a.source.url,a.group,a.index).toString()
        .compareTo((b.source.package,b.source.url,b.group,b.index).toString());
    });
    return rows;
  }
}
