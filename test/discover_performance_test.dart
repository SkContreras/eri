import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/discover_metadata_controller.dart';
import 'package:jiruhub/data/services/discover_pagination.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/catalog_results.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

class _Source extends ExtensionService {
  _Source(String package) {
    extension = Extension(package: package, name: package, author: '',
      version: '1', lang: 'es', license: '', type: ExtensionType.bangumi,
      webSite: 'https://example.invalid');
  }
  int calls = 0;
  @override
  Future<List<ExtensionListItem>> latest(int page) async {
    calls++;
    return List.generate(100, (i) => item('${extension.package}-$page-$i'));
  }
}
ExtensionListItem item(String id) => ExtensionListItem(title: id, url: '/$id');
SearchResult result(_Source source, List<ExtensionListItem> rows) =>
    SearchResult(runitme: source, result: rows, completed: true);

void main() {
  test('per-source quotas never exceed the shared 1200-result budget', () {
    for (final count in [1, 2, 5, 6, 7, 174, 1201]) {
      final quotas = List.generate(count, (index) => DiscoverPagination.quota(index, count));
      expect(quotas.fold<int>(0, (a,b) => a+b),
        lessThanOrEqualTo(DiscoverPagination.maxCatalogItems));
      expect(quotas.every((q) => q >= 0 && q <= DiscoverPagination.maxSourceItems), isTrue);
    }
    expect(DiscoverPagination.quota(0, 1), 240);
  });

  test('reaching the cap retains earlier pages and never exceeds the limit', () {
    final first = item('first');
    final second = item('second');
    final third = item('third');
    final next = DiscoverPagination.advance([first], [first,second,third],
      page:2, noProgress:0, limit:2);
    expect(next.items, [first,second]);
    expect(next.end, DiscoverPageEnd.memoryLimit);
    expect(next.hasMore, isFalse);
    expect(() => next.items.add(third), throwsUnsupportedError);
  });

  test('duplicate-only or empty pages preserve the existing list identity', () {
    final first = item('first');
    final initial = [first];
    final result = DiscoverPagination.advance(initial, [first], page:2, noProgress:0);
    expect(identical(result.items, initial), isTrue);
    expect(result.hasMore, isTrue);
    expect(identical(DiscoverPagination.advance(initial, [], page:3, noProgress:1).items, initial), isTrue);
  });

  test('parallel sources stop at the shared cap and release results when leaving', () async {
    final sources = List.generate(7, (i) => _Source('s$i'));
    final c = SearchPageController(adultPermission: () => false,
      permissionChanges: const Stream<void>.empty(), runtimes: () => sources,
      scheduler: DiscoverRequestScheduler());
    c.onInit();
    c.isPageOpen = true;
    c.getRuntime();
    await Future<void>.delayed(Duration.zero);
    await c.loadMore();
    expect(c.searchResultList.fold<int>(0, (n,row) => n + row.result!.length), 1200);
    expect(c.searchResultList.every((row) => row.endReason == DiscoverPageEnd.memoryLimit), isTrue);
    await c.loadMore();
    expect(sources.every((source) => source.calls == 2), isTrue);
    c.pause();
    expect(c.searchResultList, isEmpty);
    c.onClose();
  });

  test('catalog grouping and projection are reused for status-only changes', () {
    final source = _Source('source');
    final row = result(source,[item('A'), item('B')]);
    final cache = CatalogResultsCache();
    final catalog = cache.resolve([row], '');
    final sorted = catalog.select(order:CatalogOrder.popular);
    row.completed = false;
    row.error = 'offline';
    expect(identical(cache.resolve([row], ''),catalog), isTrue);
    expect(identical(catalog.select(order:CatalogOrder.popular),sorted), isTrue);
    final projection = CatalogProjection(sorted);
    expect(identical(projection.sections,projection.sections),isTrue);
    row.result = [...row.result!,item('C')];
    final changed = cache.resolve([row],'');
    expect(identical(changed,catalog),isFalse);
    expect(changed.titles,hasLength(3));
    expect(identical(cache.resolve([row],'C'),changed),isFalse);
  });

  test('cache invalidates on evidence, permission-filtered sources and metadata changes', () {
    final source = _Source('source');
    final row = result(source,[item('A')]);
    final cache = CatalogResultsCache();
    final initial = cache.resolve([row],'');
    const evidence = {(package:'source',url:'/A'):CatalogEvidence(id:42)};
    final linked = cache.resolve([row],'',evidence:evidence);
    expect(identical(initial,linked),isFalse);
    expect(linked.titles.single.anilistId,42);
    final media = <CatalogMedia>[{'id':42,'isAdult':false,'title':{'romaji':'A'},'genres':['Drama']}];
    final enriched = cache.resolve([row],'',evidence:evidence,media:media);
    expect(enriched.titles.single.tags.keys,contains('drama'));
    expect(cache.resolve([],'',evidence:evidence,media:media).titles,isEmpty);
  });

  test('round-robin retains fair ordering for uneven catalogs', () {
    final catalog = CatalogResults([
      result(_Source('one'),[item('A1'),item('A2'),item('A3')]),
      result(_Source('two'),[item('B1')]),
      result(_Source('three'),[item('C1'),item('C2')]),
    ],'');
    expect(catalog.titles.map((row) => row.matches.first.item.title),
      ['A1','B1','C1','A2','C2','A3']);
  });

  test('thumbnail dimensions follow physical pixels within profile bounds', () {
    expect(DiscoverThumbnail.decodeSize(const Size(150,220),1),(width:150,height:220));
    expect(DiscoverThumbnail.decodeSize(const Size(151,221),1.25),(width:189,height:277));
    expect(DiscoverThumbnail.decodeSize(const Size(150,220),2),(width:300,height:440));
    expect(DiscoverThumbnail.decodeSize(const Size(19,27),1),(width:19,height:27));
    expect(DiscoverThumbnail.decodeSize(const Size(.1,.5),1),(width:1,height:1));
    expect(DiscoverThumbnail.decodeSize(Size.infinite,1),(width:384,height:576));
    expect(DiscoverThumbnail.decodeSize(const Size(4000,4000),3),(width:384,height:576));
    final provider = DiscoverThumbnail.provider('https://example.invalid/a.png',null,const Size(150,220),2) as ResizeImage;
    expect(provider.width,300);
    expect(provider.height,440);
    expect(provider.policy,ResizeImagePolicy.fit);
    expect(provider.allowUpscaling,isFalse);
  });

  testWidgets('only thumbnail covers use the bounded decoder; normal covers stay full-size', (tester) async {
    const address = 'https://example.invalid/poster.png';
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body:SizedBox(width:150,height:220,
      child:Cover(alt:'A',url:address,headers:{'Cookie':'secret'},thumbnail:true)))));
    final thumbnail = tester.widget<DiscoverThumbnail>(find.byType(DiscoverThumbnail));
    expect(thumbnail.headers,isNull);
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image,isA<ResizeImage>());
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body:SizedBox(width:150,height:220,
      child:Cover(alt:'A',url:address,headers:null)))));
    expect(find.byType(CacheNetWorkImagePic),findsOneWidget);
    expect(find.byType(DiscoverThumbnail),findsNothing);
  });

  testWidgets('large catalog constructs only visible and nearby posters', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final row = result(_Source('source'),List.generate(240,(i) => item('Title $i')));
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
      sources:[row],query:'',type:null,controller:controller,
      onSearch:(_) {},onType:(_) {},onMore:() {},onSource:(_) {},
    ))));
    await tester.pumpAndSettle();
    final posters = find.byType(DiscoverPoster);
    final first = tester.element(posters.first);
    final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    expect(posters.evaluate().length, inExclusiveRange(0, 80));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(first.mounted, isFalse);
    expect(posters.evaluate().length, inExclusiveRange(0, 80));
    expect(tester.widget<DiscoverPoster>(posters.last).title, 'Title 239');
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(tester.widget<DiscoverPoster>(posters.first).title, 'Title 0');
    expect(tester.takeException(),isNull);
  });

  testWidgets('a hidden search interrupts enrichment without losing its rows', (tester) async {
    final source = _Source('source');
    final row = result(source, [item('A')]);
    final first = Completer<List<CatalogMedia>>();
    var reads = 0, lookups = 0;
    bool Function()? cancelled;
    final metadata = DiscoverMetadataController(
      onlineAllowed: () => true,
      homeCache: () => [],
      readEvidence: (_) async {
        reads++;
        return const CatalogEvidence();
      },
      lookup: (titles, token) async {
        lookups++;
        if (lookups == 1) {
          cancelled = () => token.isCancelled;
          return first.future;
        }
        return [];
      },
      debounce: Duration.zero, spacing: Duration.zero,
    );
    addTearDown(metadata.dispose);
    metadata.setVisible(false);
    metadata.update([row], 'session');
    await tester.pump(const Duration(milliseconds: 2));
    expect(reads, 0);
    metadata.setVisible(true);
    await tester.pump(const Duration(milliseconds: 2));
    expect(lookups, 1);
    metadata.setVisible(false);
    expect(cancelled!(), isTrue);
    first.complete([{'id': 11, 'isAdult': false}]);
    await tester.pump(const Duration(milliseconds: 5));
    expect(metadata.media, isEmpty);
    metadata.setVisible(true);
    await tester.pump(const Duration(milliseconds: 5));
    expect(reads, 1);
    expect(lookups, 2);
    expect(metadata.loading, isFalse);
  });

  testWidgets('metadata controller ignores status-only notifications without rescheduling work', (tester) async {
    final source = _Source('source');
    final row = result(source,[item('A')]);
    int reads = 0, updates = 0;
    final metadata = DiscoverMetadataController(
      onlineAllowed: () => false, homeCache: () => [],
      readEvidence: (_) async { reads++; return const CatalogEvidence(); },
      debounce: Duration.zero, spacing: Duration.zero);
    metadata.addListener(() => updates++);
    metadata.update([row],'session');
    await tester.pump(const Duration(milliseconds:1));
    final before = updates;
    row.completed = false;
    metadata.update([row],'session');
    await tester.pump(const Duration(milliseconds:1));
    expect(updates,before);
    expect(reads,1);
    metadata.dispose();
  });
}
