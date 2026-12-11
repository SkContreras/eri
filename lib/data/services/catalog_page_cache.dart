import 'dart:collection';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';

/// A deliberately small, short-lived LRU for first pages. No disk persistence
/// of extension URLs or request headers. Runtime identity is part of the key,
/// including same-version reinstallations.
class CatalogPageCache {
  CatalogPageCache({DateTime Function()? clock}):_clock=clock??DateTime.now;
  static final shared=CatalogPageCache();
  final DateTime Function() _clock;
  static const maxEntries=12,maxRows=600,maxUnits=512*1024;
  final _entries=LinkedHashMap<(ExtensionService,String),
    ({DateTime at,List<ExtensionListItem> rows,int units})>();
  int _rows=0,_units=0;

  void _remove((ExtensionService,String) key){
    final old=_entries.remove(key);
    if(old!=null){_rows-=old.rows.length;_units-=old.units;}
  }
  void clear(){
    revision++;
    _entries.clear();_rows=0;_units=0;
  }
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
      final age=now.difference(_entries[key]!.at);
      final ttl=key.$2.isEmpty?const Duration(seconds:45):const Duration(minutes:2);
      if(age.isNegative||age>=ttl)_remove(key);
    }
  }
  List<ExtensionListItem>? read(ExtensionService runtime,String query){
    _expire();
    if(runtime.extension.nsfw)return null;
    final key=(runtime,query),hit=_entries.remove(key);
    if(hit==null)return null;
    _entries[key]=hit;
    return hit.rows;
  }

  /// Recover the newest original listing for a known destination without
  /// repeating a search or inventing source evidence from public metadata.
  ExtensionListItem? findByUrl(ExtensionService runtime, String url) {
    _expire();
    DateTime? latest;
    ExtensionListItem? found;
    for (final entry in _entries.entries) {
      if (!identical(entry.key.$1, runtime) ||
          latest != null && !entry.value.at.isAfter(latest)) continue;
      for (final item in entry.value.rows) {
        if (item.url == url) {
          latest = entry.value.at;
          found = item;
          break;
        }
      }
    }
    return found;
  }
  void put(ExtensionService runtime,String query,List<ExtensionListItem> rows){
    if(runtime.extension.nsfw||rows.isEmpty||rows.length>maxRows||query.length>200)return;
    // Account for variable string payloads as well as the row count. This
    // conservative estimate is not a Dart heap measurement.
    var units=query.length+64;
    for(final row in rows){
      units+=128+row.title.length+row.url.length+(row.cover?.length??0)+
        (row.update?.length??0)+(row.releaseDate?.length??0);
      for(final tag in row.tags){units+=tag.length+16;}
      for(final header in row.headers?.entries??const <MapEntry<String,String>>[]){
        units+=header.key.length+header.value.length+32;
      }
      if(units>maxUnits)return;
    }
    _expire();
    final key=(runtime,query);
    _remove(key);
    _entries[key]=(at:_clock(),rows:List.unmodifiable(rows),units:units);
    _rows+=rows.length;_units+=units;
    while(_entries.length>maxEntries||_rows>maxRows||_units>maxUnits){
      _remove(_entries.keys.first);
    }
  }
}
