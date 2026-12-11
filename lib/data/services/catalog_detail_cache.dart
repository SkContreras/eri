import 'dart:collection';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';

/// Retain only details accepted by the identity engine. The cache is transient,
/// bounded, and keyed by runtime identity, never by URL alone.
class CatalogDetailCache {
  CatalogDetailCache({DateTime Function()? clock}):_clock=clock??DateTime.now;
  static final shared=CatalogDetailCache();
  static const maxEntries=12,maxUnits=512*1024;
  final DateTime Function() _clock;
  final _entries=LinkedHashMap<(ExtensionService,String),
    ({ExtensionDetail detail,DateTime at,Duration ttl,int units})>();
  int _units=0;

  void _remove((ExtensionService,String) key){
    final old=_entries.remove(key);
    if(old!=null)_units-=old.units;
  }
  void clear(){revision++;_entries.clear();_units=0;}
  int revision=0;
  void invalidatePackage(String package){
    revision++;
    for(final key in _entries.keys.toList()){
      if(key.$1.extension.package==package)_remove(key);
    }
  }
  void retainRuntimes(Iterable<ExtensionService> runtimes){
    final active=Set<ExtensionService>.identity()..addAll(runtimes);
    for(final key in _entries.keys.toList()){
      if(!active.contains(key.$1))_remove(key);
    }
  }
  void _expire(){
    final now=_clock();
    for(final key in _entries.keys.toList()){
      final row=_entries[key]!,age=now.difference(row.at);
      if(age.isNegative||age>=row.ttl)_remove(key);
    }
  }
  ExtensionDetail? read(ExtensionService runtime,String url){
    _expire();
    if(!runtime.isAvailable||runtime.extension.nsfw)return null;
    final key=(runtime,url),hit=_entries.remove(key);
    if(hit==null)return null;
    _entries[key]=hit;
    return hit.detail;
  }
  void put(ExtensionService runtime,String url,ExtensionDetail detail,{required bool finished}){
    if(!runtime.isAvailable||runtime.extension.nsfw)return;
    // Bound the actual serialized payload (including nested headers, related
    // titles and playlist entries) without retaining the serialization.
    int units;
    try{
      units=_cost(detail.toJson())+url.length;
    }catch(_){return;}
    if(units>maxUnits)return;
    _expire();
    final key=(runtime,url);
    _remove(key);
    _entries[key]=(detail:detail,at:_clock(),ttl:finished?const Duration(minutes:10):
      const Duration(minutes:2),units:units);
    _units+=units;
    while(_entries.length>maxEntries||_units>maxUnits)_remove(_entries.keys.first);
  }
  static int _cost(Object? value){
    if(value is String)return 24+2*value.length;
    if(value is Map)return 64+value.entries.fold<int>(0,(n,e)=>n+_cost(e.key)+_cost(e.value));
    if(value is Iterable)return 32+value.fold<int>(0,(n,e)=>n+_cost(e));
    // Generated toJson may contain nested model instances.
    if(value is ExtensionEpisodeGroup)return _cost(value.toJson());
    if(value is ExtensionEpisode)return _cost(value.toJson());
    if(value is ExtensionListItem)return _cost(value.toJson());
    return 32;
  }
}
