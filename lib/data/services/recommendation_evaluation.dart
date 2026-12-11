import 'dart:math' as math;

import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/recommendation_config.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

typedef LaterAnimeOutcome = ({
  int id,
  DateTime startedAt,
  DateTime outcomeAt,
  bool completed,
  double? rating,
});

typedef RatedAnimeOutcome = ({int id, DateTime ratedAt, double rating});

typedef RecommendationMetrics = ({
  int hits,
  int eligiblePositives,
  double? recallAt10,

  /// Single-profile hit: 1 if any held-out positive is in the top 10.
  double? hitAt10,

  /// Binary-relevance normalized discounted cumulative gain at 10.
  double? ndcgAt10,
  int topFranchises,
  int heroCards,
  int playableHeroCards,
});

class RecommendationHoldoutReport {
  RecommendationHoldoutReport({
    required Map<String, RecommendationMetrics> metrics,
    required Set<int> targetIds,
    required this.candidateCount,
    required this.trainingSeeds,
    required this.sufficientData,
  }) : metrics = Map.unmodifiable(metrics),
       targetIds = Set.unmodifiable(targetIds);

  final Map<String, RecommendationMetrics> metrics;
  final Set<int> targetIds;
  final int candidateCount;
  final int trainingSeeds;
  final bool sufficientData;
}

/// Pure local evaluation. [compare] requires actual point-in-time inputs.
/// [compareHoldout] measures retrospective recovery in the current catalog;
/// it does not estimate future preference or candidate-retrieval recall.
class RecommendationEvaluation {
  static Map<String, RecommendationMetrics> compare({
    required DateTime cutoff,
    required DateTime through,
    required Iterable<Map<dynamic, dynamic>> catalogAtCutoff,
    required Iterable<AnimeTaste> tasteAtCutoff,
    required Set<int> seenOrSavedAtCutoff,
    required Set<int> playableAtCutoff,
    required Iterable<LaterAnimeOutcome> outcomes,
    Map<int, Map<int, int>> communityAtCutoff = const {},
    TraitFrequency? traitFrequencyAtCutoff,
    bool adultAllowed = false,
    int heroSize = 6,
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    final history = tasteAtCutoff.toList();
    final ranked = RecommendationService.rank(
      catalogAtCutoff,
      history,
      community: communityAtCutoff,
      knownIds: seenOrSavedAtCutoff,
      adultAllowed: adultAllowed,
      now: cutoff,
      traitFrequency: traitFrequencyAtCutoff,
      config: config,
    );
    int id(RankedAnime entry) => entry.media['id'] as int;
    final eligible = ranked.map(id).toSet();
    final positives = outcomes
        .where(
          (item) =>
              eligible.contains(item.id) &&
              item.startedAt.isAfter(cutoff) &&
              !item.outcomeAt.isBefore(item.startedAt) &&
              !item.outcomeAt.isAfter(through) &&
              (item.completed || (item.rating ?? 0) >= 8),
        )
        .map((item) => item.id)
        .toSet();
    final groups = RecommendationService.franchises([
      ...ranked.map((item) => item.media),
      ...history.map((item) => item.media),
    ]);
    final interests = <String, double>{};
    for (final seed in history) {
      if (!adultAllowed && seed.media['isAdult'] != false) continue;
      for (final genre in AnimeDiscovery.genres(seed.media)) {
        interests.update(
          genre,
          (value) => value + seed.weight,
          ifAbsent: () => seed.weight,
        );
      }
    }
    interests.removeWhere((_, weight) => weight <= 0);
    final totalInterest = interests.values.fold<double>(
      0,
      (sum, weight) => sum + weight,
    );
    double genreScore(RankedAnime entry) {
      final genres = AnimeDiscovery.genres(entry.media);
      if (totalInterest == 0 || genres.isEmpty) return 0;
      return genres.fold<double>(
            0,
            (sum, genre) => sum + (interests[genre] ?? 0),
          ) /
          totalInterest;
    }

    num popularity(RankedAnime entry) {
      final value = entry.media['popularity'];
      return value is num && value.isFinite ? value : 0;
    }

    List<RankedAnime> baseline(num Function(RankedAnime) score) =>
        [...ranked]..sort((a, b) {
          final order = score(b).compareTo(score(a));
          return order == 0 ? id(a).compareTo(id(b)) : order;
        });
    RecommendationMetrics measure(
      List<RankedAnime> top,
      List<RankedAnime> hero,
    ) => _measure(top, hero, positives, groups, playableAtCutoff);

    final genre = baseline(genreScore);
    final popular = baseline(popularity);
    return {
      'hybrid': measure(
        RecommendationService.diversify(
          ranked,
          limit: 10,
          franchiseIds: groups,
          config: config,
        ),
        RecommendationService.diversify(
          ranked,
          limit: heroSize,
          franchiseIds: groups,
          eligible: playableAtCutoff,
          config: config,
        ),
      ),
      'genres': measure(genre.take(10).toList(), genre.take(heroSize).toList()),
      'popularity': measure(
        popular.take(10).toList(),
        popular.take(heroSize).toList(),
      ),
    };
  }

  /// Hold out the latest K titles rated >=8. Their IDs, aliases, duplicate
  /// representations and community seed links are removed from training.
  /// Target metadata is injected into one shared pool. [tasteForConfig]
  /// rebuilds signal weights so variants can compare saved-unwatched weights.
  /// The default minimum of 20 eligible candidates prevents a perfect score
  /// caused only by injecting the held-out titles into an otherwise empty pool.
  static RecommendationHoldoutReport compareHoldout({
    required DateTime now,
    required Iterable<Map<dynamic, dynamic>> catalog,
    required Iterable<AnimeTaste> taste,
    required Iterable<RatedAnimeOutcome> outcomes,
    Set<int> knownIds = const {},
    Set<String> knownTitles = const {},
    Map<String, RecommendationConfig> configurations = const {
      'Actual': RecommendationConfig(),
    },
    Iterable<AnimeTaste> Function(RecommendationConfig)? tasteForConfig,
    Map<int, Map<int, int>> community = const {},
    TraitFrequency? traitFrequency,
    Set<int> playableIds = const {},
    bool adultAllowed = false,
    int holdoutSize = 3,
    int minTrainingSeeds = 2,
    int minCandidates = 20,
    int heroSize = 6,
  }) {
    final history = taste.toList();
    final sourceCatalog = catalog.toList();
    final metadata = <int, Map<dynamic, dynamic>>{};
    for (final media in [
      ...sourceCatalog,
      ...history.map((row) => row.media),
    ]) {
      final id = media['id'];
      if (id is! int ||
          id <= 0 ||
          AnimeDiscovery.titles(media).isEmpty ||
          !adultAllowed && media['isAdult'] != false) {
        continue;
      }
      metadata.putIfAbsent(id, () => media);
    }
    // Resolve the latest rating first: an old 9 followed by a 3 is not positive.
    final latest = <int, RatedAnimeOutcome>{};
    for (final row in outcomes) {
      if (row.id <= 0 ||
          !row.rating.isFinite ||
          row.rating < 1 ||
          row.rating > 10 ||
          row.ratedAt.isAfter(now)) {
        continue;
      }
      final old = latest[row.id];
      if (old == null ||
          row.ratedAt.isAfter(old.ratedAt) ||
          row.ratedAt == old.ratedAt && row.rating < old.rating) {
        latest[row.id] = row;
      }
    }
    final positive =
        latest.values
            .where((row) => row.rating >= 8 && metadata.containsKey(row.id))
            .toList()
          ..sort((a, b) {
            final order = b.ratedAt.compareTo(a.ratedAt);
            return order == 0 ? a.id.compareTo(b.id) : order;
          });
    final targets = positive
        .take(holdoutSize.clamp(0, 100))
        .map((row) => row.id)
        .toSet();
    Set<String> aliases(Map<dynamic, dynamic> media) => AnimeDiscovery.titles(
      media,
    ).map(AnimeDiscovery.normalize).where((title) => title.isNotEmpty).toSet();
    final targetAliases = {for (final id in targets) ...aliases(metadata[id]!)};
    final removedIds = <int>{...targets};
    bool heldOut(Map<dynamic, dynamic> media) =>
        removedIds.contains(media['id']) ||
        aliases(media).any(targetAliases.contains);
    // Close alias chains (A/B and B/C) before removing training evidence.
    // This also removes C-only representations returned by a config callback.
    final allMetadata = [...sourceCatalog, ...history.map((row) => row.media)];
    var expanded = true;
    while (expanded) {
      expanded = false;
      for (final row in allMetadata) {
        if (!heldOut(row)) continue;
        final id = row['id'];
        if (id is int && removedIds.add(id)) expanded = true;
        for (final alias in aliases(row)) {
          if (targetAliases.add(alias)) expanded = true;
        }
      }
    }
    final cleanKnownIds = knownIds.difference(removedIds);
    final cleanKnownTitles = knownTitles
        .map(AnimeDiscovery.normalize)
        .where((title) => title.isNotEmpty && !targetAliases.contains(title))
        .toSet();
    final commonPool = <Map<dynamic, dynamic>>[
      for (final id in targets) metadata[id]!,
      for (final media in sourceCatalog)
        if (!heldOut(media)) media,
    ];
    final cleanCommunity = <int, Map<int, int>>{
      for (final entry in community.entries)
        entry.key: {
          for (final link in entry.value.entries)
            if (!removedIds.contains(link.key)) link.key: link.value,
        },
    };
    List<AnimeTaste> training(Iterable<AnimeTaste> source) => source
        .where(
          (seed) =>
              !heldOut(seed.media) &&
              seed.weight.isFinite &&
              seed.weight != 0 &&
              (adultAllowed || seed.media['isAdult'] == false),
        )
        .toList();
    final trained = training(history);
    final trainingIds = {
      for (final seed in trained)
        if (seed.media['id'] is int &&
            UserTasteProfile.features(seed.media).isNotEmpty)
          seed.media['id'] as int,
    };
    final sufficient =
        targets.isNotEmpty &&
        trainingIds.length >= minTrainingSeeds.clamp(1, 100);
    final metrics = <String, RecommendationMetrics>{};
    var candidateCount = 0;
    for (final variant in configurations.entries) {
      final seeds = tasteForConfig == null
          ? trained
          : training(tasteForConfig(variant.value));
      // A weight comparison must not silently compare different candidate caps.
      final rankingConfig = variant.value.copyWith(
        maxRankedCandidates: math.max(1, commonPool.length),
      );
      final ranked = RecommendationService.rank(
        commonPool,
        seeds,
        now: now,
        adultAllowed: adultAllowed,
        knownIds: cleanKnownIds,
        knownTitles: cleanKnownTitles,
        community: cleanCommunity,
        traitFrequency: traitFrequency,
        config: rankingConfig,
      );
      candidateCount = ranked.length;
      final measurable =
          sufficient && candidateCount >= minCandidates.clamp(1, 100000);
      final groups = RecommendationService.franchises([
        ...commonPool,
        ...seeds.map((row) => row.media),
      ]);
      metrics[variant.key] = _measure(
        measurable
            ? RecommendationService.diversify(
                ranked,
                limit: 10,
                franchiseIds: groups,
                config: rankingConfig,
              )
            : [],
        measurable
            ? RecommendationService.diversify(
                ranked,
                limit: heroSize,
                franchiseIds: groups,
                eligible: playableIds,
                config: rankingConfig,
              )
            : [],
        targets,
        groups,
        playableIds,
        available: measurable,
      );
    }
    return RecommendationHoldoutReport(
      metrics: metrics,
      targetIds: targets,
      candidateCount: candidateCount,
      trainingSeeds: trainingIds.length,
      sufficientData:
          sufficient && candidateCount >= minCandidates.clamp(1, 100000),
    );
  }

  static RecommendationMetrics _measure(
    List<RankedAnime> top,
    List<RankedAnime> hero,
    Set<int> positives,
    Map<int, int> groups,
    Set<int> playable, {
    bool available = true,
  }) {
    final ids = top.take(10).map((row) => row.media['id'] as int).toList();
    final hits = ids.toSet().intersection(positives).length;
    final measurable = available && positives.isNotEmpty;
    double discount(int zeroBased) => 1 / (math.log(zeroBased + 2) / math.ln2);
    var dcg = 0.0;
    for (var i = 0; i < ids.length; i++) {
      if (positives.contains(ids[i])) dcg += discount(i);
    }
    final ideal = List.generate(
      math.min(10, positives.length),
      discount,
    ).fold<double>(0, (sum, value) => sum + value);
    return (
      hits: hits,
      eligiblePositives: positives.length,
      recallAt10: measurable ? hits / positives.length : null,
      hitAt10: measurable ? (hits > 0 ? 1.0 : 0.0) : null,
      ndcgAt10: measurable && ideal > 0
          ? (dcg / ideal).clamp(0, 1).toDouble()
          : null,
      topFranchises: ids.map((id) => groups[id] ?? id).toSet().length,
      heroCards: hero.length,
      playableHeroCards: hero
          .where((row) => playable.contains(row.media['id']))
          .length,
    );
  }
}
