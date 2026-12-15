import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:jiruhub/data/services/offline_anime_index.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

typedef OfflineIndexStatus=({String? version,int count,int bytes,bool updating,String? error});
abstract final class OfflineAnimeDatabase {
  static const autoKey='sameeri.offlineAnime.auto';
  static const checkKey='sameeri.offlineAnime.checked';
  static const _asset='anime-offline-database.jsonl';
  static const _maxBytes=128*1024*1024;
  static const _api='https://api.github.com/repos/manami-project/anime-offline-database/releases/latest';
  static final status=ValueNotifier<OfflineIndexStatus>((version:null,count:0,bytes:0,updating:false,error:null));
  static OfflineAnimeIndex? _index;
  static Future<void>? _init,_update,_remove;
  static Timer? _timer;
  static Directory get _root=>Directory(p.join(JiruHubDirectory.getDirectory,'anime-offline'));
  static bool get auto{
    try{return JiruHubStorage.settings.get(autoKey)==true;}catch(_){return false;}
  }
  static Future<void> initialize()=>_init??=_load();
  static Future<void> _load()async{
    try{
      final file=File(p.join(_root.path,'active.json'));
      if(!await file.exists())return;
      final raw=jsonDecode(await file.readAsString());
      if(raw is! Map||raw['digest'] is! String||raw['version'] is! String||
        raw['count'] is! int||raw['bytes'] is! int)return;
      final digest=raw['digest'] as String;
      if(!RegExp(r'^[0-9a-f]{64}$').hasMatch(digest))return;
      final dir=Directory(p.join(_root.path,'gen-$digest'));
      if(!await File(p.join(dir.path,'index.json')).exists())return;
      final meta=jsonDecode(await File(p.join(dir.path,'index.json')).readAsString());
      if(meta is! Map||meta['schema']!=OfflineAnimeIndex.schema||meta['count']!=raw['count'])return;
      _index=OfflineAnimeIndex(dir);
      status.value=(version:raw['version'] as String,count:raw['count'] as int,
        bytes:raw['bytes'] as int,updating:false,error:null);
    }catch(_){}
  }
  static Future<OfflineIdentityMatch?> resolve(String title,{int? year,int? count,int? hint,
      String? type,int? verifiedId,Iterable<String> altTitles=const [],int? malId})async{
    await initialize();
    final index=_index;
    final match=index==null?null:await index.resolve(title,year:year,count:count,hint:hint,type:type,verifiedId:verifiedId,altTitles:altTitles,malId:malId);
    return identical(index,_index)?match:null;
  }
  static Future<OfflineAnimeIdentity?> byId(String provider,int id)async{
    await initialize();
    final index=_index;
    final row=index==null?null:await index.byId(provider,id);
    return identical(index,_index)?row:null;
  }
  static Future<void> startAuto()async{
    await initialize();
    _timer?.cancel();
    if(!auto)return;
    _timer=Timer.periodic(const Duration(hours:12),(_)=>unawaited(checkIfDue()));
    unawaited(checkIfDue());
  }
  static Future<void> setAuto(bool value)async{
    await JiruHubStorage.settings.put(autoKey,value);
    if(value){await startAuto();}else{_timer?.cancel();_timer=null;}
  }
  static Future<void> checkIfDue()async{
    if(!auto)return;
    final at=JiruHubStorage.settings.get(checkKey);
    if(at is int&&DateTime.now().millisecondsSinceEpoch-at<const Duration(days:7).inMilliseconds)return;
    await update();
  }
  static Future<void> update(){
    if(_remove!=null)return Future.value();
    final current=_update;
    if(current!=null)return current;
    final job=_downloadAndIndex();
    _update=job;
    return job.whenComplete(()=>_update=null);
  }
  static bool _trusted(Uri uri)=>uri.scheme=='https'&&uri.userInfo.isEmpty&&
    (!uri.hasPort||uri.port==443)&&const {'api.github.com','github.com',
      'release-assets.githubusercontent.com','objects.githubusercontent.com'}.contains(uri.host);
  static Future<HttpClientResponse> _get(HttpClient client,Uri uri)async{
    for(var i=0;i<5;i++){
      if(!_trusted(uri))throw const FormatException('Unexpected download host');
      final req=await client.getUrl(uri).timeout(const Duration(seconds:20));
      req.followRedirects=false;
      req.headers.set('User-Agent','Sameeri-offline-identity/1');
      req.headers.set('Accept',uri.host=='api.github.com'?'application/vnd.github+json':'application/octet-stream');
      final response=await req.close().timeout(const Duration(seconds:30));
      if(response.statusCode>=300&&response.statusCode<400){
        final loc=response.headers.value('location');
        await response.drain<void>();
        if(loc==null)throw const FormatException('Invalid redirect');
        uri=uri.resolve(loc);continue;
      }
      if(response.statusCode!=200){await response.drain<void>();throw HttpException('HTTP ${response.statusCode}');}
      return response;
    }
    throw const FormatException('Too many redirects');
  }
  static Future<List<int>> _read(HttpClientResponse response,int max)async{
    final bytes=<int>[];
    await for(final chunk in response.timeout(const Duration(seconds:30))){
      if(bytes.length+chunk.length>max)throw const FormatException('Metadata too large');
      bytes.addAll(chunk);
    }
    return bytes;
  }
  static Future<void> _downloadAndIndex()async{
    await initialize();
    final old=status.value;
    status.value=(version:old.version,count:old.count,bytes:old.bytes,updating:true,error:null);
    final client=HttpClient()..connectionTimeout=const Duration(seconds:15);
    Directory? stage;
    try{
      await _root.create(recursive:true);
      final response=await _get(client,Uri.parse(_api));
      final raw=jsonDecode(utf8.decode(await _read(response,2*1024*1024)));
      if(raw is! Map||raw['tag_name'] is! String||raw['assets'] is! List)throw const FormatException('Invalid release');
      final tag=raw['tag_name'] as String;
      if(!RegExp(r'^\d{4}-\d{1,2}$').hasMatch(tag))throw const FormatException('Invalid release tag');
      final assets=(raw['assets'] as List).whereType<Map<Object?,Object?>>().where((a)=>a['name']==_asset).toList();
      if(assets.length!=1)throw const FormatException('Missing JSONL release');
      final asset=assets.single,digest=asset['digest'],size=asset['size'];
      if(digest is! String||!RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest)||
        size is! int||size<=0||size>_maxBytes)throw const FormatException('Unverified release asset');
      final hash=digest.substring(7);
      final expected='${OfflineAnimeIndex.repository}/releases/download/$tag/$_asset';
      if(asset['browser_download_url']!=expected)throw const FormatException('Unexpected asset URL');
      if(_index?.directory.path==p.join(_root.path,'gen-$hash')){
        await JiruHubStorage.settings.put(checkKey,DateTime.now().millisecondsSinceEpoch);
        status.value=(version:old.version,count:old.count,bytes:old.bytes,updating:false,error:null);
        return;
      }
      stage=await _root.createTemp('stage-');
      final source=File(p.join(stage.path,'source.jsonl'));
      final download=await _get(client,Uri.parse(expected));
      final sink=await source.open(mode:FileMode.write);
      var received=0;
      final clock=Stopwatch()..start();
      try{
        await for(final chunk in download.timeout(const Duration(seconds:30))){
          received+=chunk.length;
          if(received>size||clock.elapsed>const Duration(minutes:5))throw const FormatException('Download budget exceeded');
          await sink.writeFrom(chunk);
        }
        await sink.flush();
      }finally{await sink.close();}
      if(received!=size||(await sha256.bind(source.openRead()).first).toString()!=hash)
        throw const FormatException('Asset checksum mismatch');
      final src=source.path,out=p.join(stage.path,'index');
      final count=await Isolate.run(()=>OfflineAnimeIndex.build(File(src),Directory(out),minRecords:1000));
      final target=Directory(p.join(_root.path,'gen-$hash'));
      if(await target.exists())await target.delete(recursive:true);
      await Directory(out).rename(target.path);
      final pointer=File(p.join(_root.path,'active.next'));
      await pointer.writeAsString(jsonEncode({'digest':hash,'version':tag,'count':count,'bytes':size}),flush:true);
      await pointer.rename(p.join(_root.path,'active.json'));
      final preceding=_index?.directory.path;
      _index=OfflineAnimeIndex(target);
      status.value=(version:tag,count:count,bytes:size,updating:false,error:null);
      await JiruHubStorage.settings.put(checkKey,DateTime.now().millisecondsSinceEpoch);
      await for(final entry in _root.list(followLinks:false)){
        if(entry is Directory&&p.basename(entry.path).startsWith('gen-')&&entry.path!=target.path&&entry.path!=preceding){
          try{await entry.delete(recursive:true);}catch(_){}
        }
      }
    }catch(error){
      final retained=status.value;
      status.value=(version:retained.version,count:retained.count,bytes:retained.bytes,
        updating:false,error:error.runtimeType.toString());
    }finally{
      client.close(force:true);
      if(stage!=null)try{await stage.delete(recursive:true);}catch(_){}
      if(status.value.updating){
        final s=status.value;status.value=(version:s.version,count:s.count,bytes:s.bytes,updating:false,error:s.error);
      }
    }
  }
  static Future<void> remove(){
    if(_update!=null)return Future.value();
    return _remove??=_delete().whenComplete(()=>_remove=null);
  }
  static Future<void> _delete()async{
    await setAuto(false);
    await initialize();
    try{
      final root=_root;
      if(await root.exists())await root.delete(recursive:true);
      await JiruHubStorage.settings.delete(checkKey);
      _index=null;
      status.value=(version:null,count:0,bytes:0,updating:false,error:null);
    }catch(error){
      final s=status.value;
      status.value=(version:s.version,count:s.count,bytes:s.bytes,updating:false,error:error.runtimeType.toString());
    }
  }
}
