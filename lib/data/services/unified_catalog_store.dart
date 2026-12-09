import 'dart:convert';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/extension.dart';

/// Derived catalog records are local, bounded and versioned. No credentials,
/// private history or stream URLs are used as online metadata queries.
abstract final class UnifiedCatalogStore {
  static const bindingsKey='sameeri.catalog.v1.bindings';
  static const preferencesKey='sameeri.catalog.v1.preferences';
  static const qualityKey='sameeri.catalog.v1.quality';
  static final changes=ValueNotifierBridge();
  static Map<String,Object?> _map(String key){
    try{
      final raw=JiruHubStorage.settings.get(key);
      if(raw is Map<Object?,Object?>)return {for(final e in raw.entries)if(e.key is String)e.key as String:e.value};
    }catch(_){}
    return {};
  }
  static String destination(String package,String url)=>jsonEncode([package,url]);
  static Map<Object?,Object?>? _binding(String package,String url){
    final raw=_map(bindingsKey)[destination(package,url)];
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
  static int? rootForRelease(int release){
    final roots=<int>{};
    for(final value in _map(bindingsKey).values){
      if(value is Map<Object?,Object?>&&value['conflict']!=true&&value['release']==release&&value['root'] is int){
        roots.add(value['root'] as int);
      }
    }
    return roots.length==1?roots.single:null;
  }

  static List<({String url,int release})> knownSources(int root,String package){
    final result=<({String url,int release})>[];
    for(final key in _map(bindingsKey).keys){
      try{
        final decoded=jsonDecode(key);
        if(decoded is! List<Object?>||decoded.length!=2||decoded.first!=package||decoded[1] is! String)continue;
        final url=decoded[1] as String,raw=_binding(package,url);
        if(raw!=null&&raw['root']==root&&raw['release'] is int)result.add((url:url,release:raw['release'] as int));
      }catch(_){}
    }
    return result.take(12).toList();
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
    try{await JiruHubStorage.settings.put(bindingsKey,all);changes.bump();}catch(_){}
  }

  static SourcePreference preference(int root){
    final all=_map(preferencesKey),raw=all['$root']??all['global'];
    if(raw is! Map<Object?,Object?>)return const SourcePreference();
    final mode=SourceMode.values.where((m)=>m.name==raw['mode']).firstOrNull??SourceMode.auto;
    final audio=CatalogAudio.values.where((a)=>a.name==raw['audio']).firstOrNull;
    return SourcePreference(mode:mode,package:raw['package'] is String?raw['package'] as String:null,audio:audio);
  }
  static Future<void> savePreference(int? root,SourcePreference preference)async{
    final all=_map(preferencesKey),key=root==null?'global':'$root';
    all.remove(key);
    all[key]={'mode':preference.mode.name,'package':preference.package,'audio':preference.audio?.name};
    while(all.length>1000){all.remove(all.keys.first);}
    try{await JiruHubStorage.settings.put(preferencesKey,all);}catch(_){}
  }

  static String _qualityKey(String package,String version)=>jsonEncode([package,version]);
  static SourceObservation observation(String package,String version){
    final value=SourceObservation.decode(_map(qualityKey)[_qualityKey(package,version)]);
    if(DateTime.now().millisecondsSinceEpoch-value.updatedAt>const Duration(days:30).inMilliseconds)
      return const SourceObservation();
    return value;
  }
  static Future<void> observeHeight(String package,String version,int height)async{
    if(height<=0||height>4320)return;
    final all=_map(qualityKey),key=_qualityKey(package,version),old=observation(package,version);
    if(old.height==height)return;
    all[key]=SourceObservation(height:height,attempts:old.attempts,successes:old.successes,
      startMs:old.startMs,updatedAt:DateTime.now().millisecondsSinceEpoch).toJson();
    try{await JiruHubStorage.settings.put(qualityKey,all);}catch(_){}
  }
  static Future<void> observe(String package,String version,{required bool success,int? height,int? startMs})async{
    final all=_map(qualityKey),key=_qualityKey(package,version);
    final old=observation(package,version);
    final h=height!=null&&height>0&&height<=4320?height:old.height;
    final latency=startMs==null?old.startMs:old.startMs==null?startMs:((old.startMs!*3+startMs)/4).round();
    final value=SourceObservation(height:h,attempts:(old.attempts+1).clamp(0,1000).toInt(),
      successes:(old.successes+(success?1:0)).clamp(0,1000).toInt(),startMs:latency,
      updatedAt:DateTime.now().millisecondsSinceEpoch);
    all.remove(key);all[key]=value.toJson();
    while(all.length>150){all.remove(all.keys.first);}
    try{await JiruHubStorage.settings.put(qualityKey,all);}catch(_){}
  }
}

/// A cheap generation for callers caching projections; does not require
/// initializing storage in isolated catalog tests.
class ValueNotifierBridge {
  int value=0;
  void bump(){value++;}
}
