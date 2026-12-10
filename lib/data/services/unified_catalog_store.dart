import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/extension.dart';

/// Derived catalog records are local, bounded and versioned. No credentials,
/// private history or stream URLs are used as online metadata queries.
abstract final class UnifiedCatalogStore {
  static const bindingsKey='sameeri.catalog.v1.bindings';
  static const seriesKey='sameeri.catalog.v1.series';
  static const preferencesKey='sameeri.catalog.v1.preferences';
  // v1 counted URL opens as successes. Do not relabel that legacy data
  // as measured advancing playback in the new model.
  static const qualityKey='sameeri.catalog.v2.quality';
  static const legacyQualityKey='sameeri.catalog.v1.quality';
  static const equivalencesKey='sameeri.catalog.v1.equivalences';
  static const timelinesKey='sameeri.catalog.v1.timelines';
  static List<EpisodeTimelineBinding> timelines(int root){
    final raw=_map(timelinesKey)[root.toString()];
    if(raw is! List<Object?>||raw.length>500)return const [];
    return raw.map(EpisodeTimelineBinding.decode).whereType<EpisodeTimelineBinding>().toList();
  }
  static Future<bool> saveTimelines(OfficialAnimeStructure graph,List<EpisodeTimelineBinding> rows,
      Iterable<CatalogSourceDetail> sources)async{
    if(rows.length>500)return false;
    final byKey={for(final source in sources)source.key:source};
    for(var i=0;i<rows.length;i++){
      final b=rows[i],source=byKey[(package:rows[i].package,url:rows[i].detailUrl)];
      final release=graph.releases.where((r)=>r.id==b.key.releaseId).firstOrNull;
      if(source==null||release==null||!b.matches(source.package,source.version,source.url)||
        UnifiedEpisodeCatalog.identify(graph,source)==null||!b.validatesDetail(source.detail)||
        (b.key.number>0&&(release.count==null||b.key.number>release.count!))||
        b.segments.map((s)=>catalogAudio(source.detail.episodes![s.group])).toSet().length!=1)return false;
      for(var j=0;j<i;j++){if(b.conflicts(rows[j]))return false;}
    }
    final all=_map(timelinesKey),key=graph.root.id.toString();
    all.remove(key);if(rows.isNotEmpty)all[key]=rows.map((r)=>r.toJson()).toList();
    while(all.length>100)all.remove(all.keys.first);
    try{await JiruHubStorage.settings.put(timelinesKey,all);changes.bump();return true;}catch(_){return false;}
  }
  static final changes=ValueNotifierBridge();
  static Map<String,Object?> _map(String key){
    try{
      final raw=JiruHubStorage.settings.get(key);
      if(raw is Map<Object?,Object?>)return {for(final e in raw.entries)if(e.key is String)e.key as String:e.value};
    }catch(_){}
    return {};
  }
  static String destination(String package,String url)=>jsonEncode([package,url]);
  static String _equivalenceKey(int root,int tmdb)=>jsonEncode([root,tmdb]);
  static List<OfficialEpisodeEquivalence> equivalences(OfficialAnimeStructure? graph,TMDBDetail? tmdb){
    if(graph==null||tmdb==null)return const [];
    final raw=_map(equivalencesKey)[_equivalenceKey(graph.root.id,tmdb.id)];
    if(raw is! List<Object?>)return const [];
    final rows=raw.map(OfficialEpisodeEquivalence.decode).whereType<OfficialEpisodeEquivalence>().toList();
    return rows.length==raw.length&&validEquivalences(graph,tmdb,rows)?rows:const [];
  }
  static bool validEquivalences(OfficialAnimeStructure graph,TMDBDetail tmdb,List<OfficialEpisodeEquivalence> rows){
    if(rows.length>graph.releases.length||rows.any((r)=>r.tmdbId!=tmdb.id||!graph.releases.any((a)=>a.id==r.anilistId)))return false;
    if(rows.map((r)=>r.anilistId).toSet().length!=rows.length)return false;
    final mapped=graph.placements(tmdb,equivalences:rows);
    return rows.every((r)=>mapped[r.anilistId]==(season:r.season,firstEpisode:r.firstEpisode,count:r.count));
  }
  static Future<bool> saveEquivalences(OfficialAnimeStructure graph,TMDBDetail tmdb,List<OfficialEpisodeEquivalence> rows)async{
    if(!validEquivalences(graph,tmdb,rows))return false;
    final all=_map(equivalencesKey),key=_equivalenceKey(graph.root.id,tmdb.id);
    all.remove(key);
    if(rows.isNotEmpty)all[key]=rows.map((r)=>r.toJson()).toList();
    while(all.length>200){all.remove(all.keys.first);}
    try{await JiruHubStorage.settings.put(equivalencesKey,all);changes.bump();return true;}catch(_){return false;}
  }
  static Map<Object?,Object?>? _binding(String package,String url){
    return _bindingValue(package,_map(bindingsKey)[destination(package,url)]);
  }
  static Map<Object?,Object?>? _bindingValue(String package,Object? raw){
    if(raw is! Map<Object?,Object?>||raw['conflict']==true)return null;
    final installed=ExtensionUtils.runtimes[package];
    if(installed!=null&&raw['version']!=installed.extension.version)return null;
    return raw;
  }
  static int? rootFor(String package,String url){
    final raw=_binding(package,url);
    if(raw==null)return null;
    final id=raw['root'];
    return id is int&&id>0?id:null;
  }
  static int? releaseFor(String package,String url){
    final raw=_binding(package,url);
    if(raw==null)return null;
    final id=raw['release'];
    return id is int&&id>0?id:null;
  }
  static Map<int,({int root,String title})> seriesIndex(Iterable<Map<dynamic,dynamic>> media){
    final result=<int,({int root,String title})>{};
    final conflicts=<int>{};
    void add(int id,int root,String title){
      if(conflicts.contains(id))return;
      final previous=result[id];
      if(previous!=null&&previous.root!=root){result.remove(id);conflicts.add(id);return;}
      result[id]=(root:root,title:title);
    }
    for(final entry in _map(seriesKey).entries){
      final id=int.tryParse(entry.key),value=entry.value;
      if(id==null||value is! Map<Object?,Object?>||value['conflict']==true||
        value['root'] is! int||value['title'] is! String||value['at'] is! int)continue;
      if(DateTime.now().millisecondsSinceEpoch-(value['at'] as int)>const Duration(days:90).inMilliseconds)continue;
      add(id,value['root'] as int,value['title'] as String);
    }
    final rows=media.map(OfficialInstallment.decode).whereType<OfficialInstallment>().toList();
    final visited=<int>{};
    for(final row in rows.take(400)){
      if(!row.regular||!visited.add(row.id))continue;
      final graph=OfficialAnimeStructure.build(row,rows);
      if(!graph.complete||graph.releases.length<2)continue;
      for(final release in graph.releases){
        visited.add(release.id);add(release.id,graph.root.id,graph.root.title);
      }
    }
    return result;
  }
  static Map<CatalogSourceKey,({int root,int release,String title})> destinationIndex(){
    final result=<CatalogSourceKey,({int root,int release,String title})>{};
    for(final entry in _map(bindingsKey).entries){
      try{
        final key=jsonDecode(entry.key),value=entry.value;
        if(key is! List<Object?>||key.length!=2||key[0] is! String||key[1] is! String||
          value is! Map<Object?,Object?>||value['conflict']==true||value['root'] is! int||
          value['release'] is! int||value['title'] is! String)continue;
        final package=key[0] as String,url=key[1] as String;
        final runtime=ExtensionUtils.runtimes[package];
        if(runtime!=null&&value['version']!=runtime.extension.version)continue;
        result[(package:package,url:url)]=(root:value['root'] as int,release:value['release'] as int,
          title:value['title'] as String);
      }catch(_){}
    }
    return result;
  }

  /// Collapse only verified duplicate anime rows. Keep the original database
  /// rows and their dates; unverified identities/manga are never collapsed.
  static List<T> collapse<T>(Iterable<T> rows,{required ExtensionType Function(T) type,
      required CatalogSourceKey Function(T) source}){
    final index=destinationIndex(),seen=<int>{},result=<T>[];
    for(final row in rows){
      final root=type(row)==ExtensionType.bangumi?index[source(row)]?.root:null;
      if(root==null||seen.add(root))result.add(row);
    }
    return result;
  }
  static CatalogSourceKey playableDestination(String package,String url){
    final origin=(package:package,url:url);
    if(SearchSourceAccess.canOpen(package))return origin;
    final index=destinationIndex(),binding=index[origin];
    if(binding==null)return origin;
    final rows=index.entries.where((e)=>e.value.root==binding.root&&SearchSourceAccess.canOpen(e.key.package)).toList();
    rows.sort((a,b){
      final ap=a.value.release==binding.release,bp=b.value.release==binding.release;
      if(ap!=bp)return ap?-1:1;
      return a.key.package.compareTo(b.key.package);
    });
    return rows.firstOrNull?.key??origin;
  }
  static List<({String url,int release})> knownSources(int root,String package){
    final result=<({String url,int release})>[];
    // Read one snapshot. Calling _binding for every key copied the entire
    // persisted map repeatedly, even though only twelve matches are returned.
    final bindings=_map(bindingsKey);
    for(final key in bindings.keys){
      try{
        final decoded=jsonDecode(key);
        if(decoded is! List<Object?>||decoded.length!=2||decoded.first!=package||decoded[1] is! String)continue;
        final url=decoded[1] as String;
        final raw=_bindingValue(package,bindings[destination(package,url)]);
        if(raw!=null&&raw['root']==root&&raw['release'] is int)result.add((url:url,release:raw['release'] as int));
        if(result.length==12)break;
      }catch(_){}
    }
    return result;
  }
  static Future<void> remember(UnifiedEpisodeCatalog catalog)async{
    if(!catalog.structure.complete)return;
    final all=_map(bindingsKey);
    final seen=<String>{};
    for(final episode in catalog.episodes){
      for(final d in episode.destinations){
        final key=destination(d.source.package,d.source.url);
        if(!seen.add(key))continue;
        final release=UnifiedEpisodeCatalog.identify(catalog.structure,d.source);
        if(release==null)continue;
        final old=all[key];
        final conflict=old is Map<Object?,Object?>&&(old['conflict']==true||
          old['version']==d.source.version&&(old['root']!=catalog.structure.root.id||old['release']!=release.id));
        all.remove(key);
        all[key]=conflict?{'conflict':true}:{'root':catalog.structure.root.id,'release':release.id,
          'version':d.source.version,'title':catalog.structure.root.title};
      }
    }
    while(all.length>3000){all.remove(all.keys.first);}
    final series=_map(seriesKey);
    for(final release in catalog.structure.releases){
      final key=release.id.toString(),old=series[key];
      final conflict=old is Map<Object?,Object?>&&(old['conflict']==true||old['root']!=catalog.structure.root.id);
      series.remove(key);
      series[key]=conflict?{'conflict':true}:{'root':catalog.structure.root.id,
        'title':catalog.structure.root.title,'at':DateTime.now().millisecondsSinceEpoch};
    }
    while(series.length>3000){series.remove(series.keys.first);}
    try{await JiruHubStorage.settings.put(bindingsKey,all);await JiruHubStorage.settings.put(seriesKey,series);changes.bump();}catch(_){}
  }

  static SourcePreference preference(int? root){
    final all=_map(preferencesKey),raw=(root==null?null:all['$root'])??all['global'];
    if(raw is! Map<Object?,Object?>)return const SourcePreference();
    final mode=SourceMode.values.where((m)=>m.name==raw['mode']).firstOrNull??SourceMode.auto;
    final audio=CatalogAudio.values.where((a)=>a.name==raw['audio']).firstOrNull;
    return SourcePreference(mode:mode,package:raw['package'] is String?raw['package'] as String:null,audio:audio,edition:EpisodeEdition.values.where((e)=>e.name==raw['edition']).firstOrNull,recover:raw['recover']==true);
  }
  static Future<void> savePreference(int? root,SourcePreference preference)async{
    final all=_map(preferencesKey),key=root==null?'global':'$root';
    all.remove(key);
    all[key]={'mode':preference.mode.name,'package':preference.package,'audio':preference.audio?.name,'edition':preference.edition?.name,'recover':preference.recover};
    while(all.length>1000){all.remove(all.keys.first);}
    try{await JiruHubStorage.settings.put(preferencesKey,all);changes.bump();}catch(_){}
  }

  static const qualityProbeKey='sameeri.catalog.quality.probe';
  static const qualityLearningKey='sameeri.catalog.quality.learning';
  static bool get qualityProbeEnabled {
    try{return JiruHubStorage.settings.get(qualityProbeKey)!=false;}catch(_){return true;}
  }
  static bool get qualityLearningEnabled {
    try{return JiruHubStorage.settings.get(qualityLearningKey)!=false;}catch(_){return true;}
  }
  static Future<void> _qualityTail=Future<void>.value();
  static Future<void> _qualityWrite(Future<void> Function() work){
    final next=_qualityTail.then((_)=>work()).catchError((Object _){});
    _qualityTail=next;return next;
  }
  static int _qualityEpoch=0;
  static int get qualityEpoch=>_qualityEpoch;
  static Future<void> useGlobalPreference(int root)async{
    final all=_map(preferencesKey);all.remove(root.toString());
    try{await JiruHubStorage.settings.put(preferencesKey,all);changes.bump();}catch(_){}
  }
  static Future<void> setQualityLearning(bool value)async{
    ++_qualityEpoch;
    await _qualityWrite(()=>JiruHubStorage.settings.put(qualityLearningKey,value));
  }
  static Future<void> clearQuality()async{
    ++_qualityEpoch;
    await _qualityWrite(()async{await JiruHubStorage.settings.delete(qualityKey);
      await JiruHubStorage.settings.delete(legacyQualityKey);changes.bump();});
  }
  static String _qualityKey(String package,String version,{String? server})=>jsonEncode([
    package,version,if(server!=null&&server.trim().isNotEmpty)sha256.convert(utf8.encode(server.trim())).toString(),
  ]);
  static SourceObservation observation(String package,String version,{String? server}){
    if(!qualityLearningEnabled)return const SourceObservation();
    return SourceObservation.decode(_map(qualityKey)[_qualityKey(package,version,server:server)])
      .fresh(DateTime.now().millisecondsSinceEpoch);
  }
  static Future<void> recordQuality(String package,String version,PlaybackQualityResult sample,
      {String? server,bool provider=true,int? epoch}){
    final generation=epoch??_qualityEpoch;
    if(!qualityLearningEnabled||generation!=_qualityEpoch)return Future<void>.value();
    return _qualityWrite(()async{
      if(!qualityLearningEnabled||generation!=_qualityEpoch)return;
      final all=_map(qualityKey),now=DateTime.now().millisecondsSinceEpoch;
      final keys=<String>{
        if(provider)_qualityKey(package,version),
        if(server!=null&&server.trim().isNotEmpty)_qualityKey(package,version,server:server),
      };
      for(final key in keys){
        final previous=SourceObservation.decode(all.remove(key)).fresh(now);
        all[key]=previous.record(sample,now).toJson();
      }
      // Version-scoped numeric aggregates only; no episode/stream URLs or
      // tokens, no transfer to analytics services. Bound old server entries.
      all.removeWhere((_,value)=>SourceObservation.decode(value).fresh(now).updatedAt==0);
      while(all.length>500){all.remove(all.keys.first);}
      await JiruHubStorage.settings.put(qualityKey,all);
      changes.bump();
    });
  }
  static Future<void> observe(String package,String version,{required bool success,int? height,int? startMs})=>
    recordQuality(package,version,PlaybackQualityResult(success:success,failed:!success,height:height,startMs:startMs));

}

/// A cheap generation for callers caching projections; does not require
/// initializing storage in isolated catalog tests.
class ValueNotifierBridge {
  int value=0;
  void bump(){value++;}
}
