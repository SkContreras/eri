import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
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
    final raw=_readMap(timelinesKey)[root.toString()];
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
  // Read-only lookups do not need to clone the entire Hive map.
  static Map<Object?,Object?> _readMap(String key){
    try{
      final raw=JiruHubStorage.settings.get(key);
      if(raw is Map<Object?,Object?>)return raw;
    }catch(_){}
    return const {};
  }
  static String destination(String package,String url)=>jsonEncode([package,url]);
  static String _equivalenceKey(int root,int tmdb)=>jsonEncode([root,tmdb]);
  static List<OfficialEpisodeEquivalence> equivalences(OfficialAnimeStructure? graph,TMDBDetail? tmdb){
    if(graph==null||tmdb==null)return const [];
    final raw=_readMap(equivalencesKey)[_equivalenceKey(graph.root.id,tmdb.id)];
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
  static Map<Object?,Object?>? _binding(String package,String url,{String? title}){
    final raw=_readMap(bindingsKey)[destination(package,url)];
    if(raw is! Map<Object?,Object?>||raw['conflict']==true)return null;
    final version=ExtensionUtils.runtimes[package]?.extension.version;
    if(version!=null&&raw['version']!=version&&!matchesFreshTitle(raw,title))return null;
    return raw;
  }

  static bool matchesFreshTitle(Map<Object?,Object?> raw,String? title){
    final saved=raw['sourceTitle']??raw['title'];
    if(saved is! String||title==null||title.trim().isEmpty)return false;
    return AnimeTitleEvidence.variant(saved).isNotEmpty&&
      AnimeTitleEvidence.variant(saved)==AnimeTitleEvidence.variant(title)&&
      AnimeTitleEvidence.emphasis(saved)==AnimeTitleEvidence.emphasis(title);
  }

  /// A stale URL is a revalidation target, never an automatic redirect.
  /// Publish the new version only after a fresh extraction at the same URL.
  static Future<void> revalidate(String package,String url,ExtensionDetail detail){
    final version=ExtensionUtils.runtimes[package]?.extension.version;
    final key=destination(package,url);
    final pending=_readMap(bindingsKey)[key];
    if(version==null||pending is! Map||pending['conflict']==true||
       pending['version']==version)return Future.value();
    final next=_rememberTail.then((_)async{
      if(ExtensionUtils.runtimes[package]?.extension.version!=version)return;
      final all=_map(bindingsKey),row=all[key];
      if(row is! Map||row['version']!=pending['version']||row['release']!=pending['release']||
          row['conflict']==true)return;
      if(!matchesFreshTitle(row,detail.title)||
        detail.anilistId!=null&&detail.anilistId!=row['release'])return;
      all[key]={...row,'version':version,'sourceTitle':detail.title};
      await JiruHubStorage.settings.put(bindingsKey,all);changes.bump();
    });
    return _rememberTail=next.catchError((Object _){});
  }
  static int? rootFor(String package,String url){
    final raw=_binding(package,url);
    if(raw==null)return null;
    final id=raw['root'];
    return id is int&&id>0?id:null;
  }
  static int? releaseFor(String package,String url,{String? title}){
    final raw=_binding(package,url,title:title);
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
    final now=DateTime.now().millisecondsSinceEpoch;
    for(final entry in _readMap(seriesKey).entries){
      final id=entry.key is String?int.tryParse(entry.key as String):null,value=entry.value;
      if(id==null||value is! Map<Object?,Object?>||value['conflict']==true||
        value['root'] is! int||value['title'] is! String||value['at'] is! int)continue;
      if(now-(value['at'] as int)>const Duration(days:90).inMilliseconds)continue;
      add(id,value['root'] as int,value['title'] as String);
    }
    final rows=media.map(OfficialInstallment.decode).whereType<OfficialInstallment>().toList();
    final visited=<int>{};
    final byId = {for (final row in rows) row.id: row};
    for(final row in rows.take(400)){
      if(!row.regular||!visited.add(row.id))continue;
      final graph=OfficialAnimeStructure.buildIndexed(row, byId);
      if(!graph.complete||graph.releases.length<2)continue;
      for(final release in graph.releases){
        visited.add(release.id);add(release.id,graph.root.id,graph.root.title);
      }
    }
    return result;
  }
  static Map<CatalogSourceKey,({int root,int release,String title})> destinationIndex(){
    final result=<CatalogSourceKey,({int root,int release,String title})>{};
    for(final entry in _readMap(bindingsKey).entries){
      try{
        if(entry.key is! String)continue;
        final key=jsonDecode(entry.key as String),value=entry.value;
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

  /// Collapse only verified copies of the same release. A series root can
  /// contain several independent progress records.
  static List<T> collapse<T>(Iterable<T> rows,{required ExtensionType Function(T) type,
      required CatalogSourceKey Function(T) source}){
    final seen = <int>{}, result = <T>[];
    for (final row in rows) {
      final key = source(row);
      final release = type(row) == ExtensionType.bangumi
          ? releaseFor(key.package, key.url) : null;
      if (release == null || seen.add(release)) result.add(row);
    }
    return result;
  }

  // Index destinations once per stored map, independent of installed
  // extensions. Check permissions, runtime versions and availability at use.
  static Map<Object?, Object?>? _indexedBindings;
  static int _indexedLength = 0;
  static Map<int, List<CatalogSourceKey>> _byRelease = const {};

  static List<CatalogSourceKey> sourcesForRelease(int release) {
    final bindings = _readMap(bindingsKey);
    if (!identical(bindings, _indexedBindings) || _indexedLength != bindings.length) {
      final rows = <int, List<CatalogSourceKey>>{};
      for (final entry in bindings.entries) {
        final raw = entry.value;
        if (raw is! Map || raw['conflict'] == true || entry.key is! String) continue;
        final id = raw['release'];
        if (id is! int || id <= 0) continue;
        try {
          final key = jsonDecode(entry.key as String);
          if (key case [final String package, final String url]) {
            (rows[id] ??= []).add((package: package, url: url));
          }
        } on FormatException {
          // Ignore individual invalid legacy keys.
        }
      }
      for (final group in rows.values) {
        group.sort((a, b) {
          final order = a.package.compareTo(b.package);
          return order != 0 ? order : a.url.compareTo(b.url);
        });
      }
      _indexedBindings = bindings;
      _indexedLength = bindings.length;
      _byRelease = rows;
    }
    return [
      for (final key in _byRelease[release] ?? const <CatalogSourceKey>[])
        if (releaseFor(key.package, key.url) == release) key,
    ];
  }

  static CatalogSourceKey playableDestination(
    String package, String url, {
    bool sameReleaseOnly = true,
    int? releaseId,
    Map<CatalogSourceKey, int> linkedIds = const {},
  }) {
    bool available(String source) =>
        SearchSourceAccess.canOpen(source, requireAvailable: true);
    final origin = (package: package, url: url);
    if (available(package)) return origin;
    final id = releaseId ?? linkedIds[origin] ?? releaseFor(package, url);
    if (id == null || id <= 0) return origin;
    for (final candidate in sourcesForRelease(id)) {
      if ((linkedIds[candidate] ?? id) == id && available(candidate.package)) {
        return candidate;
      }
    }
    // Old callers can still pass sameReleaseOnly. A different season is
    // never a valid replacement for an identified title.
    return origin;
  }

  static List<({String url,int release})> knownSources(int root,String package)=>
      knownSourcesByPackage(root,[package])[package]??const [];

  /// One scan for all requested packages, retaining the original per-source
  /// order and twelve-result limit. Recheck old versions at extraction.
  static Map<String,List<({String url,int release})>> knownSourcesByPackage(
      int root,Iterable<String> packages,{bool recheck=false}){
    final requested=packages.toSet();
    final result=<String,List<({String url,int release})>>{};
    if(requested.isEmpty)return result;
    final bindings=_readMap(bindingsKey);
    for(final key in bindings.keys.whereType<String>()){
      try{
        final decoded=jsonDecode(key);
        if(decoded is! List<Object?>||decoded.length!=2||decoded.first is! String||decoded[1] is! String)continue;
        final package=decoded.first as String,url=decoded[1] as String;
        if(!requested.contains(package))continue;
        final rows=result.putIfAbsent(package,()=>[]);
        if(rows.length>=12)continue;
        final raw=bindings[destination(package,url)];
        if(raw is Map&&raw['conflict']!=true&&raw['root']==root&&raw['release'] is int){
          final version=ExtensionUtils.runtimes[package]?.extension.version;
          if(version!=null&&raw['version']!=version&&
            (!recheck||(raw['sourceTitle']??raw['title']) is! String))continue;
          rows.add((url:url,release:raw['release'] as int));
          if(rows.length==12)requested.remove(package);
          if(requested.isEmpty)break;
        }
      }catch(_){}
    }
    return result;
  }
  static Future<void> _rememberTail=Future<void>.value();
  static Future<void> remember(UnifiedEpisodeCatalog catalog){
    final next=_rememberTail.then((_)=>_remember(catalog));
    _rememberTail=next.catchError((Object _){});
    return next;
  }
  static Future<void> _remember(UnifiedEpisodeCatalog catalog)async{
    if(!catalog.structure.complete)return;
    final all=_map(bindingsKey);
    var bindingsChanged=false;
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
        final next=conflict?{'conflict':true}:{'root':catalog.structure.root.id,'release':release.id,
          'version':d.source.version,'title':catalog.structure.root.title,'sourceTitle':d.source.detail.title};
        if(old is Map&&old.length==next.length&&next.entries.every((e)=>old[e.key]==e.value))continue;
        all.remove(key);
        all[key]=next;
        bindingsChanged=true;
      }
    }
    while(all.length>3000){all.remove(all.keys.first);bindingsChanged=true;}
    final series=_map(seriesKey);
    var seriesChanged=false;
    final now=DateTime.now().millisecondsSinceEpoch;
    for(final release in catalog.structure.releases){
      final key=release.id.toString(),old=series[key];
      final conflict=old is Map<Object?,Object?>&&(old['conflict']==true||old['root']!=catalog.structure.root.id);
      if(old is Map&&(
        conflict&&old['conflict']==true||
        !conflict&&old['root']==catalog.structure.root.id&&old['title']==catalog.structure.root.title&&
          old['at'] is int&&now-(old['at'] as int)>=0&&now-(old['at'] as int)<const Duration(days:1).inMilliseconds
      ))continue;
      series.remove(key);
      series[key]=conflict?{'conflict':true}:{'root':catalog.structure.root.id,
        'title':catalog.structure.root.title,'at':now};
      seriesChanged=true;
    }
    while(series.length>3000){series.remove(series.keys.first);seriesChanged=true;}
    var persisted=false;
    try{
      if(bindingsChanged){
        await JiruHubStorage.settings.put(bindingsKey,all);
        persisted=true;
      }
      if(seriesChanged){
        await JiruHubStorage.settings.put(seriesKey,series);
        persisted=true;
      }
    }catch(_){}finally{
      if(persisted)changes.bump();
    }
  }

  /// Home and related works often have just the installment ID. Reuse the
  /// same verified series preference as Discover and the episode selector.
  static SourcePreference preferenceForRelease(int? id) {
    if (id == null || id <= 0) return preference(null);
    final saved = _readMap(seriesKey)[id.toString()];
    if (saved is Map && saved['conflict'] != true &&
        saved['root'] is int && saved['at'] is int) {
      final age = DateTime.now().millisecondsSinceEpoch - (saved['at'] as int);
      final root = saved['root'] as int;
      if (root > 0 && age >= 0 && age <= const Duration(days: 90).inMilliseconds) {
        return preference(root);
      }
    }
    return preference(id);
  }

  static SourcePreference preference(int? root){
    final all=_readMap(preferencesKey),raw=(root==null?null:all['$root'])??all['global'];
    if(raw is! Map<Object?,Object?>)return const SourcePreference();
    final mode=SourceMode.values.where((m)=>m.name==raw['mode']).firstOrNull??SourceMode.auto;
    final audio=CatalogAudio.values.where((a)=>a.name==raw['audio']).firstOrNull;
    return SourcePreference(mode:mode,package:raw['package'] is String?raw['package'] as String:null,audio:audio,edition:EpisodeEdition.values.where((e)=>e.name==raw['edition']).firstOrNull,recover:raw['recover']!=false);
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
    return SourceObservation.decode(_readMap(qualityKey)[_qualityKey(package,version,server:server)])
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
class ValueNotifierBridge extends ValueNotifier<int> {
  ValueNotifierBridge():super(0);
  void bump(){value++;}
}
