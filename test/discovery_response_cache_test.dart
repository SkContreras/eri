import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discovery_cache_policy.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';

class _Runtime extends ExtensionService{
  _Runtime({bool adult=false}){
    extension=Extension(package:'source',name:'Source',version:'1',author:'',
      lang:'es',license:'',type:ExtensionType.bangumi,webSite:'https://example.invalid',nsfw:adult);
    isinit=true;
  }
}

void main(){
  test('freshness is separate from retention and null responses are brief',(){
    final now=DateTime.utc(2026,12,10);
    Map<String, Object?> entry(Duration age,Object? data)=>{'at':now.subtract(age).millisecondsSinceEpoch,'data':data};
    final old=entry(const Duration(hours:2),{'recent':<Object?>[]});
    expect(DiscoveryCachePolicy.usable(old,'home.catalog.v1',now),isFalse);
    expect(DiscoveryCachePolicy.usable(old,'home.catalog.v1',now,stale:true),isTrue);
    expect(DiscoveryCachePolicy.usable(entry(const Duration(days:1),{}),'home.catalog.v1',now,stale:true),isFalse);
    expect(DiscoveryCachePolicy.usable(entry(const Duration(hours:48),{'status':'FINISHED'}),'title.foo',now),isTrue);
    expect(DiscoveryCachePolicy.usable(entry(const Duration(hours:3),{'status':'RELEASING'}),'title.foo',now),isFalse);
    expect(DiscoveryCachePolicy.usable(entry(const Duration(minutes:5),null),'title.foo',now,stale:true),isFalse);
    expect(DiscoveryCachePolicy.usable(entry(const Duration(seconds:-1),{}),'title.foo',now),isFalse);
  });

  test('in-flight identical requests share a future; failures are retryable',()async{
    final flights=CacheSingleFlight<String,int>();
    final pending=Completer<int>();
    var calls=0;
    Future<int> load(){calls++;return pending.future;}
    final a=flights.run('same',load),b=flights.run('same',load);
    expect(a,same(b));expect(calls,1);
    pending.complete(4);
    expect(await Future.wait([a,b]),[4,4]);
    await expectLater(flights.run('same',()async=>throw StateError('offline')),throwsStateError);
    expect(await flights.run('same',()async=>9),9);
  });

  test('disk payload survives restart, has bounded size and scoped purge',()async{
    final dir=await Directory.systemTemp.createTemp('discovery-cache-');
    Hive.init(dir.path);
    LazyBox<dynamic>? box;
    try{
      box=await Hive.openLazyBox('responses');
      var cache=DiscoveryResponseCache(box);
      final at=DateTime.now().millisecondsSinceEpoch;
      const rec='sameeri.discovery.v3.rec.title.abc';
      const meta='sameeri.discovery.v3.meta.series.installment.1';
      final entry={'at':at,'data':{'title':'日本語','id':1}};
      expect(await cache.put(rec,entry,const Duration(days:1)),isTrue);
      expect(await cache.put(meta,entry,const Duration(days:1)),isTrue);
      expect(await cache.put('sameeri.discovery.v3.rec.title.large',
        {'at':at,'data':List.filled(DiscoveryResponseCache.maxEntryBytes+1,'x').join()},
        const Duration(days:1)),isFalse);
      expect(await cache.put('sameeri.discovery.v3.rec.title.denied',entry,const Duration(days:1),
        allowed:()=>false),isFalse);
      await box.close();
      box=await Hive.openLazyBox('responses');
      cache=DiscoveryResponseCache(box);
      expect(await cache.read(rec,DateTime.now()),entry);
      expect(await cache.read(meta,DateTime.now()),entry);
      await cache.clearScope(true);
      expect(await cache.read(rec,DateTime.now()),isNull);
      expect(await cache.read(meta,DateTime.now()),entry);
      expect(await cache.read(meta,DateTime.now().add(const Duration(days:2))),isNull);
    }finally{
      if(box?.isOpen==true)await box!.close();
      await Hive.close();
      await dir.delete(recursive:true);
    }
  });

  test('page LRU expires, bounds entries, and invalidates same-version replacements',(){
    var now=DateTime.utc(2026,12,10);
    final cache=CatalogPageCache(clock:()=>now),source=_Runtime(),replacement=_Runtime();
    final rows=[ExtensionListItem(title:'Anime',url:'/anime')];
    cache.put(source,'',rows);
    expect(cache.read(source,''),rows);
    expect(cache.read(replacement,''),isNull);
    now=now.add(const Duration(seconds:45));
    expect(cache.read(source,''),isNull);
    for(var i=0;i<=CatalogPageCache.maxEntries;i++){cache.put(source,'q$i',rows);}
    expect(cache.read(source,'q0'),isNull);
    expect(cache.read(source,'q12'),rows);
    cache.retainRuntimes([replacement]);
    expect(cache.read(source,'q12'),isNull);
    final adult=_Runtime(adult:true);
    cache.put(adult,'q',rows);
    expect(cache.read(adult,'q'),isNull);
  });

  test('verified detail TTL differs for finished and airing releases',(){
    var now=DateTime.utc(2026,12,10);
    final cache=CatalogDetailCache(clock:()=>now),source=_Runtime();
    final detail=ExtensionDetail(title:'Anime');
    cache.put(source,'/finished',detail,finished:true);
    cache.put(source,'/airing',detail,finished:false);
    now=now.add(const Duration(minutes:2));
    expect(cache.read(source,'/airing'),isNull);
    expect(cache.read(source,'/finished'),same(detail));
    cache.retainRuntimes([_Runtime()]);
    expect(cache.read(source,'/finished'),isNull);
  });

  test('expiry, replacement and clock rollback keep only valid source evidence', () {
    var now = DateTime.utc(2026, 12, 10);
    final pages = CatalogPageCache(clock: () => now);
    final source = _Runtime();
    final original = ExtensionListItem(title: 'First', url: '/match');
    final recent = ExtensionListItem(title: 'Recent', url: '/match');
    pages.put(source, 'search', [original]);
    now = now.add(const Duration(seconds: 5));
    pages.put(source, '', [recent]);
    expect(pages.findByUrl(source, '/match'), same(recent));
    expect(pages.findByUrl(_Runtime(), '/match'), isNull);
    now = now.add(const Duration(seconds: 45));
    expect(pages.findByUrl(source, '/match'), same(original));
    pages.put(source, 'search', [recent]);
    now = now.subtract(const Duration(seconds: 2));
    expect(pages.read(source, 'unknown'), isNull);
    now = now.add(const Duration(seconds: 2));
    expect(pages.read(source, 'search'), isNull);
  });

  test('page budget counts replacements, hits, purge and invalidation', () {
    final pages = CatalogPageCache();
    final source = _Runtime();
    final item = ExtensionListItem(title: 'Title', url: '/show');
    final rows = List.filled(CatalogPageCache.maxRows ~/ 2, item);
    pages.put(source, 'first', rows);
    pages.put(source, 'second', rows);
    pages.put(source, 'first', rows);
    expect(pages.read(source, 'first'), rows);
    expect(pages.read(source, 'second'), rows);
    pages.put(source, 'third', [item]);
    expect(pages.read(source, 'first'), isNull);
    expect(pages.read(source, 'second'), rows);
    expect(() => pages.read(source, 'third')!.clear(), throwsUnsupportedError);
    pages.invalidatePackage(source.extension.package);
    expect(pages.revision, 1);
    expect(pages.findByUrl(source, '/show'), isNull);
    pages.put(source, 'one', rows);
    pages.put(source, 'two', rows);
    expect(pages.read(source, 'one'), rows);
    pages.clear();
    expect(pages.revision, 2);
    expect(pages.read(source, 'two'), isNull);
  });

  test('oversized or unavailable detail cannot displace an accepted result', () {
    final cache = CatalogDetailCache();
    final source = _Runtime();
    final detail = ExtensionDetail(title: 'Small');
    cache.put(source, '/show', detail, finished: true);
    cache.put(source, '/show', ExtensionDetail(title: 'a' * CatalogDetailCache.maxUnits),
        finished: true);
    expect(cache.read(source, '/show'), same(detail));
    source.isinit = false;
    expect(cache.read(source, '/show'), isNull);
    source.isinit = true;
    cache.invalidatePackage(source.extension.package);
    expect(cache.read(source, '/show'), isNull);
  });
}
