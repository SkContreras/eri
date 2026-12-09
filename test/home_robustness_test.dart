import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/discovery_cache_policy.dart';
import 'package:jiruhub/data/services/home_catalog_presentation.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';

RankedAnime candidate(int id, double score) => (
  media: {'id': id}, score: score, affinity: .6,
  reason: null, traits: const <String, double>{},
);

void main() {
  final now = DateTime.utc(2026, 12, 8);
  Map<String, Object> cached(Duration age) => {
    'at': now.subtract(age).millisecondsSinceEpoch, 'data': 'fixture',
  };

  test('cache pruning respects per-entry TTL and preserves persistent identities', () {
    final entries = <String, Object>{
      'sameeri.discovery.v3.rec.title.old': cached(const Duration(hours: 24)),
      'sameeri.discovery.v3.meta.trailer.5': cached(const Duration(hours: 25)),
      'sameeri.discovery.v3.rec.home.catalog.v1': cached(const Duration(hours: 1)),
      'sameeri.discovery.v3.rec.global.trait.frequency.v1': cached(const Duration(days: 6)),
      'sameeri.discovery.v2.rec.title.fresh': cached(const Duration(hours: 2)),
      'sameeri.discovery.v3.rec.identity.source': {'id': 42},
      'SameeriHomeOnlineDiscovery': true,
      'sameeri.discovery.v3.rec.title.invalid': {'at': 'invalid'},
    };
    expect(DiscoveryCachePolicy.pruneKeys(entries.keys, (k) => entries[k], now),
      unorderedEquals([
        'sameeri.discovery.v3.rec.title.old',
        'sameeri.discovery.v3.meta.trailer.5',
        'sameeri.discovery.v3.rec.home.catalog.v1',
        'sameeri.discovery.v3.rec.title.invalid',
      ]));
  });

  test('cache capacity retains newest responses, not user settings', () {
    final entries = <String, Object>{
      'sameeri.discovery.v3.rec.title.1': cached(const Duration(minutes: 3)),
      'sameeri.discovery.v3.rec.title.2': cached(const Duration(minutes: 2)),
      'sameeri.discovery.v3.rec.title.3': cached(const Duration(minutes: 1)),
      'sameeri.discovery.v3.rec.identity.source': {'id': 42},
    };
    expect(DiscoveryCachePolicy.pruneKeys(entries.keys, (k) => entries[k], now, capacity: 2),
      ['sameeri.discovery.v3.rec.title.1']);
  });

  test('provider errors are classified without copying server text', () {
    expect(AnimeDiscovery.graphQLErrorCategory([{'message': 'Maximum query complexity exceeded'}]),
      'query-complexity');
    expect(AnimeDiscovery.graphQLErrorCategory([{'message': 'Rate limit exceeded'}]), 'rate-limit');
    expect(AnimeDiscovery.graphQLErrorCategory([{'message': 'Private query variables'}]), 'graphql-error');
    expect(AnimeDiscovery.graphQLErrorCategory(null), 'invalid-response');
    expect(AnimeDiscovery.poolBatchSize, 20);
  });

  test('overview keeps HTML block boundaries and decodes entities', () {
    expect(HomeCatalogPresentation.overview('Primera<br>segunda<br/>tercera &amp; cuarta'),
      'Primera segunda tercera & cuarta');
    expect(HomeCatalogPresentation.overview('<p>Hola</p><div>mundo <b>anime</b></div>'),
      'Hola mundo anime');
    expect(HomeCatalogPresentation.overview(null), '');
  });

  test('localized titles prefer explicit Spanish then English without guessing aliases', () {
    final media = {'title': {
      'romaji': 'Romaji', 'english': 'English title',
      'native': '日本語', 'userPreferred': 'Romaji',
    }, 'synonyms': ['Un alias sin idioma']};
    expect(HomeCatalogPresentation.title(media, 'es-MX'), 'English title');
    expect(HomeCatalogPresentation.title(media, 'en-US'), 'English title');
    expect(HomeCatalogPresentation.title(media, 'ja-JP'), '日本語');
    expect(HomeCatalogPresentation.title({'title': {'spanish': 'Título español', 'english': 'English'}}, 'es'),
      'Título español');
    expect(HomeCatalogPresentation.title({'title': {'romaji': 'Solo romaji'}}, 'es'), 'Solo romaji');
    expect(AnimeDiscovery.titles(media), contains('Un alias sin idioma'));
  });

  test('manual renewal favors nearby new candidates without changing affinity', () {
    final ranked = [candidate(1, .8), candidate(2, .76), candidate(3, .72)];
    final renewed = RecommendationService.renewOrder(ranked, {1, 2});
    expect(renewed.first.media['id'], 3);
    expect(renewed.map((row) => row.affinity), everyElement(.6));
    expect(ranked.first.score, .8);
    expect(RecommendationService.renewOrder(ranked, {1, 2, 3}).first.media['id'], 2);
    expect(RecommendationService.renewOrder([ranked.first], {1}).single.media['id'], 1);
  });

  for (final scale in [1.0, 1.5, 2.0, 2.5]) {
    testWidgets('catalog rail fits long text at scale $scale', (tester) async {
      const featured = Featured(
        title: 'Un título extremadamente largo 日本語 中文 con muchas palabras',
        overview: '', meta: ['2026 · 24 episodios'], backdrop: '', reason: '', match: null,
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Align(alignment: Alignment.topLeft, child: SizedBox(width: 320,
            child: SingleChildScrollView(child: AnimeCatalogRail(
              title: 'Para ti', subtitle: 'Descubre anime',
              items: const [featured, featured, featured], onOpen: (_) {},
            )),
          )),
        )),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(AnimeCatalogRail), findsOneWidget);
    });
  }
}
