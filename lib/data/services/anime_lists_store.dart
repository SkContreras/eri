import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/data/services/anime_lists_mapping.dart';

typedef AnimeListsStatus=({int count,String? digest,bool busy,String? error});
/// User-imported XML only. Upstream does not declare a redistribution license
/// in the inspected repository, so Sameeri neither bundles nor auto-downloads
/// it. New imports replace the complete index atomically.
abstract final class AnimeListsStore {
  static final status=ValueNotifier<AnimeListsStatus>((count:0,digest:null,busy:false,error:null));
  static Directory get _root=>Directory(p.join(JiruHubDirectory.getDirectory,'anime-lists'));
  static Future<void>? _initial,_operation;
  static Future<void> initialize()=>_initial??=_load();
  static Future<void> _load()async{
    try{
      final raw=jsonDecode(await File(p.join(_root.path,'active.json')).readAsString());
      if(raw is! Map<String,dynamic>||raw['digest'] is! String||raw['count'] is! int)return;
      final hash=raw['digest'] as String;
      if(!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)||!await Directory(p.join(_root.path,'gen-$hash')).exists())return;
      status.value=(count:raw['count'] as int,digest:hash,busy:false,error:null);
    }catch(_){}
  }
  static Future<AnimeListsMapping?> lookup(int id)async{
    await initialize();
    final hash=status.value.digest;
    if(hash==null||id<=0)return null;
    try{
      final file=File(p.join(_root.path,'gen-$hash','${id%128}.json'));
      if(!await file.exists()||await file.length()>2*1024*1024)return null;
      final raw=jsonDecode(await file.readAsString());
      if(status.value.digest!=hash||raw is! Map<String,dynamic>)return null;
      final row=AnimeListsMapping.decode(raw[id.toString()]);
      return row?.anidbId==id?row:null;
    }catch(_){return null;}
  }
  static Future<void> importFile(String path){
    if(_operation!=null)return _operation!;
    return _operation=_import(path).whenComplete(()=>_operation=null);
  }
  static Future<void> _import(String path)async{
    await initialize();
    final old=status.value;
    status.value=(count:old.count,digest:old.digest,busy:true,error:null);
    Directory? stage;
    try{
      final file=File(path);
      if(!await file.exists()||await file.length()>16*1024*1024)throw const FormatException('File exceeds limit');
      await _root.create(recursive:true);
      stage=await _root.createTemp('stage-');
      final input=file.path,out=stage.path;
      final info=await Isolate.run(()async{
        final bytes=await File(input).readAsBytes();
        if(bytes.length>16*1024*1024)throw const FormatException('File exceeds limit');
        final hash=sha256.convert(bytes).toString();
        final mappings=AnimeListsMapping.parse(utf8.decode(bytes));
        final shards=<int,Map<String,Object?>>{};
        for(final entry in mappings.entries){
          (shards[entry.key%128]??={})[entry.key.toString()]=entry.value.toJson();
        }
        for(final shard in shards.entries){
          await File(p.join(out,'${shard.key}.json')).writeAsString(jsonEncode(shard.value),flush:true);
        }
        return (digest:hash,count:mappings.length);
      });
      final target=Directory(p.join(_root.path,'gen-${info.digest}'));
      if(info.digest==old.digest){status.value=(count:old.count,digest:old.digest,busy:false,error:null);return;}
      if(await target.exists())await target.delete(recursive:true);
      await stage.rename(target.path);stage=null;
      final next=File(p.join(_root.path,'active.next'));
      await next.writeAsString(jsonEncode({'digest':info.digest,'count':info.count,
        'source':AnimeListsMapping.repository}),flush:true);
      await next.rename(p.join(_root.path,'active.json'));
      status.value=(count:info.count,digest:info.digest,busy:false,error:null);
      await for(final entity in _root.list(followLinks:false)){
        if(entity is Directory&&p.basename(entity.path).startsWith('gen-')&&entity.path!=target.path&&
          p.basename(entity.path)!='gen-${old.digest}'){
          try{await entity.delete(recursive:true);}catch(_){}
        }
      }
    }catch(error){
      final saved=status.value;
      status.value=(count:saved.count,digest:saved.digest,busy:false,error:error.runtimeType.toString());
    }finally{if(stage!=null)try{await stage.delete(recursive:true);}catch(_){}}
  }
  static Future<void> remove()async{
    if(_operation!=null)return;
    await initialize();
    try{
      if(await _root.exists())await _root.delete(recursive:true);
      status.value=(count:0,digest:null,busy:false,error:null);
    }catch(error){
      final old=status.value;status.value=(count:old.count,digest:old.digest,busy:false,error:error.runtimeType.toString());
    }
  }
}
