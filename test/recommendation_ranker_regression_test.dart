import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/recommendation_config.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

Map<String, Object> _anime(
  int id, {
  List<String> genres = const [],
  List<String> tags = const [],
}) => {
  'id': id,
  'title': {'romaji': 'Anime $id'},
  'isAdult': false,
  'genres': genres,
  'tags': [
    for (final tag in tags)
      {
        'name': tag,
        'rank': 100,
        'isAdult': false,
        'isGeneralSpoiler': false,
        'isMediaSpoiler': false,
      },
  ],
  'averageScore': 70,
  'stats': {
    'scoreDistribution': [
      {'amount': 100},
    ],
  },
};

void main() {
  final now = DateTime.utc(2026, 12, 11);

  double weight({
    bool saved = false,
    bool watched = false,
    bool completed = false,
    bool dropped = false,
    bool like = false,
    bool dislike = false,
    double? rating,
    RecommendationConfig config = const RecommendationConfig(),
  }) => RecommendationService.seedWeight(
    favorite: saved,
    watched: watched,
    completed: completed,
    dropped: dropped,
    explicitLike: like,
    explicitDislike: dislike,
    lastWatched: watched ? now : null,
    rating: rating,
    now: now,
    config: config,
  );

  test('a pending save is weaker than a completed anime or explicit like', () {
    expect(weight(saved: true), .75);
    expect(weight(watched: true, completed: true), 3);
    expect(weight(like: true), 6);
    expect(weight(saved: true, like: true), weight(like: true));
    expect(
      weight(saved: true),
      lessThan(weight(watched: true, completed: true)),
    );
    expect(weight(saved: true, watched: true), greaterThanOrEqualTo(6));
    expect(weight(saved: true, rating: double.nan), .75);
  });

  test('current explicit feedback wins over older contradictory evidence', () {
    expect(
      weight(
        saved: true,
        watched: true,
        completed: true,
        rating: 10,
        dislike: true,
      ),
      -6,
    );
    expect(weight(saved: true, rating: 1, dropped: true, like: true), 6);
  });

  test(
    'a low rating remains negative after saving and completing the anime',
    () {
      expect(
        weight(saved: true, watched: true, completed: true, rating: 1),
        -4.8,
      );
      expect(
        weight(saved: true, watched: true, completed: true, rating: 4),
        -1.2,
      );
    },
  );

  test(
    'abandonment stays weakly negative despite a saved and watched title',
    () {
      expect(weight(saved: true, watched: true, dropped: true), -1.5);
      expect(
        RecommendationService.seedWeight(
          favorite: true,
          completed: false,
          watched: true,
          dropped: true,
          lastWatched: now,
          ratedAt: now.subtract(const Duration(days: 90)),
          now: now,
        ),
        -.75,
      );
    },
  );

  test('a negative-only profile repels specific tags, not all of a genre', () {
    final specific = _anime(1, genres: ['Fantasy'], tags: ['Time Travel']);
    final broad = _anime(2, genres: ['Fantasy'], tags: ['Cooking']);
    final neutral = _anime(3, genres: ['Comedy'], tags: ['Cooking']);
    final ranked = RecommendationService.rank(
      [specific, broad, neutral],
      [
        (
          media: _anime(99, genres: ['Fantasy'], tags: ['Time Travel']),
          weight: -6.0,
          favorite: false,
        ),
      ],
      now: now,
    );
    double affinity(int id) =>
        ranked.firstWhere((row) => row.media['id'] == id).affinity!;
    expect(ranked.map((row) => row.media['id']), [3, 2, 1]);
    expect(affinity(1), lessThan(0));
    expect(affinity(3), 0);
    expect(affinity(2).abs(), lessThan(affinity(1).abs() * .2));
    expect(ranked.every((row) => row.reason == null), isTrue);
  });

  test('a dislike repels independently of the positive profile', () {
    final ranked = RecommendationService.rank(
      [
        _anime(1, tags: ['Time Travel']),
        _anime(2, tags: ['Cooking']),
      ],
      [
        (media: _anime(98, tags: ['Romance']), weight: 6.0, favorite: true),
        (
          media: _anime(99, tags: ['Time Travel']),
          weight: -6.0,
          favorite: false,
        ),
      ],
      now: now,
    );
    expect(ranked.map((row) => row.media['id']), [2, 1]);
    expect(ranked.last.affinity, lessThan(0));
  });

  test(
    'negative shrinkage counts unique works and preserves signal strength',
    () {
      final target = _anime(1, tags: ['Time Travel']);
      final dislike = (
        media: _anime(99, tags: ['Time Travel']),
        weight: -6.0,
        favorite: false,
      );
      double affinity(List<AnimeTaste> seeds) => RecommendationService.rank(
        [target],
        seeds,
        now: now,
      ).single.affinity!;
      expect(affinity([dislike]), closeTo(-.5 / 3, 1e-9));
      expect(affinity([dislike, dislike]), affinity([dislike]));
      expect(
        affinity([
          dislike,
          (
            media: _anime(98, tags: ['Time Travel']),
            weight: -6.0,
            favorite: false,
          ),
        ]),
        closeTo(-.25, 1e-9),
      );
      expect(
        affinity([(media: dislike.media, weight: -1.5, favorite: false)]),
        closeTo(affinity([dislike]) / 4, 1e-9),
      );
    },
  );

  test('genre-only negatives stay weak despite cosine normalization', () {
    final row = RecommendationService.rank(
      [
        _anime(1, genres: ['Fantasy']),
      ],
      [
        (media: _anime(99, genres: ['Fantasy']), weight: -6.0, favorite: false),
      ],
      now: now,
    ).single;
    expect(row.affinity, closeTo(-.5 / 3 * .15, 1e-9));
    expect(
      RecommendationService.combinedScore(
        affinity: -.4,
        quality: .5,
        personalized: true,
      ),
      lessThan(0),
    );
  });

  test('invalid seed weights cannot poison the score with NaN or infinity', () {
    final rows = RecommendationService.rank(
      [
        _anime(1, tags: ['Cooking']),
      ],
      [
        (
          media: _anime(98, tags: ['Cooking']),
          weight: double.nan,
          favorite: false,
        ),
        (
          media: _anime(99, tags: ['Cooking']),
          weight: double.infinity,
          favorite: false,
        ),
      ],
      now: now,
    );
    expect(rows.single.score.isFinite, isTrue);
    expect(rows.single.affinity, isNull);
  });

  test(
    'local synthetic IDs remain rankable but are never sent as remote seeds',
    () {
      final history = <AnimeTaste>[
        (media: _anime(-99, tags: ['Cooking']), weight: 6, favorite: true),
      ];
      final rows = RecommendationService.rank(
        [
          _anime(-1, tags: ['Cooking']),
          _anime(-2, tags: ['Baseball']),
        ],
        history,
        now: now,
      );
      expect(rows.map((row) => row.media['id']), [-1, -2]);
      expect(rows.first.affinity, 1);
      expect(RecommendationService.selectSeeds(history), isEmpty);
    },
  );

  test(
    'late niche candidates are scored before the configured result limit',
    () {
      final candidates = [
        for (var id = 1; id <= 150; id++) _anime(id, tags: ['Cooking']),
        _anime(151, tags: ['Time Travel']),
      ];
      final seeds = <AnimeTaste>[
        (media: _anime(999, tags: ['Time Travel']), weight: 6, favorite: true),
      ];
      const config = RecommendationConfig(maxRankedCandidates: 2);
      final forward = RecommendationService.rank(
        candidates,
        seeds,
        now: now,
        config: config,
      );
      final reverse = RecommendationService.rank(
        candidates.reversed,
        seeds,
        now: now,
        config: config,
      );
      expect(forward.length, 2);
      expect(forward.first.media['id'], 151);
      expect(
        forward.map((row) => row.media['id']),
        reverse.map((row) => row.media['id']),
      );
    },
  );

  test(
    'format, decade, episode range and animation studios are weak features',
    () {
      final item = _anime(1, tags: ['Cooking'])
        ..addAll({
          'format': 'TV',
          'seasonYear': 2026,
          'episodes': 12,
          'studios': {
            'nodes': [
              {'name': 'Studio A', 'isAnimationStudio': true},
              {'name': 'Publisher', 'isAnimationStudio': false},
            ],
          },
        });
      final traits = UserTasteProfile.features(item);
      expect(traits['format:TV'], .25);
      expect(traits['decade:2020'], .2);
      expect(traits['episodes:short'], .25);
      expect(traits['studio:Studio A'], .2);
      expect(traits.containsKey('studio:Publisher'), isFalse);
      expect(traits['tag:Cooking'], 1);
      expect(
        UserTasteProfile.features({...item, 'episodes': 24})['episodes:medium'],
        .25,
      );
      expect(
        UserTasteProfile.features({...item, 'episodes': 100})['episodes:long'],
        .25,
      );
      final invalid = UserTasteProfile.features({
        ...item,
        'format': 'unknown',
        'seasonYear': 0,
        'episodes': 0,
        'studios': null,
      });
      expect(invalid.keys.where((key) => !key.startsWith('tag:')), isEmpty);
    },
  );

  test(
    'specific tag affinity outweighs all matching contextual descriptors',
    () {
      Map<String, Object> details(
        int id, {
        required String tag,
        required bool sameContext,
      }) => _anime(id, tags: [tag])
        ..addAll({
          'format': sameContext ? 'TV' : 'MOVIE',
          'seasonYear': sameContext ? 2026 : 1990,
          'episodes': sameContext ? 12 : 100,
          'studios': {
            'nodes': [
              {'name': sameContext ? 'A' : 'B'},
            ],
          },
        });
      final ranked = RecommendationService.rank(
        [
          details(1, tag: 'Cooking', sameContext: true),
          details(2, tag: 'Time Travel', sameContext: false),
        ],
        [
          (
            media: details(99, tag: 'Time Travel', sameContext: true),
            weight: 6.0,
            favorite: true,
          ),
        ],
        now: now,
      );
      expect(ranked.first.media['id'], 2);
    },
  );

  test(
    'MMR seeds cover distinct interests and exclude negative/adult signals',
    () {
      final seeds = <AnimeTaste>[
        for (var id = 1; id <= 5; id++)
          (
            media: _anime(id, tags: ['Time Travel']),
            weight: 6.0,
            favorite: true,
          ),
        (media: _anime(6, tags: ['Cooking']), weight: 4.0, favorite: false),
        (media: _anime(7, tags: ['Baseball']), weight: 3.0, favorite: false),
        (media: _anime(8, tags: ['Romance']), weight: -6.0, favorite: false),
        (media: {..._anime(9), 'isAdult': true}, weight: 20.0, favorite: true),
      ];
      final selected = RecommendationService.selectSeeds(seeds, limit: 3);
      expect(selected.map((seed) => seed.media['id']), [1, 6, 7]);
      expect(
        RecommendationService.selectSeeds(seeds.reversed, limit: 3),
        selected,
      );
      expect(RecommendationService.selectSeeds(seeds, limit: 0), isEmpty);
    },
  );

  test(
    'renewal changes seed membership and is repeatable for the same cycle',
    () {
      final seeds = <AnimeTaste>[
        for (var id = 1; id <= 6; id++)
          (
            media: _anime(id, tags: ['Time Travel']),
            weight: 10.0 - id,
            favorite: true,
          ),
      ];
      Set<int> ids(int rotation) => RecommendationService.selectSeeds(
        seeds,
        rotation: rotation,
      ).map((seed) => seed.media['id'] as int).toSet();
      expect(ids(0), {1, 2, 3, 4, 5});
      expect(ids(1), isNot(equals(ids(0))));
      expect(ids(2), isNot(equals(ids(1))));
      expect(ids(1), contains(6));
      expect(ids(1), ids(1));
      expect(
        RecommendationService.selectSeeds(seeds.take(2), rotation: 5).length,
        2,
      );
    },
  );

  test('unwatched interest does not claim the user liked the seed', () {
    final candidate = _anime(1, tags: ['Cooking']);
    final seed = _anime(99, tags: ['Cooking']);
    final interest = RecommendationService.rank(
      [candidate],
      [(media: seed, weight: .75, favorite: false)],
      now: now,
    ).single;
    final liked = RecommendationService.rank(
      [candidate],
      [(media: seed, weight: 6.0, favorite: true)],
      now: now,
    ).single;
    expect(interest.reason, 'Por tu interés en Anime 99');
    expect(liked.reason, 'Porque te gustó Anime 99');
  });

  test(
    'configuration variants change weights without mutating the default',
    () {
      const baseline = RecommendationConfig();
      final variant = baseline.copyWith(
        savedUnwatchedWeight: .5,
        affinityWeight: 0,
        endorsementWeight: 0,
        qualityWeight: 1,
        historyHalfLife: const Duration(days: 30),
      );
      expect(weight(saved: true, config: variant), .5);
      expect(weight(saved: true), .75);
      expect(
        RecommendationService.combinedScore(
          affinity: -.5,
          endorsement: 1,
          quality: .8,
          personalized: true,
          config: variant,
        ),
        .8,
      );
      expect(
        RecommendationService.implicitWeight(
          3,
          now.subtract(const Duration(days: 30)),
          now,
          config: variant,
        ),
        1.5,
      );
      expect(
        variant.toJson()['historyHalfLifeMs'],
        const Duration(days: 30).inMilliseconds,
      );
      expect(baseline.seedHydrationLimit, 20);
      expect(baseline.representativeSeedLimit, 5);
    },
  );
}
