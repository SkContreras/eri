import 'dart:async';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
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
    Iterable<SearchCatalogHint> searchCandidates=const [],
    int? releaseId,
  })async{
    final clock=Stopwatch()..start();
    final allReleases=[structure.seed,...structure.releases.where((r)=>r.id!=structure.seedId)];
    final releases=releaseId==null?allReleases:allReleases.where((r)=>r.id==releaseId).toList();
    if(releases.isEmpty)return;
    final installed=ExtensionUtils.runtimes.values.where((runtime)=>runtime.isAvailable&&
      runtime.extension.type==ExtensionType.bangumi&&!runtime.extension.nsfw).toList();
    final hints=<String,List<SearchCatalogHint>>{};
    for(final candidate in searchCandidates.take(24)){
      final runtime=ExtensionUtils.runtimes[candidate.package];
      if(runtime==null||!installed.contains(runtime)||candidate.version!=runtime.extension.version||
          !releases.any((release)=>release.id==candidate.releaseId)||
          candidate.rootId!=null&&structure.complete&&candidate.rootId!=structure.root.id){
        continue;
      }
      hints.putIfAbsent(candidate.package,()=>[]).add(candidate);
    }
    // The request budget must not discard a provider already verified by
    // Search merely because it was installed after unrelated extensions.
    final runtimes=[
      ...installed.where((runtime)=>hints.containsKey(runtime.extension.package)),
      if(releaseId!=null)
        ...installed.where((runtime)=>runtime.extension.package==origin.package&&!hints.containsKey(origin.package)),
      ...installed.where((runtime)=>!hints.containsKey(runtime.extension.package)&&
        (releaseId==null||runtime.extension.package!=origin.package)),
    ].take(12).toList();
    CatalogPageCache.shared.retainRuntimes(ExtensionUtils.runtimes.values);
    CatalogDetailCache.shared.retainRuntimes(ExtensionUtils.runtimes.values);
    final total=structure.complete&&allReleases.every((r)=>r.finished&&r.count!=null)
      ?allReleases.fold<int>(0,(sum,r)=>sum+r.count!):null;
    int? comparableCount(OfficialInstallment release,ExtensionListItem item)=>
      release.id==structure.root.id&&item.episodeCount==total?null:item.episodeCount;
    bool matchingArtwork(ExtensionListItem item,OfficialInstallment release){
      final id=DiscoverIdentityIndex.artworkAniListId(item.cover);
      return id==null||id==release.id;
    }
    bool running()=>!cancellation.cancelled&&current()&&
      clock.elapsed<const Duration(seconds:25);
    bool active(ExtensionService runtime)=>running()&&runtime.isAvailable&&
      identical(ExtensionUtils.runtimes[runtime.extension.package],runtime)&&!runtime.extension.nsfw;
    final cachedByPackage=UnifiedCatalogStore.knownSourcesByPackage(
      structure.root.id,runtimes.map((r)=>r.extension.package),recheck:true);
    final seen=<CatalogSourceKey>{origin.key};
    final queue=runtimes.iterator;
    Future<void> worker()async{
      while(queue.moveNext()){
        final runtime=queue.current;
        if(!running())return;
        if(!active(runtime))continue;
        var requests=0;
        final detailRevision=CatalogDetailCache.shared.revision;
        final pageRevision=CatalogPageCache.shared.revision;
        final searchCache=<String,List<ExtensionListItem>>{};
        final detailCache=<String,ExtensionDetail>{};
        Future<ExtensionDetail> detailFor(String url)async{
          final cached=detailCache[url]??CatalogDetailCache.shared.read(runtime,url);
          if(cached!=null){detailCache[url]=cached;return cached;}
          requests++;
          final detail=await DiscoverRequestScheduler.shared.schedule(runtime,cancellation,()async{
            if(!active(runtime))throw const DiscoverCancelled();
            return runtime.detail(url);
          });
          detailCache[url]=detail;
          return detail;
        }
        // Reuse already verified Search destinations before issuing more
        // title searches. Recheck runtime/version, metadata and fresh detail.
        final acceptedReleases=<int>{};
        final candidates=hints[runtime.extension.package]??const <SearchCatalogHint>[];
        final counts=<int,int>{};
        for(final row in candidates){
          final id=row.releaseId;
          if(id!=null)counts[id]=(counts[id]??0)+1;
        }
        for(final row in candidates){
          if(!active(runtime)||requests>=6)break;
          if(counts[row.releaseId]!=1||row.version!=runtime.extension.version)continue;
          final release=releases.where((r)=>r.id==row.releaseId).firstOrNull;
          final key=(package:row.package,url:row.url);
          if(release==null||seen.contains(key))continue;
          try{
            final detail=await detailFor(row.url);
            if(!active(runtime)||!row.applies(runtime.extension,row.url,detail,
                knownIds:[UnifiedCatalogStore.releaseFor(row.package,row.url)])||
                !row.confirms(release,detail))continue;
            // An identity-only or failed extraction must not replace a
            // playable cached destination or the normal search fallback.
            if(detail.episodes?.any((group)=>group.urls.any(
                (episode)=>episode.url.trim().isNotEmpty))!=true){
              continue;
            }
            final source=CatalogSourceDetail(package:key.package,version:runtime.extension.version,
              name:runtime.extension.name,url:key.url,detail:detail,releaseHint:row.releaseId,
              releaseDate:row.releaseDate,reportedCount:row.reportedCount,
              reportedId:row.reportedId,verifiedRelease:true);
            if(UnifiedEpisodeCatalog.identify(structure,source)!=null&&seen.add(key)){
              if(detailRevision==CatalogDetailCache.shared.revision)CatalogDetailCache.shared.put(runtime,row.url,detail,finished:release.finished);
              acceptedReleases.add(release.id);
              onFound(source);
            }
          }catch(_){}
        }
        final cached=cachedByPackage[runtime.extension.package]??const [];
        for(final row in cached){
          if(!active(runtime)||requests>=6)break;
          if(releaseId!=null&&row.release!=releaseId)continue;
          if(acceptedReleases.contains(row.release))continue;
          final key=(package:runtime.extension.package,url:row.url);
          if(seen.contains(key))continue;
          try{
            final detail=await detailFor(row.url);
            if(!active(runtime))continue;
            final artwork=DiscoverIdentityIndex.artworkAniListId(detail.cover);
            if(artwork!=null&&artwork!=row.release||
                detail.anilistId!=null&&detail.anilistId!=row.release)continue;
            if(UnifiedCatalogStore.releaseFor(key.package,key.url,title:detail.title)!=row.release)continue;
            final source=CatalogSourceDetail(package:key.package,version:runtime.extension.version,
              name:runtime.extension.name,url:key.url,detail:detail,releaseHint:row.release,verifiedRelease:true);
            final identified=UnifiedEpisodeCatalog.identify(structure,source);
            if(identified!=null&&seen.add(key)){
              await UnifiedCatalogStore.revalidate(key.package,key.url,detail);
              if(!active(runtime))continue;
              acceptedReleases.add(identified.id);
              if(detailRevision==CatalogDetailCache.shared.revision)CatalogDetailCache.shared.put(runtime,row.url,detail,finished:identified.finished);
              onFound(source);
            }
          }catch(_){}
        }
        for(final release in releases){
          if(!active(runtime)||requests>=12)break;
          if(acceptedReleases.contains(release.id))continue;
          final queries=<String>{release.title,...release.aliases}.where((s)=>s.trim().isNotEmpty&&s.length<=200).take(3).toSet();
          if(releaseId!=null&&release.id!=structure.root.id){
            // Some providers only return the sequel when queried by the
            // series name. Matching below still requires the season marker.
            if(structure.root.exactTitle(origin.detail.title))queries.add(origin.detail.title);
            queries.add(structure.root.title);
          }
          final matches=<String,ExtensionListItem>{};
          for(final alias in queries){
            if(!active(runtime)||requests>=12)break;
            try{
              var result=searchCache[alias];
              if(result==null){
                final cachedPage = CatalogPageCache.shared.read(runtime, alias);
                final List<ExtensionListItem> fetched;
                if (cachedPage != null) {
                  fetched = cachedPage;
                } else {
                  requests++;
                  fetched = await DiscoverRequestScheduler.shared.schedule<List<ExtensionListItem>>(
                    runtime, cancellation, () async {
                      if (!active(runtime)) throw const DiscoverCancelled();
                      return runtime.search(alias, 1);
                    });
                  if (active(runtime) && pageRevision == CatalogPageCache.shared.revision) {
                    CatalogPageCache.shared.put(runtime, alias, fetched);
                  }
                }
                result = fetched.take(50).toList(growable: false);
                searchCache[alias]=result;
              }
              if(!active(runtime))break;
              for(final item in result.take(50)){
                if(!structure.sourceTitleMatches(release,item.title)||item.url.trim().isEmpty||
                  item.anilistId!=null&&item.anilistId!=release.id||!matchingArtwork(item,release)||
                  !release.agreesWithDate(item.releaseDate)||!release.agreesWithCount(comparableCount(release,item)))continue;
                matches.putIfAbsent(item.url,()=>item);
              }
            }catch(_){}
            // Inspect ambiguous search results instead of trusting their order.
            if(matches.length==1)break;
          }
          if(matches.isEmpty||matches.length>3||!active(runtime))continue;
          final accepted=<CatalogSourceDetail>[];
          var inspected=0;
          for(final item in matches.values){
            if(!active(runtime)||requests>=12)break;
            final key=(package:runtime.extension.package,url:item.url);
            if(seen.contains(key)){inspected++;continue;}
            try{
              final detail=await detailFor(item.url);
              if(!active(runtime))break;
              inspected++;
              final detailArt=DiscoverIdentityIndex.artworkAniListId(detail.cover);
              if(detailArt!=null&&detailArt!=release.id)continue;
              final date=ExtensionListItem.readReleaseDate(item.releaseDate);
              final counts=OfficialInstallment.detailCounts(detail);
              final selected=OfficialInstallment.resolveTitle(structure.releases,detail.title,
                date:date,count:comparableCount(release,item),hint:item.anilistId,detailCounts:counts,
                titleMatches:structure.sourceTitleMatches);
              if(selected?.id!=release.id)continue;
              // For an ambiguous listing, a complete playlist, a compatible
              // date or whole-series count must corroborate the detail.
              final complete=counts.contains(release.count)||release.id==structure.root.id&&counts.contains(total);
              if(matches.length>1&&!complete&&!release.confirmsDate(date))continue;
              final source=CatalogSourceDetail(package:key.package,version:runtime.extension.version,
                name:runtime.extension.name,url:key.url,detail:detail,releaseHint:release.id,
                releaseDate:date,reportedCount:comparableCount(release,item),reportedId:item.anilistId,
                verifiedRelease:release.confirmsDate(date));
              if(UnifiedEpisodeCatalog.identify(structure,source)!=null)accepted.add(source);
            }catch(_){}
          }
          // Never choose arbitrarily when two destinations remain plausible,
          // or another plausible candidate could not be inspected.
          if(inspected==matches.length&&accepted.length==1&&active(runtime)){
            final source=accepted.single;
            if(seen.add(source.key)){
              if(detailRevision==CatalogDetailCache.shared.revision)CatalogDetailCache.shared.put(runtime,source.url,source.detail,finished:release.finished);
              onFound(source);
            }
          }
        }
      }
    }
    if(runtimes.isEmpty)return;
    final timer=Timer(const Duration(seconds:25),()=>cancellation.cancel('Catalog budget exhausted'));
    try{await Future.wait(List.generate(runtimes.length.clamp(1,3).toInt(),(_)=>worker()));}
    finally{timer.cancel();}
  }
}
