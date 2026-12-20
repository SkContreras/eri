import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/catalog_results.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';

class Source extends ExtensionService {
  Source(String package, {ExtensionType type = ExtensionType.bangumi, bool adult = false}) {
    extension = Extension(package: package, name: package, nsfw: adult, author: '', version: '1',
        lang: 'es', license: '', type: type, webSite: '');
  }

  final pages = <int, Completer<List<ExtensionListItem>>>{};
  final queries = <String, Completer<List<ExtensionListItem>>>{};
  @override
  Future<List<ExtensionListItem>> search(String kw, int page, {Map<String, List<String>>? filter}) =>
      (queries[kw] ??= Completer<List<ExtensionListItem>>()).future;

  @override
  Future<List<ExtensionListItem>> latest(int page) =>
      (pages[page] ??= Completer<List<ExtensionListItem>>()).future;
}

SearchResult result(String package, List<ExtensionListItem> rows, {ExtensionType type = ExtensionType.bangumi}) =>
    SearchResult(runitme: Source(package, type: type), result: rows, completed: true);

void main() {
  test('ranking keeps round-robin ties and prioritizes the requested manga ID', () {
    ExtensionListItem item(String title, int id) =>
        ExtensionListItem(title: title, url: '/$id', anilistId: id);
    final catalog = CatalogResults([
      result('a', [item('Kumo 3', 1), item('KUMO', 2), item('Cloud', 3)],
          type: ExtensionType.manga),
      result('b', [item('Kumo 2', 4), item(' Kumo ', 5), item('Cloud II', 6)],
          type: ExtensionType.manga),
    ], 'kumo', preferredMangaId: 6);
    expect(catalog.titles.map((row) => row.matches.single.item.anilistId),
        [6, 2, 5, 1, 4, 3]);
  });

  test('a typed deep link does not query sources from the previous category', () async {
    final anime = Source('anime');
    final book = Source('book', type: ExtensionType.manga);
    final c = SearchPageController(runtimes: () => [anime, book],
        permissionChanges: const Stream<void>.empty(), adultPermission: () => false);
    c.onStart();
    addTearDown(c.onDelete);
    c.getRuntime(type: ExtensionType.manga);
    await Future<void>.delayed(Duration.zero);
    book.pages[1]?.complete([]);
    c.getRuntime(type: ExtensionType.bangumi, query: 'A', resetFilters: true);
    await Future<void>.delayed(Duration.zero);
    expect(book.queries, isEmpty);
    expect(anime.queries.keys, ['A']);
    anime.queries['A']!.complete([ExtensionListItem(title: 'A', url: '/a')]);
    await Future<void>.delayed(Duration.zero);
    expect(c.searchResultList.single.result?.single.url, '/a');
  });

  final first = ExtensionListItem(title: 'Vela', url: '/v', tags: ['Drama'], popularity: 4, releaseDate: '2024-03');
  final second = ExtensionListItem(title: 'Faro', url: '/f', tags: ['Aventura'], popularity: 30, releaseDate: '2021');
  final unknown = ExtensionListItem.fromJson({'title': 'Costa', 'url': '/c'});

  test('grouping, tags, year and ordering keep real sources and put unknowns last', () {
    final catalog = CatalogResults([
      result('A', [first, unknown]),
      result('B', [ExtensionListItem(title: ' vela ', url: 'other', releaseDate: '2024', popularity: 8, tags: ['DRAMA', 'Mar']), second]),
      result('C', [ExtensionListItem(title: 'Vela', url: '/comic')], type: ExtensionType.manga),
    ], '');
    expect(catalog.titles, hasLength(4));
    expect(catalog.select(tag: 'mar', year: 2024).single.matches, hasLength(2));
    expect(catalog.select(order: CatalogOrder.popular).first.matches.first.item, same(second));
    expect(catalog.select(order: CatalogOrder.newest).first.matches.first.item, same(first));
    expect(catalog.select(order: CatalogOrder.oldest).first.matches.first.item, same(second));
    expect(catalog.select(tag: 'mar', year: 2021), isEmpty);
    expect(CatalogResults([result('A', [second, first])], 'vela').titles.first.matches.first.item, same(first));
  });

  test('optional metadata tolerates legacy, partial dates and malformed records', () {
    final item = ExtensionListItem.fromJson({'title':'A', 'url':'/a', 'releaseDate':2024, 'popularity':0,
        'tags':['  Mar ', 12, 'Mar']});
    expect(item.releaseDate, '2024');
    expect(item.popularity, 0);
    expect(item.tags, ['Mar']);
    expect(ExtensionListItem.fromJson(item.toJson()).tags, ['Mar']);
    expect(ExtensionListItem.readReleaseDate('2024-02-29'), '2024-02-29');
    expect(ExtensionListItem.readReleaseDate('2023-02-29'), isNull);
    expect(ExtensionListItem.readReleaseDate('2024-20'), isNull);
    expect(ExtensionListItem.readPopularity(-1), isNull);
    expect(unknown.popularity, isNull);
  });

  test('cache enrichment requires an unambiguous nonadult anime alias', () {
    final seed = {'id': 1, 'isAdult': false, 'title': {'english': 'Costa'}, 'popularity': 80,
      'startDate': {'year': 2024, 'month': 3, 'day': 8}, 'genres': ['Mar'],
      'tags': [{'name': 'Secret', 'isMediaSpoiler': true}]};
    final dated = ExtensionListItem(title: 'Costa', url: '/c', releaseDate: '2024');
    final sources = [result('A', [dated]), result('B', [unknown], type: ExtensionType.manga)];
    final catalog = CatalogResults(sources, '', cachedMedia: [seed]);
    expect(catalog.select(year: 2024, tag: 'mar').single.releaseDate, '2024-03-08');
    expect(catalog.tags.containsKey('secret'), isFalse);
    expect(catalog.titles.last.popularity, isNull);
    expect(CatalogResults(sources, '', cachedMedia: [seed, {...seed, 'id': 2}]).titles.first.popularity, isNull);
  });

  test('pagination deduplicates repeats, retries failed pages and ignores an obsolete load', () async {
    final a = Source('A');
    final c = SearchPageController(adultPermission: () => false,
      runtimes: () => [a],
      permissionChanges: const Stream<void>.empty(), scheduler: DiscoverRequestScheduler());
    c.searchResultList.add(SearchResult(runitme: a));
    final initial = c.getResult(0);
    a.pages[1]!.complete([first]);
    await initial;
    final fail = c.loadMore();
    a.pages.remove(2)!.completeError(StateError('offline'));
    await fail;
    expect(c.searchResultList.single.result, [first]);
    final retry = c.retryFailed();
    a.pages[2]!.complete([first, second]);
    await retry;
    final end = c.loadMore();
    a.pages[3]!.complete([second]);
    await end;
    expect(c.searchResultList.single.hasMore, isTrue);
    expect(c.searchResultList.single.result, [first, second]);
    final last = c.loadMore();
    a.pages[4]!.complete([]);
    await last;
    expect(c.searchResultList.single.hasMore, isFalse);
    c.onInit();
    c.search.value = 'old';
    await Future<void>.delayed(Duration.zero);
    c.search.value = 'new';
    await Future<void>.delayed(Duration.zero);
    expect(a.queries.containsKey('new'), isFalse, reason: 'same runtime is still busy');
    a.queries['old']!.complete([unknown]);
    await Future<void>.delayed(Duration.zero);
    a.queries['new']!.complete([second]);
    await Future<void>.delayed(Duration.zero);
    expect(c.searchResultList.single.result, [second]);
    c.onClose();
  });

  for (final width in [375.0, 1450.0]) {
    testWidgets('filters, search and source view at width $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      String? submitted, opened;
      await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: Scaffold(body: UnifiedCatalog(
        sources: [result('A', [first, second]), result('B', [first])],
        query: '', type: null, controller: controller, onSearch: (q) => submitted = q,
        onType: (_) {}, onMore: () {}, onSource: (s) => opened = s,
      ))));
      expect(find.byType(DiscoverPoster), findsNWidgets(2));
      await tester.tap(find.text('search.filter'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('search.tag'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Drama'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('discover-apply')));
      await tester.tap(find.byKey(const ValueKey('discover-apply')));
      await tester.pumpAndSettle();
      expect(find.byType(DiscoverPoster), findsOneWidget);
      await tester.tap(find.text('search.by-source'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.widgetWithText(TextButton, 'B'), 160,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'B'));
      expect(opened, 'B');
      tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Vela');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      expect(submitted, 'Vela');
      expect(tester.takeException(), isNull);
    });
  }
}
