import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';

typedef OfficialSeasonPlacement = ({int season,int firstEpisode,int count});

/// An AniList release is not necessarily a TV season.
class OfficialInstallment {
  OfficialInstallment({required this.id,required this.title,required List<String> aliases,
    required this.format,required this.count,required this.date,required this.finished,
    required this.prequels,required this.sequels,required this.related,
    this.relationsKnown=true,this.malId,this.airedCount,this.airing=false,this.anidbId})
    :aliases=List.unmodifiable(aliases);
  final int id;
  final int? count,malId, airedCount, anidbId;
  final bool airing;
  int get knownCount=>finished?(count??0):airing?(airedCount??0):0;
  final String title,format;
  final String? date;
  final bool finished,relationsKnown;
  final List<String> aliases;
  final Set<int> prequels,sequels,related;
  bool get regular=>const {'TV','TV_SHORT','ONA'}.contains(format);
  late final Set<String> bases=Set.unmodifiable(aliases.map((a)=>SeasonTitle.parse(a,allowRoman:true))
    .where((a)=>!a.special&&a.base.isNotEmpty).map((a)=>SeasonTitle.key(a.base)));
  late final _aliasKeys=aliases.map(SeasonTitle.key).toSet();
  bool exactTitle(String value)=>_aliasKeys.contains(SeasonTitle.key(value));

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
    if(date is Map<Object?,Object?>&&date['year'] is int&&date['month'] is int&&date['day'] is int){
      start=ExtensionListItem.readReleaseDate([date['year'],date['month'],date['day']]
        .map((n)=>n.toString().padLeft(2,'0')).join('-'));
    }
    final count=value['episodes'],mal=value['idMal'],nextAiring=value['nextAiringEpisode'];
    final nextNumber=nextAiring is Map<Object?,Object?>?nextAiring['episode']:null;
    final airing=value['status']=='RELEASING';
    final aired=airing&&nextNumber is int&&nextNumber>0&&nextNumber<=20001
      ?(nextNumber-1).clamp(0,count is int&&count>0?count:20000).toInt():null;
    return OfficialInstallment(id:id,title:names.first,aliases:List.unmodifiable(names),
      format:format,count:count is int&&count>0?count:null,malId:mal is int&&mal>0?mal:null,
      airing:airing,airedCount:aired,
      anidbId:value['sameeriAniDbId'] is int?value['sameeriAniDbId'] as int:null,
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

  static bool compatible(OfficialInstallment a,OfficialInstallment b)=>
    a.regular&&b.regular&&a.bases.intersection(b.bases).isNotEmpty;
  static bool chronological(OfficialInstallment a,OfficialInstallment b)=>
    a.date==null||b.date==null||a.date!.compareTo(b.date!)<=0;

  /// Only a reciprocal, unambiguous same-series chain becomes a continuation.
  /// Movies, spin-offs, unrelated titles and ambiguous branches stay separate.
  static OfficialAnimeStructure build(OfficialInstallment seed,Iterable<OfficialInstallment> candidates){
    final byId={for(final item in candidates)item.id:item,seed.id:seed};
    final chain=<OfficialInstallment>[seed],used=<int>{seed.id};
    var complete=seed.relationsKnown;
    for(final backwards in [true,false]){
      while(chain.length<12){
        final current=backwards?chain.first:chain.last;
        final links=backwards?current.prequels:current.sequels;
        if(!current.relationsKnown||links.any((id)=>!byId.containsKey(id)))complete=false;
        final plausible=links.map((id)=>byId[id]).whereType<OfficialInstallment>()
          .where((row)=>compatible(seed,row)).toList();
        if(plausible.isEmpty)break;
        if(plausible.length!=1){complete=false;break;}
        final row=plausible.single;
        final valid=backwards?row.sequels.contains(current.id)&&chronological(row,current):
          row.prequels.contains(current.id)&&chronological(current,row);
        if(!valid||!used.add(row.id)){complete=false;break;}
        if(backwards){chain.insert(0,row);}else{chain.add(row);}
      }
      if(chain.length>=12)complete=false;
    }
    final related=<int>{for(final row in chain)...row.related,
      for(final row in chain)...row.prequels,for(final row in chain)...row.sequels}..removeAll(used);
    return OfficialAnimeStructure._(seed.id,chain,related,complete);
  }

  bool corroborates(ExtensionDetail detail){
    if(!seed.exactTitle(detail.title))return false;
    final counts=<int>{if(seed.finished&&seed.count!=null)seed.count!,if(seed.airing&&seed.knownCount>0)seed.knownCount};
    if(seed.id==root.id&&complete&&releases.every((r)=>r.finished&&r.count!=null)){
      counts.add(releases.fold<int>(0,(sum,r)=>sum+r.count!));
    }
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
    if(!complete||!root.aliases.any((a)=>[tmdb.title,tmdb.originalTitle]
        .any((t)=>SeasonTitle.key(t)==SeasonTitle.key(a)))||root.date==null||root.date!=tmdb.releaseDate)return result;
    var cursor=0;
    for(var i=0;i<seasons.length&&cursor<releases.length;i++){
      final season=seasons[i],target=counts[season];
      final date=dates[season]??(i==0?tmdb.releaseDate:null);
      if(target==null||target<=0||date==null||releases[cursor].date!=date)break;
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
  static Future<OfficialAnimeStructure> load(OfficialInstallment seed,InstallmentLoader fetch,
      {required bool Function() current})async{
    final nodes=<int,OfficialInstallment>{seed.id:seed},seen=<int>{seed.id};
    final queue=<OfficialInstallment>[seed],clock=Stopwatch()..start();
    for(var i=0;i<queue.length&&seen.length<12&&current();i++){
      final row=queue[i];
      for(final id in {...row.prequels,...row.sequels}){
        if(!current()||seen.length>=12||clock.elapsed>const Duration(seconds:15))break;
        if(!seen.add(id))continue;
        try{
          final node=await fetch(id);
          if(!current())break;
          if(node==null||node.id!=id)continue;
          nodes[id]=node;
          if(OfficialAnimeStructure.compatible(seed,node))queue.add(node);
        }catch(_){}
      }
    }
    return OfficialAnimeStructure.build(seed,nodes.values);
  }
}
