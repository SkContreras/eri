import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';

typedef PreparedEpisode=({EpisodeDestination destination,ExtensionBangumiWatch watch,
  HlsSourceManifest? manifest,int extractionMs});

abstract final class UnifiedPlaybackSelection {
  static final _http=Dio(BaseOptions(connectTimeout:const Duration(seconds:2),
    receiveTimeout:const Duration(seconds:2),followRedirects:false));
  /// Inspect only the master of a stream already returned by an enabled
  /// extension. No segments, no MP4 download, no redirect or second player.
  static Future<HlsSourceManifest?> inspect(ExtensionBangumiWatch watch,DiscoverCancellation cancellation)async{
    if(watch.type!=ExtensionWatchBangumiType.hls||cancellation.cancelled)return null;
    final uri=Uri.tryParse(watch.url);
    if(uri==null||!HlsSourceManifest.httpUri(uri))return null;
    final token=CancelToken();
    final detach=cancellation.onCancel((_)=>token.cancel('Selection cancelled'));
    final timer=Timer(const Duration(seconds:2),()=>token.cancel('Manifest budget'));
    try{
      final response=await _http.get<ResponseBody>(watch.url,cancelToken:token,
        options:Options(responseType:ResponseType.stream,followRedirects:false,headers:<String,String>{
          for(final e in (watch.headers??const <String,String>{}).entries)
            if(!const {'x-servers','x-server-referers','x-primary-server','x-netu-alts'}.contains(e.key.toLowerCase()))
              e.key:e.value,
        }));
      final body=response.data;
      if(body==null)return null;
      final bytes=<int>[];
      await for(final chunk in body.stream){
        if(bytes.length+chunk.length>HlsSourceManifest.maxBytes){token.cancel('Manifest too large');return null;}
        bytes.addAll(chunk);
      }
      return cancellation.cancelled?null:HlsSourceManifest.parse(utf8.decode(bytes,allowMalformed:true),uri);
    }catch(_){return null;}
    finally{timer.cancel();detach();if(!token.isCancelled)token.cancel('Manifest complete');}
  }
  static bool _usable(EpisodeDestination destination, ExtensionBangumiWatch watch,
      {required bool builtIn}) {
    return switch (EpisodePlaybackOptions.delivery(watch)) {
      EpisodeDelivery.unavailable => false,
      EpisodeDelivery.alternatives => builtIn || destination.timeline != null,
      EpisodeDelivery.browser || EpisodeDelivery.torrent => destination.timeline == null,
      EpisodeDelivery.direct => true,
    };
  }

  static bool sameEdition(EpisodeDestination a,EpisodeDestination b)=>a.audio==b.audio&&
    (a.audio!=CatalogAudio.other||a.audioLabel==b.audioLabel)&&a.edition==b.edition;

  /// Distinct extensions get the bounded probe slots before duplicate rows
  /// from one extension. Manual mode resolves exactly the chosen source.
  static List<EpisodeDestination> candidatesFor(List<EpisodeDestination> ranked,SourcePreference preference,
      {bool probes=true}){
    final compatible=ranked.where((d)=>SourceSelection.matches(d,preference)).toList();
    if(compatible.isEmpty)return const [];
    final eligible=compatible.where((d)=>sameEdition(compatible.first,d));
    final seen=<String>{};
    return eligible.where((d)=>seen.add(d.source.package)).take(
      preference.mode==SourceMode.manual||!probes?1:3).toList();
  }
  static PreparedEpisode? choose(List<PreparedEpisode> found,SourcePreference preference,
      SourceObservation Function(EpisodeDestination) history,
      {Map<String,double> coverage=const {}, bool builtIn=true}){
    final eligible=found.where((r)=>SourceSelection.matches(r.destination,preference) &&
        _usable(r.destination, r.watch, builtIn: builtIn)).toList();
    if(eligible.isEmpty)return null;
    final compatible=eligible.where((r)=>sameEdition(eligible.first.destination,r.destination)).toList();
    // Compare delivery methods only within the selected edition and audio.
    // A user-pinned provider may intentionally use its own web player.
    final pinned = preference.mode == SourceMode.favorite &&
        compatible.any((r) => r.destination.source.package == preference.package);
    if (!pinned && preference.mode != SourceMode.manual &&
        compatible.any((r) => EpisodePlaybackOptions.delivery(r.watch) == EpisodeDelivery.direct)) {
      compatible.removeWhere((r) {
        final method = EpisodePlaybackOptions.delivery(r.watch);
        return method == EpisodeDelivery.browser || method == EpisodeDelivery.alternatives;
      });
    }
    if (builtIn && !pinned && preference.mode != SourceMode.manual &&
        compatible.any((r) => EpisodePlaybackOptions.delivery(r.watch) == EpisodeDelivery.alternatives)) {
      compatible.removeWhere((r) => EpisodePlaybackOptions.delivery(r.watch) == EpisodeDelivery.browser);
    }
    StreamQuality? advertised(PreparedEpisode row){
      // A lower declared bitrate is only actionable if the variant can be
      // selected without breaking rendition dependencies or a reviewed cut.
      if(preference.mode==SourceMode.data){
        if(row.destination.timeline!=null||row.watch.audioTrack!=null)return null;
        return row.manifest?.preferredVariant(SourceMode.data)?.quality;
      }
      return row.manifest?.best(preference.mode)?.quality;
    }
    final scores={for(final row in compatible)row:SourceSelection.score(row.destination,preference,history(row.destination),
      advertised:advertised(row),extractionMs:row.extractionMs,
      coverage:coverage[row.destination.source.package]??.5)};
    // A single maximum keeps the original ranked order on ties.
    var best=compatible.first;
    for(final row in compatible.skip(1)){
      if(scores[row]!>scores[best]!)best=row;
    }
    return best;
  }
  static Future<PreparedEpisode?> prepare(List<EpisodeDestination> ranked,SourcePreference preference,
      DiscoverCancellation generation,{required bool Function() active,Map<String,double> coverage=const {},bool builtIn=true})async{
    if(ranked.isEmpty||!active()||generation.cancelled)return null;
    final probes=UnifiedCatalogStore.qualityProbeEnabled;
    final candidates=candidatesFor(ranked,preference,probes:probes);
    final found=<({PreparedEpisode prepared,int order, Object runtime})>[];
    final operation=DiscoverCancellation();
    final detach=generation.onCancel(operation.cancel);
    final timer=Timer(const Duration(seconds:9),()=>operation.cancel('Playback selection budget'));
    final epoch=UnifiedCatalogStore.qualityEpoch;
    // Only share identical HLS requests within this selection. Never retain
    // stream URLs or authentication headers beyond the operation.
    final manifests=<String,Future<HlsSourceManifest?>>{};
    Future<HlsSourceManifest?> manifestFor(ExtensionBangumiWatch watch){
      if(watch.type!=ExtensionWatchBangumiType.hls)return Future.value(null);
      final headers=(watch.headers??const <String,String>{}).entries.toList()
        ..sort((a,b)=>a.key.compareTo(b.key));
      final key=jsonEncode([watch.url,for(final h in headers)[h.key,h.value]]);
      return manifests.putIfAbsent(key,()=>inspect(watch,operation));
    }
    bool allowed(EpisodeDestination d)=>active()&&!generation.cancelled&&SearchSourceAccess.canOpen(d.source.package)&&
      ExtensionUtils.runtimes[d.source.package]?.extension.version==d.source.version;
    Future<void> resolve(int i)async{
      final d=candidates[i],runtime=ExtensionUtils.runtimes[d.source.package];
      if(runtime==null||!allowed(d)||operation.cancelled)return;
      bool current()=>allowed(d)&&identical(ExtensionUtils.runtimes[d.source.package],runtime)&&runtime.isAvailable;
      final clock=Stopwatch()..start();
      try{
        final value=await DiscoverRequestScheduler.shared.schedule(runtime,operation,()async{
          if(!current()||operation.cancelled)throw const DiscoverCancelled();
          return runtime.watch(d.episode.url);
        });
        if(!current()||operation.cancelled)return;
        if(value is! ExtensionBangumiWatch||!_usable(d, value, builtIn: builtIn))throw StateError('Unavailable');
        final elapsed=clock.elapsedMilliseconds;
        found.add((prepared:(destination:d,watch:value,manifest:null,extractionMs:elapsed),order:i,runtime:runtime));
        if(!probes||preference.mode==SourceMode.manual||preference.mode==SourceMode.favorite||preference.mode==SourceMode.stability)return;
        final manifest=await manifestFor(value);
        if(current()&&!operation.cancelled&&manifest!=null){
          final index=found.indexWhere((r)=>r.order==i);
          if(index>=0)found[index]=(prepared:(destination:d,watch:value,manifest:manifest,extractionMs:elapsed),order:i,runtime:runtime);
        }
      }catch(_){
        // Cancellation or an abandoned comparison is not a source failure.
        if(current()&&!operation.cancelled) {
          unawaited(UnifiedCatalogStore.recordQuality(
            d.source.package,d.source.version,const PlaybackQualityResult(success:false,failed:true),epoch:epoch));
        }
      }
    }
    try{
      // Honor explicit favorite without extra waits; only try compatible
      // alternatives if its extraction actually fails.
      bool stillCurrent(({PreparedEpisode prepared,int order,Object runtime}) r)=>
        allowed(r.prepared.destination)&&
        identical(ExtensionUtils.runtimes[r.prepared.destination.source.package],r.runtime);
      if(preference.mode==SourceMode.favorite&&candidates.isNotEmpty&&
          candidates.first.source.package==preference.package){
        await resolve(0);
        found.removeWhere((r)=>!stillCurrent(r));
        if(found.isEmpty&&!operation.cancelled)await Future.wait([for(var i=1;i<candidates.length;i++)resolve(i)]);
      }else{
        await Future.wait([for(var i=0;i<candidates.length;i++)resolve(i)]);
      }
      if(!active()||generation.cancelled)return null;
      found.removeWhere((r)=>!stillCurrent(r));
      found.sort((a,b)=>a.order.compareTo(b.order));
      return choose(found.map((r)=>r.prepared).toList(),preference,
        (d)=>UnifiedCatalogStore.observation(d.source.package,d.source.version),coverage:coverage,builtIn:builtIn);
    }finally{timer.cancel();detach();operation.cancel('Selection finished');}
  }
}
