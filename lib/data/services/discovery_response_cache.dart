import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:hive/hive.dart';

/// Disposable remote metadata on disk. The index consists only of Hive keys:
/// no response bodies are hydrated when opening the cache.
class DiscoveryResponseCache {
  DiscoveryResponseCache(this.box) {
    for(final key in box.keys.whereType<String>()){
      final parts=key.split('|');
      if(parts.length!=5||!const {'r','m'}.contains(parts.first))continue;
      final at=int.tryParse(parts[2]),until=int.tryParse(parts[3]),size=int.tryParse(parts[4]);
      if(at==null||until==null||size==null||size<0)continue;
      final id=parts[0]+'|'+parts[1];
      final entry=(key:key,at:at,until:until,size:size);
      final old=_entries[id];
      if(old==null||at>=old.at){
        if(old!=null)_orphans.add(old.key);
        _entries[id]=entry;
      }else{_orphans.add(key);}
    }
  }
  final LazyBox<dynamic> box;
  static const maxEntries=500,maxBytes=12*1024*1024,maxEntryBytes=512*1024;
  final _entries=<String,({String key,int at,int until,int size})>{};
  final _orphans=<String>[];
  Future<void> _tail=Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() action){
    final future=_tail.then((_)=>action());
    _tail=future.then<void>((_) {},onError:(Object _,StackTrace __){});
    return future;
  }
  static String _id(String key)=> (key.startsWith('sameeri.discovery.v3.rec.')?'r':'m')+'|'+sha256.convert(utf8.encode(key)).toString();

  Future<Map?> read(String key,DateTime now)=>_serial(()async{
    final entry=_entries[_id(key)];
    if(entry==null||entry.at>now.millisecondsSinceEpoch||entry.until<=now.millisecondsSinceEpoch)return null;
    try{
      final raw=await box.get(entry.key);
      return raw is String?{'at':entry.at,'data':jsonDecode(raw)}:null;
    }catch(_){return null;}
  });

  Future<bool> put(String key,Map saved,Duration retention,{bool Function()? allowed})=>_serial(()async{
    if(allowed?.call()==false)return false;
    final at=saved['at'];
    if(at is! int)return false;
    final payload=jsonEncode(saved['data']);
    final size=utf8.encode(payload).length;
    if(size>maxEntryBytes)return false;
    final id=_id(key),old=_entries[id],until=at+retention.inMilliseconds;
    if(old!=null&&old.at>at)return true;
    final storageKey='$id|$at|$until|$size';
    await box.put(storageKey,payload);
    _entries[id]=(key:storageKey,at:at,until:until,size:size);
    if(old!=null&&old.key!=storageKey)await box.delete(old.key);
    await _prune(DateTime.now());
    return true;
  });

  Future<void> _prune(DateTime now)async{
    final timestamp=now.millisecondsSinceEpoch;
    final remove=<String>[..._orphans];
    _orphans.clear();
    _entries.removeWhere((_,entry){
      final expired=entry.at>timestamp||entry.until<=timestamp;
      if(expired)remove.add(entry.key);
      return expired;
    });
    var total=_entries.values.fold<int>(0,(n,e)=>n+e.size);
    if(_entries.length>maxEntries||total>maxBytes){
      final ordered=_entries.entries.toList()..sort((a,b)=>a.value.at.compareTo(b.value.at));
      for(final entry in ordered){
        if(_entries.length<=maxEntries&&total<=maxBytes)break;
        total-=entry.value.size;
        _entries.remove(entry.key);
        remove.add(entry.value.key);
      }
    }
    if(remove.isNotEmpty)await box.deleteAll(remove);
  }

  Future<void> prune()=>_serial(()=>_prune(DateTime.now()));

  Future<void> clearScope(bool recommendation)=>_serial(()async{
    final prefix=recommendation?'r|':'m|';
    final keys=box.keys.whereType<String>().where((key)=>key.startsWith(prefix)).toList();
    _entries.removeWhere((key,_)=>key.startsWith(prefix));
    _orphans.removeWhere((key)=>key.startsWith(prefix));
    if(keys.isNotEmpty)await box.deleteAll(keys);
  });
}

/// Coalesce work only while it is pending. Failed work remains retryable.
class CacheSingleFlight<K,V> {
  final _pending=<K,Future<V>>{};
  Future<V> run(K key,Future<V> Function() load){
    final existing=_pending[key];
    if(existing!=null)return existing;
    late Future<V> future;
    future=Future<V>.sync(load).whenComplete((){
      if(identical(_pending[key],future))_pending.remove(key);
    });
    _pending[key]=future;
    return future;
  }
}
