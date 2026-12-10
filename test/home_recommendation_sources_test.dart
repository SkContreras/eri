import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';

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
