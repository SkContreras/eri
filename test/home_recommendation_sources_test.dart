import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';
import 'package:jiruhub/views/widgets/home/home_catalog_details.dart';

class _Source extends ExtensionService {
  _Source(String package, this.lookup, {this.groups = const [], this.detailsFor}) {
    extension = Extension(package: package, name: package, version: '1', author: '',
        lang: '', license: '', type: ExtensionType.bangumi, webSite: '');
  }
  final Future<List<ExtensionListItem>> Function(String) lookup;
  final List<List<String>> groups;
  final Future<ExtensionDetail> Function(String)? detailsFor;
  final queries = <String>[];
  final details = <String>[];
  final episodes = <String>[];

  @override
  Future<List<ExtensionListItem>> search(String kw, int page, {Map<String, List<String>>? filter}) {
    queries.add(kw);
    return lookup(kw);
  }

  @override
  Future<ExtensionDetail> detail(String url) async {
    details.add(url);
    if (detailsFor != null) return detailsFor!(url);
    return ExtensionDetail(title: 'Alias',
      episodes: [for (final group in groups) ExtensionEpisodeGroup(title: '',
          urls: [for (final ep in group) ExtensionEpisode(name: ep, url: ep)])]);
  }

  @override
  Future<Object?> watch(String url) async {
    episodes.add(url);
    throw StateError('Home verification must never resolve a stream');
  }
}

class _QueuedSource extends _Source {
  _QueuedSource(super.package, super.lookup);

  @override
  Future<List<ExtensionListItem>> search(String kw, int page,
      {Map<String, List<String>>? filter}) =>
      runExtension(() => super.search(kw, page, filter: filter));
}

void main() {
  final settings = _SourceSettings();
  setUpAll(() => JiruHubStorage.settings = settings);

  test('cached and searched destinations agree on the current manual source', () async {
    final cached = _Source('cached', (_) async => throw StateError('excluded source'));
    final selected = _Source('selected', (_) async => [
      ExtensionListItem(title: 'Alias', url: '/selected'),
    ]);
    final sources = {'cached': cached, 'selected': selected};
    expect(HomeRecommendationSources.selectableSource('cached', sources), cached);
    settings.manualPackage = 'selected';
    addTearDown(() => settings.manualPackage = null);
    expect(HomeRecommendationSources.selectableSource('cached', sources), isNull);
    expect(HomeRecommendationSources.selectableSource('selected', sources), selected);
    expect(HomeRecommendationSources.selectableSource('selected', {'cached': cached}), isNull);
    expect(await HomeRecommendationSources.resolveTitle(['Alias'],
      sources: sources, current: () => true), (package: 'selected', url: '/selected'));
    expect(cached.queries, isEmpty);
  });
  test('a series source overrides the global manual package for a sequel and cached results', () async {
    settings.manualPackage = 'a';
    settings.seriesPackage = 'b';
    addTearDown(() {
      settings.manualPackage = null;
      settings.seriesPackage = null;
    });
    final a = _Source('a', (_) async => throw StateError('wrong extension'));
    final b = _Source('b', (_) async => [ExtensionListItem(title:'Alias',url:'/42')],
        groups: const [['1']]);
    final sources = {'a':a, 'b':b};
    for (final id in [42, 43]) {
      expect(HomeRecommendationSources.selectableSource('a', sources, releaseId:id), isNull);
      expect(HomeRecommendationSources.selectableSource('b', sources, releaseId:id), b);
      final selected = await HomeRecommendationSources.verify({
        'id':id, 'title':{'romaji':'Alias'},
      }, sources:sources, current:()=>true, budget:const Duration(seconds:2));
      expect(selected, (package:'b',url:'/42'));
    }
    expect(a.queries, isEmpty);
    expect(HomeRecommendationSources.selectableSource('a', sources, releaseId:99), a);
    expect(HomeRecommendationSources.selectableSource('b', sources, releaseId:99), isNull);
  });

  final match = ExtensionListItem(title: 'Alias', url: '/detail');
  testWidgets('rail keeps the selected item and its aliases', (tester) async {
    const item = Featured(title: 'Visible', overview: '', meta: [], backdrop: '',
        reason: '', match: null, artworkAliases: ['Visible', 'Alias']);
    Featured? selected;
    await tester.pumpWidget(MaterialApp(home: Material(child: AnimeCatalogRail(
        title: 'En tendencia', subtitle: '', items: const [item], onOpen: (it) => selected = it))));
    await tester.tap(find.text('Visible'));
    expect(selected, same(item));
  });

  testWidgets('Para ti scrolls and shows the selected title without TMDB or installed sources', (tester) async {
    var searches = 0;
    final items = List.generate(14, (i) => Featured(title: 'Title $i', overview: 'Story $i',
        meta: const [], backdrop: '', reason: '', match: null));
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: AnimeCatalogRail(title: 'Para ti', subtitle: '', items: items, onOpen: (item) {
        showDialog<void>(context: context, builder: (_) => HomeCatalogDetails(
          item: item, findSource: (_) async => null, onSearch: () => searches++));
      }),
    ))));
    final rail = tester.state<ScrollableState>(find.byType(Scrollable));
    await tester.tap(find.byTooltip('Ver más'));
    await tester.pumpAndSettle();
    expect(rail.position.pixels, greaterThan(0));
    await tester.tap(find.byTooltip('Ver anteriores'));
    await tester.pumpAndSettle();
    expect(rail.position.pixels, 0);
    await tester.tap(find.text('Title 0'));
    await tester.pumpAndSettle();
    expect(find.text('Story 0'), findsOneWidget);
    expect(find.text('home.release-unavailable'), findsOneWidget);
    await tester.tap(find.text('home.search-sources'));
    await tester.pumpAndSettle();
    expect(searches, 1);
    expect(find.byType(HomeCatalogDetails), findsNothing);
  });

  testWidgets('adding the first source retries the same recommendation', (tester) async {
    const item = Featured(title: 'Orbit', overview: 'A story', meta: [], backdrop: '', reason: '', match: null);
    var added = false;
    HomeAnimeSource? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(onPressed: () async {
        result = await showDialog<HomeAnimeSource>(context: context, builder: (_) =>
          HomeCatalogDetails(item: item,
            addSource: (_) async => added = true,
            findSource: (_) async => added ? (package: 'library', url: '/orbit') : null));
      }, child: const Text('Open')),
    ))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('home.no-source'), findsOneWidget);
    await tester.tap(find.text('extension.add-source.title'));
    await tester.pumpAndSettle();
    expect(result, (package: 'library', url: '/orbit'));
  });

  testWidgets('announced anime shows information without playback or source actions', (tester) async {
    const item = Featured(title: 'Announced anime', overview: 'A forthcoming story.',
      meta: ['2027'], backdrop: '', reason: '', match: null, artworkFormat: 'TV',
      streamingLinks: {});
    await tester.pumpWidget(const MaterialApp(home: HomeCatalogDetails(item: item)));
    expect(find.text('Announced anime'), findsOneWidget);
    expect(find.text('A forthcoming story.'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(TextButton), findsOneWidget);
  });

  testWidgets('a slow premiere source leaves the exact work visible and opens once confirmed', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const item = Featured(title: 'Published anime', overview: 'Description of the actual premiere.',
      meta: ['2026'], backdrop: '', reason: '', match: null, cover: 'poster');
    final pending = Completer<HomeAnimeSource?>();
    final retry = Completer<HomeAnimeSource?>();
    var searches = 0;
    HomeAnimeSource? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(onPressed: () async {
        result = await showDialog<HomeAnimeSource>(context: context, builder: (_) =>
          HomeCatalogDetails(item: item, findSource: (_) => ++searches == 1 ? pending.future : retry.future));
      }, child: const Text('Select')),
    ))));
    await tester.tap(find.text('Select'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Published anime'), findsOneWidget);
    expect(find.text('Description of the actual premiere.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final poster = find.byType(Cover);
    final title = find.text('Published anime');
    expect(tester.getSize(poster).height, greaterThan(400));
    expect(tester.getRect(poster).right, lessThan(tester.getRect(title).left));
    expect(result, isNull);
    pending.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('Published anime'), findsOneWidget);
    expect(find.text('home.release-unavailable'), findsOneWidget);
    await tester.tap(find.text('search.retry'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    retry.complete((package: 'verified', url: '/published'));
    await tester.pumpAndSettle();
    expect(result, (package: 'verified', url: '/published'));
    expect(find.text('Published anime'), findsNothing);
  });

  testWidgets('a compact premiere can expand its synopsis and close during a pending search', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 480);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final item = Featured(title: 'An anime with a long title for the compact layout',
      overview: List.filled(14, 'The synopsis is available through this release.').join(' '),
      meta: const ['2026', '1 episode'], backdrop: '', reason: '', match: null, cover: 'poster');
    final pending = Completer<HomeAnimeSource?>();
    late bool Function() current;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(onPressed: () => showDialog<void>(context: context, builder: (_) =>
        HomeCatalogDetails(item: item, findSource: (active) {
          current = active;
          return pending.future;
        })), child: const Text('Select')),
    ))));
    await tester.tap(find.text('Select'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    expect(tester.widget<Text>(find.text(item.overview)).maxLines, 4);
    final more = find.text('home.synopsis-more');
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pump();
    expect(tester.widget<Text>(find.text(item.overview)).maxLines, isNull);
    await tester.tap(find.byTooltip('common.close'));
    await tester.pumpAndSettle();
    expect(current(), isFalse);
    pending.complete((package: 'late', url: '/late'));
    await tester.pump();
    expect(find.text('Select'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('an exact premiere checks release evidence and caches the selected playlist', () async {
    CatalogDetailCache.shared.clear();
    addTearDown(CatalogDetailCache.shared.clear);
    final source = _Source('published', (_) async => [
      ExtensionListItem(title: 'Alias', url: '/wrong-year', releaseDate: '2025'),
      ExtensionListItem(title: 'Alias', url: '/wrong-id', anilistId: 2025),
      ExtensionListItem(title: 'Alias', url: '/premiere', releaseDate: '2026'),
    ], groups: [['episode']])..isinit = true;
    Future<HomeAnimeSource?> verify() => HomeRecommendationSources.verify({
      'id': 2026, 'title': {'romaji': 'Alias'}, 'seasonYear': 2026,
    }, sources: {'published': source}, current: () => true, budget: const Duration(seconds: 7));
    expect(await verify(), (package: 'published', url: '/premiere'));
    expect(CatalogDetailCache.shared.read(source, '/premiere')?.episodes?.single.urls.length, 1);
    expect(await verify(), (package: 'published', url: '/premiere'));
    expect(source.queries, ['Alias']);
    expect(source.details, ['/premiere']);
  });

  testWidgets('an exact alias opens while another extension is still searching', (tester) async {
    final delayed = Completer<List<ExtensionListItem>>();
    final slow = _Source('slow', (_) => delayed.future);
    final good = _Source('good', (title) async => title == 'Alias' ? [match] : []);
    HomeAnimeSource? found;
    final search = HomeRecommendationSources.resolveTitle(['Visible', 'visible', 'Alias'],
        sources: {'slow': slow, 'good': good}, current: () => true).then((value) => found = value);
    await tester.pump();
    expect(found, (package: 'good', url: '/detail'));
    expect(good.queries, ['Visible', 'Alias']);
    delayed.complete([]);
    await search;
    await tester.pump();
    expect(slow.queries, ['Visible']);
  });

  test('two different exact URLs in one extension are ambiguous', () async {
    final source = _Source('ambiguous', (_) async => [match, ExtensionListItem(title: 'Alias', url: '/other')]);
    expect(await HomeRecommendationSources.resolveTitle(['Alias'],
        sources: {'ambiguous': source}, current: () => true), isNull);
  });

  testWidgets('verification can use a fourth extension without resolving a stream', (tester) async {
    final slow = Completer<List<ExtensionListItem>>();
    final good = _Source('fourth', (_) async => [match], groups: [
      ['', 'episode'], ['another'],
    ]);
    HomeAnimeSource? found;
    final result = HomeRecommendationSources.verify({'id': 42, 'title': {'romaji': 'Alias'}},
        sources: {
          'first': _Source('first', (_) => slow.future),
          'second': _Source('second', (_) async => []),
          'third': _Source('third', (_) async => []),
          'fourth': good,
        }, current: () => true, budget: const Duration(seconds: 7)).then((value) => found = value);
    await tester.pump();
    expect(found, (package: 'fourth', url: '/detail'));
    expect(good.details, ['/detail']);
    expect(good.episodes, isEmpty);
    slow.complete([]);
    await result;
    await tester.pump();
  });

  test('verification tries aliases after errors and checks localized details', () async {
    final source = _Source('localized', (query) async {
      if (query == 'Romaji') throw StateError('search unavailable');
      return query == 'Español'
          ? [ExtensionListItem(title: '中文', url: '/localized')] : [];
    }, detailsFor: (_) async => ExtensionDetail(title: 'Español', episodes: [
      ExtensionEpisodeGroup(title: '', urls: [ExtensionEpisode(name: '1', url: '/episode')]),
    ]));
    final found = await HomeRecommendationSources.verify({
      'id': 43, 'title': {'romaji': 'Romaji', 'native': '中文'}, 'synonyms': ['Español'],
    }, sources: {'localized': source}, current: () => true, budget: const Duration(seconds: 7));
    expect(found, (package: 'localized', url: '/localized'));
    expect(source.queries, ['Romaji', '中文', 'Español']);
    expect(source.episodes, isEmpty);
  });

  test('verification requires an exact detail and a nonempty episode destination', () async {
    final source = _Source('invalid', (query) async => [
      ExtensionListItem(title: 'Alias', url: '/$query'),
    ], detailsFor: (url) async => url == '/Alias'
      ? ExtensionDetail(title: 'Wrong season', episodes: [
          ExtensionEpisodeGroup(title: '', urls: [ExtensionEpisode(name: '1', url: '/episode')]),
        ])
      : ExtensionDetail(title: 'Alias', episodes: [
          ExtensionEpisodeGroup(title: '', urls: [ExtensionEpisode(name: '1', url: ' ')]),
        ]));
    final found = await HomeRecommendationSources.verify({
      'id': 44, 'title': {'romaji': 'Alias'}, 'synonyms': ['Other'],
    }, sources: {'invalid': source}, current: () => true, budget: const Duration(seconds: 7));
    expect(found, isNull);
    expect(source.queries, ['Alias', 'Other']);
    expect(source.details, ['/Alias', '/Other']);
    expect(source.episodes, isEmpty);
  });

  test('a stale local destination falls back to an alias search', () async {
    final source = _Source('local', (_) async => [match], detailsFor: (url) async {
      if (url == '/stale') throw StateError('deleted');
      return ExtensionDetail(title: 'Alias', episodes: [
        ExtensionEpisodeGroup(title: '', urls: [ExtensionEpisode(name: '1', url: '/episode')]),
      ]);
    });
    final found = await HomeRecommendationSources.verify({
      'id': 45, 'title': {'romaji': 'Alias'},
    }, sources: {'local': source}, current: () => true, budget: const Duration(seconds: 7),
      local: (package: 'local', url: '/stale'));
    expect(found, (package: 'local', url: '/detail'));
    expect(source.details, ['/stale', '/detail']);
    expect(source.episodes, isEmpty);
  });

  testWidgets('per-title deadline ignores late results and prevents new requests', (tester) async {
    final pending = Completer<List<ExtensionListItem>>();
    final source = _Source('timeout', (_) => pending.future, groups: [['episode']]);
    var done = false;
    HomeAnimeSource? found;
    final result = HomeRecommendationSources.verify({
      'id': 46, 'title': {'romaji': 'Alias'}, 'synonyms': ['Other'],
    }, sources: {'timeout': source}, current: () => true,
      budget: const Duration(seconds: 1)).then((value) {
        found = value;
        done = true;
      });
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(done, isTrue);
    expect(found, isNull);
    pending.complete([match]);
    await result;
    await tester.pump();
    expect(source.queries, ['Alias']);
    expect(source.details, isEmpty);
    expect(source.episodes, isEmpty);
  });

  testWidgets('global deadline includes slow work outside source probes', (tester) async {
    final pending = Completer<void>();
    final completed = <int>[1];
    var done = false;
    List<int>? result;
    DiscoverCancellation? scope;
    final work = HomeRecommendationSources.withinBudget<List<int>>(
      const Duration(seconds: 2),
      current: () => true,
      fallback: () => List.of(completed),
      work: (active, remaining) async {
        scope = DiscoverCancellation.current;
        expect(remaining(), greaterThan(Duration.zero));
        await pending.future;
        if (active()) completed.add(2);
        return List.of(completed);
      },
    ).then((value) { result = value; done = true; });
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(done, isTrue);
    expect(result, [1]);
    expect(scope?.cancelled, isTrue);
    pending.complete();
    await work;
    await tester.pump();
    expect(completed, [1]);
  });

  test('verification uses a localized year suffix and rejects a different season', () async {
    final wrong = _Source('wrong-year', (_) async => [
      ExtensionListItem(title: 'Alias (2021)', url: '/wrong'),
    ], groups: [['episode']]);
    final good = _Source('correct-year', (_) async => [
      ExtensionListItem(title: 'Alias (2020)', url: '/correct'),
    ], detailsFor: (_) async => ExtensionDetail(title: 'Alias (2020)', episodes: [
      ExtensionEpisodeGroup(title: '', urls: [ExtensionEpisode(name: '1', url: '/episode')]),
    ]));
    final found = await HomeRecommendationSources.verify({
      'id': 47, 'title': {'romaji': 'Romaji'}, 'synonyms': ['Alias'],
      'seasonYear': 2020, 'episodes': 12,
    }, sources: {'wrong-year': wrong, 'correct-year': good},
      current: () => true, budget: const Duration(seconds: 7));
    expect(found, (package: 'correct-year', url: '/correct'));
    expect(wrong.details, isEmpty);
    expect(good.details, ['/correct']);
    expect(good.episodes, isEmpty);
  });

  test('an obsolete search cannot open a late match', () async {
    final pending = Completer<List<ExtensionListItem>>();
    var current = true;
    final attempt = HomeRecommendationSources.resolveTitle(['Alias'],
        sources: {'a': _Source('a', (_) => pending.future)}, current: () => current);
    current = false;
    pending.complete([match]);
    expect(await attempt, isNull);
  });

  testWidgets('timed out Home aliases cancel transport and never run later in the runtime queue', (tester) async {
    final pending = Completer<List<ExtensionListItem>>();
    var transportCancelled = false;
    final source = _QueuedSource('queued-timeout', (_) {
      DiscoverCancellation.current!.onCancel((_) => transportCancelled = true);
      return pending.future;
    });
    var done = false;
    final result = HomeRecommendationSources.verify({
      'id': 9001, 'title': {'romaji': 'Alias'}, 'synonyms': ['Other', 'Third'],
    }, sources: {'queued-timeout': source}, current: () => true,
      budget: const Duration(seconds: 7)).then((value) {
        done = true;
        return value;
      });

    await tester.pump();
    expect(source.queries, ['Alias']);
    await tester.pump(const Duration(seconds: 3));
    expect(transportCancelled, isTrue);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(done, isTrue);
    expect(await result, isNull);

    var playbackStarted = false;
    final playback = source.runExtension(() async {
      playbackStarted = true;
      return 'playback';
    });
    expect(playbackStarted, isFalse);
    // The native operation retains its lock until it actually settles. The
    // expired aliases must be skipped before the next real operation begins.
    pending.complete([]);
    await tester.pump();
    expect(await playback, 'playback');
    expect(source.queries, ['Alias']);
  });

  test('navigation invalidates Home work already waiting for a runtime', () async {
    final source = _QueuedSource('queued-navigation', (_) async => [match]);
    final busy = Completer<void>();
    final preceding = source.runExtension(() => busy.future);
    var current = true;
    final search = HomeRecommendationSources.resolveTitle(['Alias'],
      sources: {'queued-navigation': source}, current: () => current);
    current = false;
    busy.complete();
    await preceding;
    expect(await search, isNull);
    expect(source.queries, isEmpty);
  });

  test('selecting an exact result cancels outstanding source transport', () async {
    final pending = Completer<List<ExtensionListItem>>();
    var transportCancelled = false;
    final slow = _Source('cancel-slow', (_) {
      DiscoverCancellation.current!.onCancel((_) => transportCancelled = true);
      return pending.future;
    });
    final good = _Source('cancel-good', (_) async => [match]);
    final result = await HomeRecommendationSources.resolveTitle(['Alias'],
      sources: {'cancel-slow': slow, 'cancel-good': good}, current: () => true);
    expect(result, (package: 'cancel-good', url: '/detail'));
    expect(transportCancelled, isTrue);
    pending.complete([]);
  });
}

class _SourceSettings extends Fake implements Box<dynamic> {
  String? manualPackage, seriesPackage;

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) {
    if (key == UnifiedCatalogStore.preferencesKey && manualPackage != null) {
      return {
        'global': {'mode':'manual','package':manualPackage},
        if (seriesPackage != null) '42': {'mode':'manual','package':seriesPackage},
      };
    }
    if (key == UnifiedCatalogStore.seriesKey && seriesPackage != null) {
      return {'43': {'root':42, 'title':'Alias', 'at': DateTime.now().millisecondsSinceEpoch}};
    }
    return defaultValue;
  }
}
