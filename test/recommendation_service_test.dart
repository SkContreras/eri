import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/imdb_rating_provider.dart';
import 'package:jiruhub/data/services/recommendation_evaluation.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

Map<String, Object?> media(
  int id, {
  int rating = 70,
  int votes = 50,
  int popularity = 10,
  bool adult = false,
  List<String> genres = const ['Fantasy'],
  List<Map<String, Object?>> tags = const [],
  int? sequel,
}) => {
  'id': id,
  'isAdult': adult,
  'title': {'romaji': 'Title $id'},
  'genres': genres,
  'averageScore': rating,
  'popularity': popularity,
  'tags': tags,
  'stats': {
    'scoreDistribution': [
      {'amount': votes},
    ],
  },
  if (sequel != null)
    'relations': {
      'edges': [
        {
          'relationType': 'SEQUEL',
          'node': {'id': sequel, 'type': 'ANIME'},
        },
      ],
    },
};

void main() {
  final now = DateTime.utc(2026, 10, 1);
  test('implicit viewing decays while an unseen library save stays weak', () {
    final old = now.subtract(const Duration(days: 90));
    expect(RecommendationService.implicitWeight(3, old, now), 1.5);
    expect(
      RecommendationService.seedWeight(
        favorite: true,
        completed: false,
        watched: false,
        dropped: false,
        now: now,
        lastWatched: old,
      ),
      .75,
    );
    expect(
      RecommendationService.seedWeight(
        favorite: true,
        completed: false,
        watched: true,
        dropped: false,
        now: now,
        lastWatched: old,
      ),
      6.625,
    );
  });

  test('ignores spoiler tags and preserves relevant tags', () {
    final traits = UserTasteProfile.features(
      media(
        1,
        tags: [
          {
            'name': 'Time Travel',
            'rank': 90,
            'isAdult': false,
            'isGeneralSpoiler': false,
            'isMediaSpoiler': false,
          },
          {
            'name': 'Plot Reveal',
            'rank': 100,
            'isMediaSpoiler': true,
            'isAdult': false,
            'isGeneralSpoiler': false,
          },
          {
            'name': 'General Spoiler',
            'rank': 100,
            'isGeneralSpoiler': true,
            'isAdult': false,
            'isMediaSpoiler': false,
          },
        ],
      ),
    );
    expect(traits.keys.any((key) => key == 'tag:Time Travel'), isTrue);
    expect(
      traits.keys.any(
        (key) => key == 'tag:General Spoiler' || key == 'tag:Plot Reveal',
      ),
      isFalse,
    );
  });

  test('deduplicates known and adult titles and exposure expires', () {
    final candidates = [
      media(1),
      media(2),
      media(3),
      media(3),
      media(4, adult: true),
    ];
    final ranked = RecommendationService.rank(
      candidates,
      [],
      now: now,
      knownIds: {1},
      exposed: {2: now.subtract(const Duration(hours: 2))},
    );
    expect(ranked.map((row) => row.media['id']), [3, 2]);
    final later = RecommendationService.rank(
      candidates,
      [],
      now: now,
      knownIds: {1},
      exposed: {2: now.subtract(const Duration(days: 1))},
    );
    expect(later.map((row) => row.media['id']), [2, 3]);
  });

  test(
    'quality shrinks sparse ratings and MMR respects confirmed franchises',
    () {
      final ranked = RecommendationService.rank(
        [
          media(1, rating: 100, votes: 1, sequel: 3),
          media(2, rating: 90, votes: 500),
          media(3, rating: 95, votes: 2000),
          media(4, rating: 35, votes: 1000),
        ],
        [],
        now: now,
      );
      expect(ranked.map((row) => row.media['id']), [3, 2, 1, 4]);
      expect(
        RecommendationService.diversify(
          ranked,
          limit: 3,
          eligible: {1, 2, 3},
        ).map((row) => row.media['id']),
        [3, 2],
      );
    },
  );

  test('offline evaluation counts only positive outcomes after the cutoff', () {
    final result = RecommendationEvaluation.compare(
      cutoff: now,
      through: now.add(const Duration(days: 30)),
      catalogAtCutoff: [media(1, popularity: 100), media(2)],
      tasteAtCutoff: [],
      seenOrSavedAtCutoff: {},
      playableAtCutoff: {2},
      outcomes: [
        (id: 1, startedAt: now, outcomeAt: now, completed: true, rating: null),
        (
          id: 2,
          startedAt: now.add(const Duration(days: 1)),
          outcomeAt: now.add(const Duration(days: 7)),
          completed: false,
          rating: 9.0,
        ),
      ],
    );
    expect(result['hybrid']!.eligiblePositives, 1);
    expect(result['hybrid']!.recallAt10, 1.0);
    expect(result['hybrid']!.heroCards, 1);
    expect(result['popularity']!.heroCards, 2);
  });

  test('fixed signal weights make every positive endorsement monotonic', () {
    double score(double? community) => RecommendationService.combinedScore(
      affinity: .4,
      endorsement: community,
      quality: .8,
      personalized: true,
    );
    expect(score(null), closeTo(.36, 1e-9));
    expect(score(.1), closeTo(.385, 1e-9));
    expect(score(.1), greaterThan(score(null)));
    expect(score(1), greaterThan(score(.1)));
    expect(
      RecommendationService.combinedScore(quality: .8, personalized: false),
      .8,
    );

    final seeds = <AnimeTaste>[(media: media(99), weight: 6, favorite: true)];
    final candidates = [media(1), media(2)];
    final plain = RecommendationService.rank(candidates, seeds, now: now);
    final supported = RecommendationService.rank(
      candidates,
      seeds,
      community: {
        1: {99: 1},
      },
      now: now,
    );
    double at(List<RankedAnime> ranked, int id) =>
        ranked.firstWhere((row) => row.media['id'] == id).score;
    expect(at(supported, 1), greaterThan(at(plain, 1)));
    expect(at(supported, 2), at(plain, 2));
  });

  test('trait affinity is independent of the personalized candidate batch', () {
    final seed = media(99, genres: ['Fantasy', 'Drama']);
    final history = <AnimeTaste>[(media: seed, weight: 6, favorite: true)];
    final candidate = media(1, genres: ['Fantasy', 'Action']);
    final reference = TraitFrequency(100, {
      'genre:Fantasy': 35,
      'genre:Drama': 60,
      'genre:Action': 20,
    });
    double affinity(Iterable<Map<Object?, Object?>> batch, TraitFrequency? frequency) =>
        RecommendationService.rank(
          batch,
          history,
          now: now,
          traitFrequency: frequency,
        ).firstWhere((row) => row.media['id'] == 1).affinity!;
    final small = [
      candidate,
      media(2, genres: ['Drama']),
    ];
    final biased = [
      ...small,
      for (var i = 3; i <= 20; i++) media(i, genres: ['Fantasy']),
    ];
    expect(
      affinity(small, reference),
      closeTo(affinity(biased, reference), 1e-9),
    );
    expect(affinity(small, null), closeTo(affinity(biased, null), 1e-9));
    expect(
      reference.multiplier('genre:Action'),
      greaterThan(reference.multiplier('genre:Drama')),
    );
    expect(reference.multiplier('genre:Unknown'), 1);
    expect(
      TraitFrequency(10, {'genre:Fantasy': 1}).multiplier('genre:Fantasy'),
      1,
    );
  });

  test(
    'public frequency reference deduplicates IDs, filters adults and validates cache',
    () {
      final reference = TraitFrequency.fromCatalog([
        for (var id = 1; id <= 80; id++) media(id, genres: ['Fantasy']),
        media(1, genres: ['Drama']),
        media(81, genres: ['Drama'], adult: true),
      ]);
      expect(reference.documents, 80);
      expect(reference.counts, {'genre:Fantasy': 80});
      expect(
        TraitFrequency.fromJson(reference.toJson())?.counts,
        reference.counts,
      );
      expect(
        TraitFrequency.fromJson({
          'documents': 10,
          'counts': {'genre:Fantasy': 1},
        }),
        isNull,
      );
      expect(
        TraitFrequency.fromJson({
          'documents': 80,
          'counts': {'genre:Fantasy': 81},
        }),
        isNull,
      );
    },
  );

  test('measured viewing grows smoothly and never overtakes completion', () {
    double weight(
      int? seconds,
      int days, {
      bool complete = false,
      DateTime? last,
    }) => RecommendationService.seedWeight(
      favorite: false,
      completed: complete,
      watched: true,
      dropped: false,
      lastWatched: last ?? now,
      now: now,
      watchedSeconds: seconds,
      activeDays: days,
    );
    expect(weight(null, 0), 1.25);
    expect(weight(20, 0), lessThan(weight(1200, 1)));
    expect(weight(1200, 1), lessThan(weight(24000, 1)));
    expect(weight(24000, 1), lessThan(weight(24000, 10)));
    expect(weight(999999, 999), lessThan(weight(1000, 1, complete: true)));
    expect(weight(1000, 1, complete: true), 3);
    expect(
      weight(24000, 10, last: now.subtract(const Duration(days: 90))),
      closeTo(weight(24000, 10) / 2, 1e-9),
    );
  });

  test(
    'affinity percentile requires enough evidence and handles ties honestly',
    () {
      final seeds = <AnimeTaste>[
        for (var id = 101; id <= 103; id++)
          (media: media(id), weight: 2.0, favorite: false),
      ];
      RankedAnime row(int id, double? affinity) => (
        media: media(id),
        score: 0.0,
        affinity: affinity,
        reason: null,
        traits: const <String, double>{},
      );
      final batch = [
        row(1, .10),
        row(2, .3),
        row(3, .3),
        row(4, .8),
        row(5, .9),
      ];
      expect(
        RecommendationService.affinityPercentiles(batch, seeds.take(1)),
        isEmpty,
      );
      expect(
        RecommendationService.affinityPercentiles(batch, [
          ...seeds.take(1),
          ...seeds.take(1),
          ...seeds.take(1),
        ]),
        isEmpty,
      );
      expect(
        RecommendationService.affinityPercentiles(
          batch.take(4).toList(),
          seeds,
        ),
        isEmpty,
      );
      expect(
        RecommendationService.affinityPercentiles([
          for (var id = 1; id <= 5; id++) row(id, .7),
        ], seeds),
        isEmpty,
      );
      final percentiles = RecommendationService.affinityPercentiles(
        batch,
        seeds,
      );
      expect(percentiles, {2: 40, 3: 40, 4: 70, 5: 90});
      expect(percentiles.containsKey(1), isFalse);
    },
  );

  test('rejects ambiguous rating import', () {
    expect(
      ImdbRatingProvider.parse(
        '[{"anilistId":1,"imdbId":"tt1234567","rating":8.5}]',
      ),
      {1: 8.5},
    );
    expect(
      () => ImdbRatingProvider.parse(
        '[{"anilistId":1,"imdbId":"tt1234567","rating":11}]',
      ),
      throwsFormatException,
    );
    expect(
      () => ImdbRatingProvider.parse(
        '[{"anilistId":1,"imdbId":"tt1234567","rating":8},{"anilistId":2,"imdbId":"tt1234567","rating":7}]',
      ),
      throwsFormatException,
    );
  });
}
