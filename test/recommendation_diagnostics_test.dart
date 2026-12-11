import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/recommendation_diagnostics.dart';
import 'package:jiruhub/data/services/taste_profile_builder.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/models/recommendation_config.dart';
import 'package:jiruhub/views/widgets/settings/recommendation_evaluation_view.dart';

Map<dynamic, dynamic> anime(
  int id,
  String title, {
  String genre = 'Action',
  List<String> aliases = const [],
}) => {
  'id': id,
  'isAdult': false,
  'title': {'romaji': title},
  'synonyms': aliases,
  'genres': [genre],
  'averageScore': 75,
  'stats': {
    'scoreDistribution': [
      {'amount': 1000},
    ],
  },
};

Favorite saved(String title, int id) => Favorite()
  ..package = 'fixture'
  ..url = '/anime/$id'
  ..title = title
  ..type = ExtensionType.bangumi;

RecommendationDiagnosticSnapshot snapshot({
  required TasteProfile profile,
  Map<String, Map<dynamic, dynamic>> resolved = const {},
  Iterable<Map<dynamic, dynamic>> extra = const [],
  Iterable<Map<dynamic, dynamic>> catalog = const [],
  Set<int> known = const {},
}) => RecommendationDiagnosticSnapshot(
  profile: profile,
  resolvedTitles: resolved,
  explicitMedia: extra,
  catalog: catalog,
  knownIds: known,
  knownTitles: profile.knownTitles,
  community: const {},
  traitFrequency: null,
  adultAllowed: false,
  heroSize: 6,
);

RecommendationDiagnosticSnapshot comparisonFixture(DateTime now) {
  final target = anime(1, 'Held out');
  final pending = {
    for (var id = 201; id <= 208; id++)
      id: anime(id, 'Pending $id', genre: 'Mystery'),
  };
  final profile = TasteProfileBuilder.build(
    now: now,
    favorites: [for (final id in pending.keys) saved('Pending $id', id)],
    picks: const {'101': 'Context A', '102': 'Context B'},
    ratings: {
      'heldout': {
        'title': 'Held out',
        'score': 9,
        'at': now.millisecondsSinceEpoch,
      },
    },
  );
  return snapshot(
    profile: profile,
    resolved: {
      'heldout': target,
      for (final entry in pending.entries) 'pending${entry.key}': entry.value,
    },
    extra: [anime(101, 'Context A'), anime(102, 'Context B')],
    catalog: [
      for (var id = 10; id <= 34; id++)
        anime(id, 'Candidate $id', genre: 'Mystery'),
    ],
    known: {1, 101, 102, ...pending.keys},
  );
}

void main() {
  final now = DateTime.utc(2026, 12, 11);

  tearDown(RecommendationDiagnostics.clear);

  test(
    'diagnostic variants really rebuild saved signal weights before ranking',
    () {
      final current = comparisonFixture(now);
      final original = current.profile.seeds(
        resolvedTitles: current.resolvedTitles,
        explicitMedia: current.explicitMedia,
      );
      final variant = current.profile
          .withConfig(const RecommendationConfig(savedUnwatchedWeight: 6))
          .seeds(
            resolvedTitles: current.resolvedTitles,
            explicitMedia: current.explicitMedia,
          );
      expect(
        original.firstWhere((seed) => seed.media['id'] == 201).weight,
        .75,
      );
      expect(variant.firstWhere((seed) => seed.media['id'] == 201).weight, 6);

      final report = current.evaluate(holdoutSize: 1);
      expect(report.sufficientData, isTrue);
      expect(report.targetIds, {1});
      expect(report.candidateCount, 26);
      final actual = report.metrics['Actual']!;
      final strong = report.metrics['Guardados fuertes, sin rechazo']!;
      expect(actual.ndcgAt10, greaterThan(strong.ndcgAt10!));
      expect(
        report.metrics['Sin penalización negativa']!.ndcgAt10,
        actual.ndcgAt10,
      );
      expect(current.profile.weightOf('pending201'), .75);
    },
  );

  test(
    'ratings use unique resolved aliases and reject an ambiguous shared title',
    () {
      final profile = TasteProfileBuilder.build(
        now: now,
        ratings: {
          'englishalias': {
            'title': 'English alias',
            'score': 9,
            'at': now.millisecondsSinceEpoch,
          },
          'sharedalias': {
            'title': 'Shared alias',
            'score': 8,
            'at': now.millisecondsSinceEpoch,
          },
          'unrecognized': {
            'title': 'Unrecognized',
            'score': 10,
            'at': now.millisecondsSinceEpoch,
          },
        },
      );
      final data = snapshot(
        profile: profile,
        resolved: {
          'originalone': anime(
            1,
            'Original one',
            aliases: ['English alias', 'Shared alias'],
          ),
          'originaltwo': anime(2, 'Original two', aliases: ['Shared alias']),
        },
      );
      expect(data.ratedOutcomes, hasLength(1));
      final outcome = data.ratedOutcomes.single;
      expect(outcome.id, 1);
      expect(outcome.rating, 9);
      expect(outcome.ratedAt.toUtc(), now);
    },
  );

  test(
    'corrupt, missing and non-integer dates do not break local evaluation',
    () {
      final profile = TasteProfileBuilder.build(
        now: now,
        ratings: {
          'overflow': {'title': 'Overflow', 'score': 9, 'at': 1 << 62},
          'missing': {'title': 'Missing', 'score': 9},
          'fraction': {'title': 'Fraction', 'score': 9, 'at': 42.5},
          'negative': {'title': 'Negative', 'score': 9, 'at': -1},
        },
      );
      final data = snapshot(
        profile: profile,
        resolved: {
          'overflow': anime(1, 'Overflow'),
          'missing': anime(2, 'Missing'),
          'fraction': anime(3, 'Fraction'),
          'negative': anime(4, 'Negative'),
        },
      );
      expect(data.ratedOutcomes, isEmpty);
      expect(data.evaluate().sufficientData, isFalse);
    },
  );

  test(
    'insufficient diagnostic context reports unavailable metrics for every variant',
    () {
      final profile = TasteProfileBuilder.build(
        now: now,
        ratings: {
          'target': {
            'title': 'Target',
            'score': 9,
            'at': now.millisecondsSinceEpoch,
          },
        },
      );
      final data = snapshot(
        profile: profile,
        resolved: {'target': anime(1, 'Target')},
      );
      final report = data.evaluate();
      expect(report.sufficientData, isFalse);
      expect(report.trainingSeeds, 0);
      expect(report.metrics, hasLength(3));
      for (final row in report.metrics.values) {
        expect(row.hitAt10, isNull);
        expect(row.recallAt10, isNull);
        expect(row.ndcgAt10, isNull);
      }
    },
  );

  test('negative feedback remains usable context in diagnostic evaluation', () {
    final profile = TasteProfileBuilder.build(
      now: now,
      ratings: {
        'target': {
          'title': 'Target',
          'score': 9,
          'at': now.millisecondsSinceEpoch,
        },
      },
      feedback: const {
        '101': {'action': 'hide', 'title': 'Disliked A', 'at': 1},
        '102': {'action': 'hide', 'title': 'Disliked B', 'at': 1},
      },
    );
    final data = snapshot(
      profile: profile,
      resolved: {'target': anime(1, 'Target')},
      extra: [anime(101, 'Disliked A'), anime(102, 'Disliked B')],
      catalog: [for (var id = 10; id <= 30; id++) anime(id, 'Candidate $id')],
    );
    final report = data.evaluate();
    expect(report.trainingSeeds, 2);
    expect(report.sufficientData, isTrue);
    expect(report.metrics['Actual']!.ndcgAt10, isNotNull);
  });

  testWidgets(
    'narrow diagnostic view shows unavailable and evaluated states without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      Widget app(RecommendationDiagnosticSnapshot data) => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.25)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: RecommendationEvaluationView(
              snapshot: data,
              report: data.evaluate(holdoutSize: 1),
              interactions: const {
                'liked_seed': {'open': 12, 'hide': 1, 'similar': 2, 'later': 3},
              },
            ),
          ),
        ),
      );
      final empty = snapshot(profile: TasteProfileBuilder.build(now: now));
      await tester.pumpWidget(app(empty));
      await tester.pumpAndSettle();
      expect(find.textContaining('Aún faltan datos'), findsOneWidget);
      expect(find.textContaining('dos señales adicionales'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(app(comparisonFixture(now)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Aún faltan datos'), findsNothing);
      expect(find.text('Hit@10'), findsOneWidget);
      expect(find.text('nDCG@10'), findsOneWidget);
      await tester.ensureVisible(find.text('Interacciones locales'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
