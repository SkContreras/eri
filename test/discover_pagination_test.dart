import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/discover_pagination.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/infinite_scroller.dart';

ExtensionListItem item(String title, String url, {String? date}) =>
    ExtensionListItem(title: title, url: url, releaseDate: date);

class _Source extends ExtensionService {
  _Source(String package) {
    extension = Extension(package: package, name: package, author: '',
      version: '1', lang: 'es', license: '', type: ExtensionType.bangumi,
      webSite: 'https://example.invalid');
  }
  final calls = <int>[];
  final pending = <Completer<List<ExtensionListItem>>>[];
  @override
  Future<List<ExtensionListItem>> latest(int page) {
    calls.add(page);
    final result = Completer<List<ExtensionListItem>>();
    pending.add(result);
    return result.future;
  }
}

Future<void> tick() => Future<void>.delayed(Duration.zero);

void main() {
  test('anime search carries its known release ID and preserves the title', () {
    const title = 'Alias: segunda temporada & especial';
    final route = Uri.parse(DiscoverNavigation.searchLocation(title,
      type: ExtensionType.bangumi, mediaId: 102));
    expect(route.path, '/search');
    expect(route.queryParameters, {'q': title, 'type': 'anime', 'animeId': '102'});
    expect(DiscoverNavigation.searchTarget(route), (type: ExtensionType.bangumi, mediaId: 102));
    expect(Uri.parse(DiscoverNavigation.searchLocation(title, type: ExtensionType.bangumi))
      .queryParameters, {'q': title, 'type': 'anime'});
    expect(Uri.parse(DiscoverNavigation.searchLocation('')).queryParameters, {'q': ''});
  });

  test('manga search round trips its own category and AniList ID', () {
    const title = 'Alias: edición & extra';
    final route = Uri.parse(DiscoverNavigation.searchLocation(title,
      type: ExtensionType.manga, mediaId: 73));
    expect(route.queryParameters, {'q': title, 'type': 'manga', 'mediaId': '73'});
    expect(DiscoverNavigation.searchTarget(route), (type: ExtensionType.manga, mediaId: 73));
  });
  final a = item('A', '/a');
  final b = item('B', '/b');

  test('duplicate-only intermediate page does not end pagination', () {
    final repeated = DiscoverPagination.advance([a], [a, item('A', ' /a ')],
      page: 2, noProgress: 0);
    expect(repeated.items, [a]);
    expect(repeated.noProgress, 1);
    expect(repeated.hasMore, isTrue);
    final next = DiscoverPagination.advance(repeated.items, [a,b],
      page: 3, noProgress: repeated.noProgress);
    expect(next.items, [a,b]);
    expect(next.noProgress, 0);
    expect(next.hasMore, isTrue);
  });

  test('empty page stops immediately and three consecutive duplicate pages stop safely', () {
    expect(DiscoverPagination.advance([a], [], page: 2, noProgress: 0).end,
      DiscoverPageEnd.emptyPage);
    var streak = 0;
    for (var page = 2; page <= 4; page++) {
      final result = DiscoverPagination.advance([a], [a, item('', '/invalid')],
        page: page, noProgress: streak);
      streak = result.noProgress;
      expect(result.hasMore, page < 4);
      if (page == 4) expect(result.end, DiscoverPageEnd.repeatedPages);
    }
  });

  test('duplicate pages advance independently and errors retry the same page', () async {
    final source = _Source('source');
    final controller = SearchPageController(adultPermission: () => false,
      permissionChanges: const Stream<void>.empty(), runtimes: () => [source],
      scheduler: DiscoverRequestScheduler());
    controller.onInit();
    controller.getRuntime();
    source.pending.last.complete([a]);
    await tick();
    final duplicate = controller.loadMore();
    source.pending.last.complete([a]);
    await duplicate;
    final result = controller.searchResultList.single;
    expect(result.page, 2);
    expect(result.hasMore, isTrue);
    final failed = controller.loadMore();
    source.pending.last.completeError(StateError('offline'));
    await failed;
    expect(result.page, 2);
    expect(result.noProgress, 1);
    expect(result.result, [a]);
    await controller.loadMore();
    expect(source.calls, [1,2,3]);
    final retry = controller.retryFailed();
    source.pending.last.complete([b]);
    await retry;
    expect(source.calls, [1,2,3,3]);
    expect(result.page, 3);
    expect(result.noProgress, 0);
    expect(result.result, [a,b]);
    controller.onClose();
  });

  test('route encoding round trips opaque destination IDs and native filters', () {
    const package = 'source.one';
    const url = '/中文?title=a+b&x=%2F#part';
    final detail = Uri.parse(DiscoverNavigation.detailLocation(package, url)!);
    expect(detail.path, '/detail');
    expect(detail.queryParameters, {'package': package, 'url': url});
    expect(DiscoverNavigation.detailTag(package,url),
      isNot(DiscoverNavigation.detailTag('source.two',url)));
    expect(DiscoverNavigation.detailLocation(package, ' '), isNull);
    expect(DiscoverNavigation.sourceLocation(null,''), isNull);
    final source = Uri.parse(DiscoverNavigation.sourceLocation(package,'中文 & anime',
      filters: {'genre':['id:fantasy+'], 'year':['2024'], 'unknown':['private']})!);
    expect(source.path, '/search_extension');
    expect(source.queryParameters['keyWord'], '中文 & anime');
    expect(DiscoverNavigation.sourceFilters(source),
      {'genre':['id:fantasy+'], 'year':['2024']});
  });

  testWidgets('desktop scroll notifications cannot start duplicate loads and failures unlock the next load', (tester) async {
    final pending = <Completer<void>>[];
    late BuildContext childContext;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: InfiniteScroller(
      refreshOnStart: false, onRefresh: () async {},
      onLoad: () { final c = Completer<void>(); pending.add(c); return c.future; },
      child: Builder(builder: (context) { childContext = context; return const SizedBox.expand(); }),
    ))));
    void notify() => ScrollUpdateNotification(
      metrics: FixedScrollMetrics(minScrollExtent: 0, maxScrollExtent: 300,
        pixels: 290, viewportDimension: 200, axisDirection: AxisDirection.down,
        devicePixelRatio: 1), context: childContext, scrollDelta: 1,
    ).dispatch(childContext);
    notify(); notify(); notify();
    expect(pending, hasLength(1));
    pending.single.completeError(StateError('offline'));
    await tester.pump();
    notify();
    expect(pending, hasLength(2));
    pending.last.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('grouped title opens an exact source URL and rejects repeated taps during navigation', (tester) async {
    final one = _Source('One'), two = _Source('Two');
    final text = TextEditingController();
    addTearDown(text.dispose);
    final opened = <String>[];
    final pending = Completer<void>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources: [
        SearchResult(runitme: one, result: [item('Shared','/one?x=a&b',date:'2024')], completed:true),
        SearchResult(runitme: two, result: [item('Shared','/two',date:'2024')], completed:true),
      ], query:'', type:null, controller:text, onSearch:(_) {}, onType:(_) {},
      onMore:() {}, onSource:(_) {},
      onOpenDetail: (match) {
        opened.add(DiscoverNavigation.detailLocation(match.source.package, match.item.url)!);
        return pending.future;
      },
    ))));
    final poster = tester.widget<DiscoverPoster>(find.byType(DiscoverPoster));
    poster.onTap();
    poster.onTap();
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsNothing);
    expect(opened, [DiscoverNavigation.detailLocation('One','/one?x=a&b')]);
    poster.onTap();
    await tester.pumpAndSettle();
    expect(find.byType(SimpleDialog), findsNothing);
    expect(opened, hasLength(1));
    pending.complete();
    await tester.pump();
  });

  testWidgets('a stale poster cannot open a result removed from the catalog', (tester) async {
    final source = _Source('Source');
    final text = TextEditingController();
    addTearDown(text.dispose);
    var opened = 0;
    Widget screen(List<ExtensionListItem> rows) => MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources:[SearchResult(runitme:source, result:rows, completed:true)], query:'',
      type:null, controller:text, onSearch:(_) {}, onType:(_) {}, onMore:() {}, onSource:(_) {},
      onOpenDetail: (_) async { opened++; },
    )));
    await tester.pumpWidget(screen([a]));
    final stale = tester.widget<DiscoverPoster>(find.byType(DiscoverPoster));
    await tester.pumpWidget(screen([b]));
    stale.onTap();
    await tester.pump();
    expect(opened, 0);
  });
}
