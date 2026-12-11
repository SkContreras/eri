import 'dart:async';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';

/// Only installed/enabled public anime runtimes participate. Search/detail
/// calls share the existing serialized runtime scheduler; no stream probing
/// happens while the catalog is being constructed.
abstract final class UnifiedSourceDiscovery {
  static Future<void> discover(OfficialAnimeStructure structure,{
    required CatalogSourceDetail origin,required DiscoverCancellation cancellation,
    required bool Function() current,required void Function(CatalogSourceDetail) onFound,
  })async{
    final clock=Stopwatch()..start();
    final runtimes=ExtensionUtils.runtimes.values.where((runtime)=>runtime.isAvailable&&
      runtime.extension.type==ExtensionType.bangumi&&!runtime.extension.nsfw).take(12).toList();
    final releases=[structure.seed,...structure.releases.where((r)=>r.id!=structure.seedId)];
    bool running()=>!cancellation.cancelled&&current()&&
      clock.elapsed<const Duration(seconds:25);
    bool active(ExtensionService runtime)=>running()&&runtime.isAvailable&&
      identical(ExtensionUtils.runtimes[runtime.extension.package],runtime)&&!runtime.extension.nsfw;
    final cachedByPackage=UnifiedCatalogStore.knownSourcesByPackage(
      structure.root.id,runtimes.map((r)=>r.extension.package));
    final seen=<CatalogSourceKey>{origin.key};
    final queue=runtimes.iterator;
    Future<void> worker()async{
      while(queue.moveNext()){
        final runtime=queue.current;
        if(!running())return;
        if(!active(runtime))continue;
        var requests=0;
        final searchCache=<String,List<ExtensionListItem>>{};
        final detailCache=<String,ExtensionDetail>{};
        Future<ExtensionDetail> detailFor(String url)async{
          final cached=detailCache[url];
          if(cached!=null)return cached;
          requests++;
          final detail=await DiscoverRequestScheduler.shared.schedule(runtime,cancellation,()async{
            if(!active(runtime))throw const DiscoverCancelled();
            return runtime.detail(url);
          });
          detailCache[url]=detail;
          return detail;
        }
        final cached=cachedByPackage[runtime.extension.package]??const [];
        for(final row in cached){
          if(!active(runtime)||requests>=6)break;
          final key=(package:runtime.extension.package,url:row.url);
          if(seen.contains(key))continue;
          try{
            final detail=await detailFor(row.url);
            if(!active(runtime))continue;
            final source=CatalogSourceDetail(package:key.package,version:runtime.extension.version,
              name:runtime.extension.name,url:key.url,detail:detail,releaseHint:row.release,verifiedRelease:true);
            if(UnifiedEpisodeCatalog.identify(structure,source)!=null&&seen.add(key))onFound(source);
          }catch(_){}
        }
        for(final release in releases){
          if(!active(runtime)||requests>=12)break;
          final queries=<String>{release.title,...release.aliases}.where((s)=>s.trim().isNotEmpty&&s.length<=200).take(2);
          final matches=<String,ExtensionListItem>{};
          for(final alias in queries){
            if(!active(runtime)||requests>=12)break;
            try{
              var result=searchCache[alias];
              if(result==null){
                requests++;
                final fetched=await DiscoverRequestScheduler.shared.schedule(runtime,cancellation,()async{
                  if(!active(runtime))throw const DiscoverCancelled();
                  return runtime.search(alias,1);
                });
                result=fetched.take(50).toList(growable:false);
                searchCache[alias]=result;
              }
              if(!active(runtime))break;
              for(final item in result.take(50)){
                if(!release.exactTitle(item.title)||item.url.trim().isEmpty||
                  item.anilistId!=null&&item.anilistId!=release.id)continue;
                final date=ExtensionListItem.readReleaseDate(item.releaseDate);
                if(date!=null&&release.date!=null&&!release.date!.startsWith(date))continue;
                matches[item.url]=item;
              }
            }catch(_){}
            if(matches.isNotEmpty)break;
          }
          if(matches.length!=1||!active(runtime)||requests>=12)continue;
          final item=matches.values.single;
          final key=(package:runtime.extension.package,url:item.url);
          if(seen.contains(key))continue;
          try{
            final detail=await detailFor(item.url);
            if(!active(runtime))continue;
            final source=CatalogSourceDetail(package:key.package,version:runtime.extension.version,
              name:runtime.extension.name,url:key.url,detail:detail,releaseHint:release.id,verifiedRelease:()
                {
                  final date=ExtensionListItem.readReleaseDate(item.releaseDate);
                  return date!=null&&release.date!=null&&release.date!.startsWith(date)&&
                    (item.episodeCount==null||item.episodeCount==release.count||
                     release.airing&&item.episodeCount!<= (release.count??release.knownCount));
                }());
            if(UnifiedEpisodeCatalog.identify(structure,source)!=null&&seen.add(key))onFound(source);
          }catch(_){}
        }
      }
    }
    if(runtimes.isEmpty)return;
    final timer=Timer(const Duration(seconds:25),()=>cancellation.cancel('Catalog budget exhausted'));
    try{await Future.wait(List.generate(runtimes.length.clamp(1,3).toInt(),(_)=>worker()));}
    finally{timer.cancel();}
  }
}
