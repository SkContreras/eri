import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';

class _Source extends ExtensionService {
  _Source(String package, this.lookup, {this.groups = const [], this.play}) {
    extension = Extension(package: package, name: package, version: '1', author: '',
        lang: '', license: '', type: ExtensionType.bangumi, webSite: '');
  }
  final Future<List<ExtensionListItem>> Function(String) lookup;
  final List<List<String>> groups;
  final Future<Object?> Function(String)? play;
  final queries = <String>[];
  final episodes = <String>[];

  @override
  Future<List<ExtensionListItem>> search(String kw, int page, {Map<String, List<String>>? filter}) {
    queries.add(kw);
    return lookup(kw);
  }

  @override
  Future<ExtensionDetail> detail(String url) async => ExtensionDetail(title: 'Alias',
      episodes: [for (final group in groups) ExtensionEpisodeGroup(title: '',
          urls: [for (final ep in group) ExtensionEpisode(name: ep, url: ep)])]);

  @override
  Future<Object?> watch(String url) async {
    episodes.add(url);
    return play?.call(url);
  }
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

  testWidgets('verification can use a fourth extension and another episode server', (tester) async {
    final slow = Completer<List<ExtensionListItem>>();
    final delayedWatch = Completer<Object?>();
    final good = _Source('fourth', (_) async => [match], groups: [
      ['broken', 'unneeded'], ['works'],
    ], play: (episode) => episode == 'broken' ? delayedWatch.future :
        Future.value(ExtensionBangumiWatch(type: ExtensionWatchBangumiType.hls,
            url: 'https://example.org/stream')));
    HomeAnimeSource? found;
    final result = HomeRecommendationSources.verify({'id': 42, 'title': {'romaji': 'Alias'}},
        sources: {
          'first': _Source('first', (_) => slow.future),
          'second': _Source('second', (_) async => []),
          'third': _Source('third', (_) async => []),
          'fourth': good,
        }, current: () => true, budget: const Duration(seconds: 7)).then((value) => found = value);
    await tester.pump();
    expect(good.episodes, ['broken']);
    await tester.pump(const Duration(seconds: 3));
    expect(found, (package: 'fourth', url: '/detail'));
    expect(good.episodes, ['broken', 'works']);
    slow.complete([]);
    delayedWatch.complete(null);
    await result;
  });

  test('invalid streams fall through to the next episode in the same group', () async {
    final source = _Source('episodes', (_) async => [match], groups: [
      ['', 'missing', 'missing', 'torrent', 'works'],
    ], play: (ep) async {
      if (ep == 'missing') throw StateError('unavailable');
      return ExtensionBangumiWatch(type: ep == 'torrent' ? ExtensionWatchBangumiType.torrent :
          ExtensionWatchBangumiType.mp4, url: 'https://example.org/stream');
    });
    final found = await HomeRecommendationSources.verify({'id': 43, 'title': {'romaji': 'Alias'}},
        sources: {'episodes': source}, current: () => true, budget: const Duration(seconds: 7));
    expect(found?.package, 'episodes');
    expect(source.episodes, ['missing', 'torrent', 'works']);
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
}
