import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/pages/search/catalog_results.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';

ExtensionFilter field(String title, Map<String, String> options, {int min = 0}) =>
    ExtensionFilter(title: title, min: min, max: 1, defaultOption: 'any',
      options: {'any': 'All', ...options});
final schema = {
  'genre': field('Genre', {'g1': 'Fantasy', 'g2': 'Drama'}),
  'year': field('Year', {'2024': '2024', '2023': '2023'}),
};
ExtensionListItem item(String title, {String? url, int? popularity,
    String? date, List<String> tags = const []}) =>
    ExtensionListItem(title: title, url: url ?? '/$title',
      popularity: popularity, releaseDate: date, tags: tags);

class _Source extends ExtensionService {
  _Source(String package, {bool native = false,
      ExtensionType type = ExtensionType.bangumi, this.failSchema = false}) {
    extension = Extension(package: package, name: package, version: '1',
      author: '', lang: 'en', license: '', webSite: 'https://example.invalid',
      type: type, discoverFilters: native);
  }
  final bool failSchema;
  int probes = 0;
  final calls = <({String query, int page, Map<String, List<String>>? filter})>[];
  @override
  Future<Map<String, ExtensionFilter>> createFilter({Map<String, List<String>>? filter}) async {
    probes++;
    if (failSchema) throw StateError('offline');
    return schema;
  }
  @override
  Future<List<ExtensionListItem>> latest(int page) => search('', page);
  @override
  Future<List<ExtensionListItem>> search(String kw, int page, {Map<String, List<String>>? filter}) async {
    calls.add((query: kw, page: page, filter: filter));
    return [item('Fixture $page', date: '2024', tags: ['Fantasy'])];
  }
}

SearchResult result(String package, List<ExtensionListItem> rows,
    {ExtensionType type = ExtensionType.bangumi}) => SearchResult(
    runitme: _Source(package, type: type), result: rows, completed: true);
class _SlowSchema extends _Source {
  _SlowSchema():super('slow',native:true);
  final pending=Completer<Map<String,ExtensionFilter>>();
  @override
  Future<Map<String,ExtensionFilter>> createFilter({Map<String,List<String>>? filter}){
    probes++;return pending.future;
  }
}

Future<void> tick() => Future<void>.delayed(Duration.zero);

void main() {
  test('explicit native contract maps only compatible labels and years', () {
    expect(DiscoverFilters.native(schema, (tag: '  FANTASY ', year: 2024)),
      {'genre': ['g1'], 'year': ['2024']});
    expect(DiscoverFilters.native(schema, (tag: 'Unknown', year: 2024)), {'year': ['2024']});
    expect(DiscoverFilters.native(schema, DiscoverFilters.empty), isEmpty);
    expect(DiscoverFilters.compatible({...schema, 'status': field('Status', {'a': 'A'})}), isEmpty);
    expect(DiscoverFilters.compatible({'genre': field('Genre', {'g1': 'Fantasy'}, min: 1)}), isEmpty);
    expect(DiscoverFilters.native({'genre': field('Genre', {'a': 'Drama', 'b': ' drama '})},
      (tag: 'drama', year: null)), isEmpty);
    expect(DiscoverFilters.tags(schema).keys, containsAll(['fantasy', 'drama']));
    expect(DiscoverFilters.years(schema), [2024, 2023]);
  });

  test('native flag is opt-in and backwards compatible with legacy manifests', () {
    const legacy = '''
// ==MiruExtension==
// @name Demo
// @package demo
// @author Demo
// @version v1
// @lang en
// @license MIT
// @type bangumi
// @webSite https://example.invalid
// ==/MiruExtension==
''';
    expect(ExtensionUtils.parseExtension(legacy).discoverFilters, isFalse);
    final native = ExtensionUtils.parseExtension(legacy.replaceFirst(
      '// ==/MiruExtension==', '// @discoverFilters true\n// ==/MiruExtension=='));
    expect(native.discoverFilters, isTrue);
    expect(Extension.fromJson(native.toJson()).discoverFilters, isTrue);
  });

  test('slow optional filter schema does not block first-page completion',()async{
    final source=_SlowSchema();
    final controller=SearchPageController(adultPermission:()=>false,
      permissionChanges:const Stream<void>.empty(),runtimes:()=>[source],
      scheduler:DiscoverRequestScheduler());
    controller.onInit();controller.getRuntime();
    await tick();
    expect(source.probes,1);
    expect(controller.searchResultList.single.completed,isTrue);
    expect(controller.searchResultList.single.result,isNotEmpty);
    expect(controller.searchResultList.single.nativeSchema,isNull);
    source.pending.complete(schema);
    await tick();
    expect(controller.searchResultList.single.nativeSchema,isNotNull);
    controller.onClose();
  });

  test('native filters restart only affected sources and preserve mapped values', () async {
    final native = _Source('native', native: true);
    final local = _Source('local');
    final broken = _Source('broken', native: true, failSchema: true);
    final controller = SearchPageController(adultPermission: () => false,
      permissionChanges: const Stream<void>.empty(),
      runtimes: () => [native, local, broken], scheduler: DiscoverRequestScheduler());
    controller.onInit();
    controller.getRuntime();
    await tick();
    await tick();
    expect(native.probes, 1);
    expect(local.probes, 0);
    expect(controller.searchResultList.every((s) => s.completed), isTrue);
    controller.setFilters((tag: 'fantasy', year: 2024));
    await tick();
    await tick();
    expect(native.calls.last.filter, {'genre': ['g1'], 'year': ['2024']});
    expect(controller.searchResultList.first.nativeSelection, (tag: 'fantasy', year: 2024));
    expect(local.calls.last.filter, isNull);
    expect(broken.calls.last.filter, isNull);
    expect(local.calls, hasLength(1));
    expect(broken.calls, hasLength(1));
    expect(controller.searchResultList.every((s) => s.error == null), isTrue);
    await controller.loadMore();
    expect(native.calls.last.page, 2);
    expect(native.calls.last.filter, {'genre': ['g1'], 'year': ['2024']});
    final loaded = controller.searchResultList[1].result;
    controller.setFilters((tag: 'drama', year: 2024));
    await tick();
    expect(native.calls.last.filter, {'genre': ['g2'], 'year': ['2024']});
    expect(local.calls, hasLength(2));
    expect(controller.searchResultList[1].result, same(loaded));
    expect(controller.searchResultList[1].page, 2);
    controller.getRuntime(type: ExtensionType.manga);
    expect(controller.filterSelection, DiscoverFilters.empty);
    expect(controller.searchResultList, isEmpty);
    controller.onClose();
  });

  test('type and facets submit together without a preliminary unfiltered request', () async {
    final video = _Source('video', native: true);
    final book = _Source('book', native: true, type: ExtensionType.manga);
    final controller = SearchPageController(adultPermission: () => false,
      permissionChanges: const Stream<void>.empty(), runtimes: () => [video, book],
      scheduler: DiscoverRequestScheduler());
    controller.onInit();
    addTearDown(controller.onClose);
    controller.getRuntime(type: ExtensionType.manga, filters: (tag: 'drama', year: 2023));
    await tick();
    expect(video.calls, isEmpty);
    expect(book.calls.single.filter, {'genre': ['g2'], 'year': ['2023']});
    expect(controller.filterSelection, (tag: 'drama', year: 2023));
  });

  test('results retain native evidence for missing metadata and reject conflicts', () {
    final native = result('native', [
      item('Verified by the source'),
      item('Wrong year', date: '2022'),
      item('Partial tags', tags: ['Drama']),
    ])..nativeSelection = (tag: 'Fantasy', year: 2024);
    final partial = result('partial', [
      item('Unknown year'),
      item('Year from metadata', date: '2024'),
    ])..nativeSelection = (tag: 'fantasy', year: null);
    final legacy = result('legacy', [item('Unverified')]);
    final cache = CatalogResultsCache();
    List<String> names() => cache.resolve([native, partial, legacy], '')
      .select(tag: 'Fantasy', year: 2024)
      .map((row) => row.matches.single.item.title).toList();
    expect(names(), ['Verified by the source', 'Year from metadata', 'Partial tags']);
    native.nativeSelection = DiscoverFilters.empty;
    expect(names(), ['Year from metadata']);
  });

  test('relative popularity does not compare raw follower counts across providers', () {
    final catalog = CatalogResults([
      result('small', [item('Small top', popularity: 10), item('Small low', popularity: 1)]),
      result('large', [item('Large low', popularity: 10000), item('Large top', popularity: 1000000)]),
      result('isolated', [item('Unknown relative rank', popularity: 99999999)]),
      result('same package manga', [item('Manga top', popularity: 500),
        item('Manga low', popularity: 400)], type: ExtensionType.manga),
    ], '');
    final byTitle = {for (final title in catalog.titles) title.matches.first.item.title: title};
    expect(byTitle['Small top']!.relativePopularity, .75);
    expect(byTitle['Large top']!.relativePopularity, .75);
    expect(byTitle['Large low']!.relativePopularity, .25);
    expect(byTitle['Manga top']!.relativePopularity, .75);
    expect(byTitle['Unknown relative rank']!.relativePopularity, isNull);
    final ordered = catalog.select(order: CatalogOrder.popular);
    expect(ordered.take(3).map((t) => t.matches.first.item.title),
      unorderedEquals(['Small top', 'Large top', 'Manga top']));
    expect(ordered.last.matches.first.item.title, 'Unknown relative rank');
  });

  test('ties and multi-source counts are normalized without selecting a raw maximum', () {
    final catalog = CatalogResults([
      result('A', [item('Shared', date: '2024', popularity: 3), item('A2', popularity: 3)]),
      result('B', [item('Shared', date: '2024', popularity: 20000), item('B2', popularity: 10000)]),
    ], '');
    final group = catalog.titles.first;
    expect(group.matches, hasLength(2));
    expect(group.popularity, isNull);
    expect(group.relativePopularity, .625);
    expect(catalog.titles.firstWhere((t) => t.matches.first.item.title == 'A2').relativePopularity, .5);
  });

  test('draft copy cannot change applied filter values by mutation', () {
    final applied = {'genre': ['old']};
    final draft = DiscoverFilters.copy(applied);
    draft['genre']!.add('new');
    expect(applied['genre'], ['old']);
  });

  testWidgets('local-only empty results explain scope and expose more pages', (tester) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    final source = result('legacy', [item('One', tags: ['Drama'])]);
    source.hasMore = true;
    var more = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources: [source], query: '', type: ExtensionType.bangumi,
      controller: text, onSearch: (_) {}, onType: (_) {}, onMore: () => more++, onSource: (_) {},
      filterSelection: (tag: 'fantasy', year: null),
    ))));
    expect(find.byTooltip('search.local-filter-scope'), findsOneWidget);
    expect(find.text('search.no-loaded-matches'), findsOneWidget);
    expect(find.byType(DiscoverPoster), findsNothing);
    await tester.ensureVisible(find.text('search.more-filtered'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('search.more-filtered'));
    expect(more, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('category changes clear incompatible filters and keep visible catalog', (tester) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    Widget screen(ExtensionType type) => MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources: type == ExtensionType.bangumi
        ? [result('A', [item('One', tags: ['Drama'])])]
        : [result('B', [item('Comic', tags: ['Action'])], type: type)],
      query: '', type: type, controller: text, onSearch: (_) {}, onType: (_) {},
      onMore: () {}, onSource: (_) {},
    )));
    await tester.pumpWidget(screen(ExtensionType.bangumi));
    await tester.tap(find.text('search.filter (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('search.tag'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Drama'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('discover-apply')));
    await tester.tap(find.byKey(const ValueKey('discover-apply')));
    await tester.pumpAndSettle();
    expect(find.text('search.filter (2)'), findsOneWidget);
    await tester.pumpWidget(screen(ExtensionType.manga));
    await tester.pumpAndSettle();
    expect(find.text('Comic'), findsOneWidget);
    expect(find.text('search.filter (1)'), findsOneWidget);
    expect(find.text('extension-type.comic'), findsOneWidget);
    expect(find.text('Drama'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
