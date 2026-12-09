import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';

typedef PreparedEpisode=({EpisodeDestination destination,ExtensionBangumiWatch watch});

/// Check at most three candidates of the same edition before playback.
/// Only HLS master metadata is sampled; direct MP4 quality remains unknown
/// until the actual player reports a resolution. No second player is opened.
abstract final class UnifiedPlaybackSelection {
  static final _http=Dio(BaseOptions(connectTimeout:const Duration(seconds:2),
    receiveTimeout:const Duration(seconds:2),followRedirects:false));
  static int? manifestHeight(String manifest){
    if(!manifest.trimLeft().startsWith('#EXTM3U'))return null;
    var height=0;
    for(final line in manifest.split('\n')){
      if(!line.startsWith('#EXT-X-STREAM-INF:'))continue;
      final match=RegExp(r'(?:^|,)RESOLUTION=\d{1,5}x(\d{1,5})(?:,|$)')
        .firstMatch(line.substring('#EXT-X-STREAM-INF:'.length).trim());
      final value=int.tryParse(match?.group(1)??'');
      if(value!=null&&value>height&&value<=4320)height=value;
    }
    return height==0?null:height;
  }
  static Future<int?> _height(ExtensionBangumiWatch watch,DiscoverCancellation cancellation)async{
    if(watch.type!=ExtensionWatchBangumiType.hls||cancellation.cancelled)return null;
    final uri=Uri.tryParse(watch.url);
    if(uri==null||!const {'http','https'}.contains(uri.scheme)||uri.host.isEmpty)return null;
    final token=CancelToken();
    final detach=cancellation.onCancel((_)=>token.cancel('Selection cancelled'));
    final timer=Timer(const Duration(seconds:2),()=>token.cancel('Manifest budget'));
    try{
      final response=await _http.get<ResponseBody>(watch.url,cancelToken:token,
        options:Options(responseType:ResponseType.stream,headers:<String,String>{
          for(final e in (watch.headers??const <String,String>{}).entries)
            if(!const {'x-servers','x-server-referers','x-primary-server','x-netu-alts'}.contains(e.key.toLowerCase()))
              e.key:e.value,
        }));
      final body=response.data;
      if(body==null)return null;
      final bytes=<int>[];
      await for(final chunk in body.stream){
        if(bytes.length+chunk.length>256*1024){token.cancel('Manifest too large');return null;}
        bytes.addAll(chunk);
      }
      return manifestHeight(utf8.decode(bytes,allowMalformed:true));
    }catch(_){return null;}
    finally{timer.cancel();detach();if(!token.isCancelled)token.cancel('Manifest complete');}
  }
  static bool _valid(ExtensionBangumiWatch watch){
    if(watch.url.trim().isEmpty||watch.url.startsWith('error://'))return false;
    if(watch.type==ExtensionWatchBangumiType.torrent)return true;
    final uri=Uri.tryParse(watch.url);
    return uri!=null&&const {'http','https'}.contains(uri.scheme)&&uri.host.isNotEmpty;
  }
  static Future<PreparedEpisode?> prepare(List<EpisodeDestination> ranked,SourcePreference preference,
      DiscoverCancellation generation,{required bool Function() active})async{
    if(ranked.isEmpty||!active())return null;
    final first=ranked.first;
    final eligible=ranked.where((d)=>d.audio==first.audio&&
      (d.audio!=CatalogAudio.other||d.audioLabel==first.audioLabel)&&d.edition==first.edition);
    final candidates=eligible.take(preference.mode==SourceMode.manual?1:3).toList();
    final found=<({PreparedEpisode prepared,int? height,int order})>[];
    final operation=DiscoverCancellation();
    final detach=generation.onCancel(operation.cancel);
    final timer=Timer(const Duration(seconds:9),()=>operation.cancel('Playback selection budget'));
    try{
      await Future.wait([for(var i=0;i<candidates.length;i++)()async{
        final d=candidates[i],runtime=ExtensionUtils.runtimes[d.source.package];
        if(runtime==null||runtime.extension.version!=d.source.version||!active()||
          !SearchSourceAccess.canOpen(d.source.package))return;
        try{
          final value=await DiscoverRequestScheduler.shared.schedule(runtime,operation,()=>runtime.watch(d.episode.url));
          if(!active())return;
          if(value is! ExtensionBangumiWatch||!_valid(value))throw StateError('Unavailable');
          found.add((prepared:(destination:d,watch:value),height:null,order:i));
          if(preference.mode==SourceMode.manual||preference.mode==SourceMode.favorite||preference.mode==SourceMode.stability)return;
          final height=await _height(value,operation);
          if(active()&&height!=null){
            final index=found.indexWhere((row)=>row.order==i);
            if(index>=0)found[index]=(prepared:(destination:d,watch:value),height:height,order:i);
          }
        }catch(_){
          if(active()&&!operation.cancelled)unawaited(UnifiedCatalogStore.observe(d.source.package,d.source.version,success:false));
        }
      }()]);
      if(found.isEmpty||!active())return null;
      // Compare observed manifest resolutions only when every remaining
      // candidate has one. Otherwise preserve the measured historical rank.
      final allKnown=found.every((row)=>row.height!=null);
      found.sort((a,b){
        if(allKnown&&(preference.mode==SourceMode.auto||preference.mode==SourceMode.quality||preference.mode==SourceMode.data)){
          final delta=preference.mode==SourceMode.data?a.height!.compareTo(b.height!):b.height!.compareTo(a.height!);
          if(delta!=0)return delta;
        }
        return a.order.compareTo(b.order);
      });
      return found.first.prepared;
    }finally{timer.cancel();detach();operation.cancel('Selection finished');}
  }
}
