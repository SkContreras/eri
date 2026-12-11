import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/recommendation_evaluation.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/recommendation_config.dart';

Map<dynamic, dynamic> item(
  int id, {
  String? title,
  List<String> aliases = const [],
  String genre = 'Drama',
  int score = 70,
}) => {
  'id': id,
  'title': {'romaji': title ?? 'Title $id'},
  'synonyms': aliases,
  'genres': [genre],
  'isAdult': false,
  'averageScore': score,
  'stats': {
    'scoreDistribution': [
      {'amount': 1000},
    ],
  },
};
AnimeTaste signal(Map<dynamic, dynamic> media, {double weight = 6}) =>
    (media: media, weight: weight, favorite: false);

void main() {
  final now = DateTime.utc(2026, 12, 11);
  test(
    'an empty catalog cannot earn perfect metrics from injected targets',
    () {
      final report = RecommendationEvaluation.compareHoldout(
        now: now,
        catalog: [],
        taste: [signal(item(1)), signal(item(101)), signal(item(102))],
        outcomes: [(id: 1, ratedAt: now, rating: 9)],
      );
      expect(report.trainingSeeds, 2);
      expect(report.candidateCount, 1);
      expect(report.sufficientData, isFalse);
      expect(report.metrics['Actual']!.hitAt10, isNull);
      expect(report.metrics['Actual']!.ndcgAt10, isNull);
    },
  );

  test(
    'minimum candidates counts the eligible shared pool after exclusions',
    () {
      RecommendationHoldoutReport evaluate(Set<int> known) =>
          RecommendationEvaluation.compareHoldout(
            now: now,
            catalog: [
              for (var id = 2; id <= 20; id++) item(id),
              item(2),
              {...item(21), 'isAdult': true},
            ],
            taste: [signal(item(1)), signal(item(101)), signal(item(102))],
            outcomes: [(id: 1, ratedAt: now, rating: 9)],
            knownIds: known,
          );
      final complete = evaluate({1});
      expect(complete.candidateCount, 20);
      expect(complete.sufficientData, isTrue);
      expect(complete.metrics['Actual']!.ndcgAt10, isNotNull);
      final limited = evaluate({1, 2});
      expect(limited.candidateCount, 19);
      expect(limited.sufficientData, isFalse);
      expect(limited.metrics['Actual']!.hitAt10, isNull);
    },
  );

  test('hit, recall and nDCG distinguish occurrence from ranking position', () {
    final result = RecommendationEvaluation.compare(
      cutoff: now,
      through: now.add(const Duration(days: 2)),
      catalogAtCutoff: [item(1, score: 40), item(2, score: 95)],
      tasteAtCutoff: [],
      seenOrSavedAtCutoff: {},
      playableAtCutoff: {},
      outcomes: [
        (
          id: 1,
          startedAt: now.add(const Duration(hours: 1)),
          outcomeAt: now.add(const Duration(hours: 2)),
          completed: true,
          rating: null,
        ),
      ],
    )['hybrid']!;
    expect(result.hits, 1);
    expect(result.hitAt10, 1);
    expect(result.recallAt10, 1);
    expect(result.ndcgAt10, closeTo(1 / (math.log(3) / math.ln2), 1e-9));
  });

  test(
    'holdout removes seed aliases, known exclusions and self endorsements',
    () {
      final target = item(
        1,
        title: 'Target',
        aliases: ['Spanish title'],
        score: 40,
      );
      final duplicate = item(
        99,
        title: 'Spanish title',
        aliases: ['Target'],
        score: 40,
      );
      final context = [
        signal(item(101, genre: 'Action')),
        signal(item(102, genre: 'Comedy')),
      ];
      RecommendationHoldoutReport evaluate(bool duplicates) =>
          RecommendationEvaluation.compareHoldout(
            minCandidates: 1,
            now: now,
            holdoutSize: 1,
            catalog: [
              item(2, genre: 'Action'),
              item(3, genre: 'Comedy'),
            ],
            taste: [
              ...context,
              signal(target),
              if (duplicates) signal(duplicate, weight: 100),
            ],
            outcomes: [(id: 1, ratedAt: now, rating: 9)],
            knownIds: {1, 99, 101, 102},
            knownTitles: {'Target', 'Spanish title'},
            community: {
              1: {1: 1000, 99: 1000},
            },
          );
      final clean = evaluate(false), withDuplicate = evaluate(true);
      expect(withDuplicate.sufficientData, isTrue);
      expect(withDuplicate.targetIds, {1});
      expect(withDuplicate.trainingSeeds, 2);
      expect(withDuplicate.candidateCount, 3);
      expect(withDuplicate.metrics['Actual'], clean.metrics['Actual']);
      expect(withDuplicate.metrics['Actual']!.ndcgAt10, closeTo(.5, 1e-9));
    },
  );

  test(
    'alias chains are fully removed even when encountered in reverse order',
    () {
      final target = item(1, title: 'A');
      final context = [
        signal(item(101, genre: 'Action')),
        signal(item(102, genre: 'Comedy')),
      ];
      final report = RecommendationEvaluation.compareHoldout(
        minCandidates: 1,
        now: now,
        catalog: [
          item(2, genre: 'Action'),
          item(3, genre: 'Comedy'),
        ],
        taste: [
          ...context,
          signal(item(99, title: 'B', aliases: ['C'])),
          signal(item(98, title: 'A', aliases: ['B'])),
          signal(target),
        ],
        outcomes: [(id: 1, ratedAt: now, rating: 9)],
        knownIds: {1, 98, 99},
        knownTitles: {'A', 'B', 'C'},
        community: {
          1: {99: 1000},
        },
        tasteForConfig: (_) => [
          ...context,
          signal(item(99, title: 'C'), weight: 100),
        ],
      );
      expect(report.trainingSeeds, 2);
      expect(report.candidateCount, 3);
      expect(report.sufficientData, isTrue);
    },
  );

  test(
    'latest rating controls eligibility and future outcomes are not targets',
    () {
      final report = RecommendationEvaluation.compareHoldout(
        minCandidates: 1,
        now: now,
        holdoutSize: 2,
        catalog: [for (var i = 1; i <= 4; i++) item(i)],
        taste: [signal(item(101)), signal(item(102))],
        outcomes: [
          (id: 1, ratedAt: now.subtract(const Duration(days: 4)), rating: 9),
          (id: 1, ratedAt: now, rating: 3),
          (id: 2, ratedAt: now.subtract(const Duration(days: 2)), rating: 8),
          (id: 3, ratedAt: now.subtract(const Duration(days: 1)), rating: 10),
          (id: 4, ratedAt: now.add(const Duration(days: 1)), rating: 9),
        ],
      );
      expect(report.targetIds, {2, 3});
      expect(report.sufficientData, isTrue);
    },
  );

  test(
    'insufficient retained context reports null metrics instead of success',
    () {
      final target = item(1);
      final report = RecommendationEvaluation.compareHoldout(
        minCandidates: 1,
        now: now,
        catalog: [item(2)],
        taste: [signal(target), signal(item(101))],
        outcomes: [(id: 1, ratedAt: now, rating: 9)],
      );
      expect(report.sufficientData, isFalse);
      expect(report.trainingSeeds, 1);
      expect(report.metrics['Actual']!.hitAt10, isNull);
      expect(report.metrics['Actual']!.ndcgAt10, isNull);
      expect(report.metrics['Actual']!.recallAt10, isNull);
      expect(report.metrics['Actual']!.eligiblePositives, 1);
    },
  );

  test(
    'config callbacks reweight evidence and every variant sees the same pool',
    () {
      final target = item(1);
      final context = [
        signal(item(101, genre: 'Action')),
        signal(item(102, genre: 'Comedy')),
      ];
      final seen = <RecommendationConfig>[];
      final report = RecommendationEvaluation.compareHoldout(
        minCandidates: 1,
        now: now,
        catalog: [
          item(2, genre: 'Action'),
          item(3, genre: 'Comedy'),
        ],
        taste: [...context, signal(target)],
        outcomes: [(id: 1, ratedAt: now, rating: 9)],
        configurations: const {
          'current': RecommendationConfig(),
          'variant': RecommendationConfig(
            savedUnwatchedWeight: 6,
            maxRankedCandidates: 1,
          ),
        },
        tasteForConfig: (config) {
          seen.add(config);
          return [
            for (final seed in context)
              (
                media: seed.media,
                weight: config.savedUnwatchedWeight,
                favorite: false,
              ),
            signal(target, weight: 100),
          ];
        },
      );
      expect(seen.map((config) => config.savedUnwatchedWeight), [.75, 6]);
      expect(report.candidateCount, 3);
      expect(
        report.metrics.values.every((metric) => metric.eligiblePositives == 1),
        isTrue,
      );
      expect(
        report.metrics['current']!.heroCards,
        report.metrics['variant']!.heroCards,
      );
    },
  );
}
