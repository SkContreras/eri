import 'dart:math' as math;

import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/catalog_media.dart';
import 'package:jiruhub/models/recommendation_config.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

typedef AnimeTaste = ({CatalogMedia media, double weight, bool favorite});
typedef RankedAnime = ({
  CatalogMedia media,
  double score,
  double? affinity,
  String? reason,
  Map<String, double> traits,
});

/// Local ranking. Network data provides descriptors, never the user profile.
class RecommendationService {
  static const historyHalfLife = Duration(days: 90);

  static double implicitWeight(
    double base,
    DateTime at,
    DateTime now, {
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    final age = math.max(0, now.difference(at).inHours);
    final halfLife = math.max(1, config.historyHalfLife.inHours);
    return base * math.pow(0.5, age / halfLife).toDouble();
  }

  static double seedWeight({
    required bool favorite,
    required bool completed,
    required bool watched,
    required bool dropped,
    required DateTime now,
    DateTime? lastWatched,
    DateTime? ratedAt,
    double? rating,
    int? watchedSeconds,
    int activeDays = 0,
    bool explicitLike = false,
    bool explicitDislike = false,
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    // The current explicit dislike wins over an older saved item, rating or
    // completed watch. The caller resolves which feedback action is current.
    if (explicitDislike) return -config.explicitDislikeWeight;
    final validRating = rating != null && rating.isFinite
        ? rating.clamp(0, 10).toDouble()
        : null;
    final viewed = watched || completed || (watchedSeconds ?? 0) > 0;
    // Older histories have no measured playback: retain their legacy weight.
    // Measured brief visits get less credit, while sustained viewing grows
    // smoothly toward (but never above) the completed-series bonus.
    final base = completed
        ? config.completedWeight
        : watchedSeconds == null
        ? config.legacyWatchWeight
        : .2 +
              1.9 * (1 - math.exp(-math.max(0, watchedSeconds) / 7200)) +
              .65 * (1 - math.exp(-math.max(0, activeDays) / 4));
    final implicit = viewed && lastWatched != null
        ? implicitWeight(base, lastWatched, now, config: config)
        : 0.0;
    final explicit = validRating == null
        ? 0.0
        : (validRating - 5) * config.ratingWeight;
    if (explicitLike) {
      // A new like is explicit evidence even before playback. Do not count a
      // library save twice or let an old abandonment cancel the new action.
      return config.explicitLikeWeight + implicit + math.max(0.0, explicit);
    }
    // A low personal rating or a deliberate abandonment describes the user's
    // opinion. A library save or the time spent reaching that opinion must not
    // turn it positive again.
    if (validRating != null && validRating < 5) return explicit;
    if (dropped) {
      return -implicitWeight(
        config.droppedWeight,
        ratedAt ?? now,
        now,
        config: config,
      );
    }
    final saved = !favorite
        ? 0.0
        : viewed || validRating != null
        ? config.savedWatchedWeight
        : config.savedUnwatchedWeight;
    return saved + implicit + explicit;
  }

  static List<RankedAnime> rank(
    Iterable<CatalogMedia> candidates,
    Iterable<AnimeTaste> history, {
    Map<int, Map<int, int>> community = const {},
    Set<int> knownIds = const {},
    Set<String> knownTitles = const {},
    Map<int, DateTime> exposed = const {},
    TraitFrequency? traitFrequency,
    required DateTime now,
    bool adultAllowed = false,
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    final unique = <int, CatalogMedia>{};
    final aliases = <String>{...knownTitles};
    for (final media in candidates) {
      final id = media['id'];
      final titles = AnimeDiscovery.titles(
        media,
      ).map(AnimeDiscovery.normalize).toSet()..remove('');
      if (id is! int ||
          id == 0 ||
          knownIds.contains(id) ||
          unique.containsKey(id) ||
          titles.isEmpty ||
          titles.any(aliases.contains) ||
          (!adultAllowed && media['isAdult'] != false))
        continue;
      aliases.addAll(titles);
      unique[id] = media;
    }
    final seeds = <int, AnimeTaste>{};
    for (final signal in history) {
      final id = signal.media['id'];
      if (id is! int ||
          id == 0 ||
          !signal.weight.isFinite ||
          signal.weight == 0 ||
          (!adultAllowed && signal.media['isAdult'] != false))
        continue;
      final previous = seeds[id];
      if (previous == null ||
          signal.weight.abs() > previous.weight.abs() ||
          signal.weight.abs() == previous.weight.abs() &&
              signal.weight < previous.weight) {
        seeds[id] = signal;
      }
    }

    final raw = {
      for (final entry in unique.entries)
        entry.key: UserTasteProfile.features(entry.value, config: config),
    };
    Map<String, double> weighted(Map<String, double> traits) =>
        traitFrequency?.apply(traits) ?? traits;

    final positiveProfile = <String, double>{};
    final negativeProfile = <String, double>{};
    final bySeed = <int, Map<String, double>>{};
    var negatives = 0;
    var negativeConfidence = 0.0;
    for (final entry in seeds.entries) {
      final vector = weighted(
        UserTasteProfile.features(entry.value.media, config: config),
      );
      bySeed[entry.key] = vector;
      final negative = entry.value.weight < 0;
      final profile = negative ? negativeProfile : positiveProfile;
      if (negative && vector.isNotEmpty) {
        negatives++;
        negativeConfidence +=
            (entry.value.weight.abs() / config.explicitDislikeWeight).clamp(
              0,
              1,
            );
      }
      for (final trait in vector.entries) {
        profile.update(
          trait.key,
          (weight) => weight + trait.value * entry.value.weight.abs(),
          ifAbsent: () => trait.value * entry.value.weight.abs(),
        );
      }
    }
    // Separate norms preserve negative tastes instead of erasing them wherever
    // they cancel a positive trait. Confidence also preserves the distinction
    // between a weak abandonment and a strong explicit dislike after cosine
    // normalization (which by itself would erase their magnitude).
    final negativeStrength = negatives == 0
        ? 0.0
        : config.negativePenalty *
              negativeConfidence /
              (negatives + config.negativeShrinkage);
    final personalized =
        positiveProfile.isNotEmpty || negativeProfile.isNotEmpty;
    final maxSeed = seeds.values.fold<double>(
      0,
      (n, seed) => math.max(n, seed.weight),
    );
    final scoreValues = unique.values
        .map(_average)
        .whereType<double>()
        .toList();
    final average = scoreValues.isEmpty
        ? config.qualityPriorScore
        : scoreValues.reduce((a, b) => a + b) / scoreValues.length;
    final ranked = <RankedAnime>[];
    for (final entry in unique.entries) {
      final id = entry.key;
      final media = entry.value;
      final vector = weighted(raw[id]!);
      var closest = 0.0;
      var favoriteMatch = 0.0;
      var hasFavorite = false;
      String? bestTitle;
      var bestIsLiked = false;
      for (final seed in seeds.entries) {
        if (seed.value.weight <= 0 || bySeed[seed.key]!.isEmpty) continue;
        final similar = _cosine(vector, bySeed[seed.key]!);
        if (seed.value.favorite) {
          hasFavorite = true;
          favoriteMatch = math.max(favoriteMatch, similar);
        }
        final match = similar * math.sqrt(seed.value.weight / maxSeed);
        if (match > closest) {
          closest = match;
          bestTitle = AnimeDiscovery.titles(seed.value.media).firstOrNull;
          bestIsLiked =
              seed.value.favorite ||
              seed.value.weight >= config.explicitLikeWeight;
        }
      }
      double? affinity;
      if (vector.isNotEmpty && personalized) {
        final general = _cosine(vector, positiveProfile);
        final positive = hasFavorite
            ? (1 - config.favoriteAffinityShare) * general +
                  config.favoriteAffinityShare * favoriteMatch
            : general;
        affinity =
            positive -
            negativeStrength *
                _negativeSimilarity(vector, negativeProfile, config);
      }
      double? endorsed;
      if (maxSeed > 0) {
        for (final link in (community[id] ?? const <int, int>{}).entries) {
          final strength = seeds[link.key]?.weight ?? 0;
          if (strength <= 0 || link.value <= 0) continue;
          final evidence =
              link.value /
              (link.value + config.communityPrior) *
              math.sqrt(strength / maxSeed);
          if (endorsed == null || evidence > endorsed) endorsed = evidence;
        }
      }
      final rating = _average(media);
      final votes = _votes(media);
      final quality = rating == null
          ? null
          : ((rating * votes + average * config.qualityPriorVotes) /
                    (votes + config.qualityPriorVotes)) /
                100;
      var score = combinedScore(
        affinity: affinity,
        endorsement: endorsed,
        quality: quality,
        personalized: personalized,
        config: config,
      );
      final exposure = exposed[id];
      if (exposure != null) {
        final age = now.difference(exposure).inMinutes;
        final window = config.exposureWindow.inMinutes;
        if (age >= 0 && age < window)
          score -= config.exposurePenalty * (1 - age / window);
      }
      ranked.add((
        media: media,
        score: score,
        affinity: affinity,
        traits: vector,
        reason: bestTitle != null && closest >= .18 && (affinity ?? 0) > 0
            ? '${bestIsLiked ? 'Porque te gustó' : 'Por tu interés en'} $bestTitle'
            : null,
      ));
    }

    ranked.sort((a, b) {
      final score = b.score.compareTo(a.score);
      if (score != 0) return score;
      return (a.media['id'] as int).compareTo(b.media['id'] as int);
    });
    // Score the complete, mixed pool before imposing a display/memory bound.
    // A niche candidate from the last affinity query can still rank first.
    return ranked.take(config.maxRankedCandidates).toList();
  }

  /// Fixed per-profile weights: new positive evidence cannot lower the
  /// candidate's score. Cold start uses the same quality-only scale for every
  /// candidate, rather than candidate-specific weight renormalization.
  static double combinedScore({
    double? affinity,
    double? endorsement,
    double? quality,
    required bool personalized,
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    if (!personalized) return quality ?? .5;
    return config.affinityWeight * (affinity ?? 0) +
        config.endorsementWeight * (endorsement ?? 0) +
        config.qualityWeight * (quality ?? 0);
  }

  /// A percentile of measured affinity within this batch, NOT a probability
  /// the user will like the title. Hide it for sparse or undifferentiated data.
  static Map<int, int> affinityPercentiles(
    List<RankedAnime> ranked,
    Iterable<AnimeTaste> history, {
    bool adultAllowed = false,
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    final positive = <int, double>{};
    for (final seed in history) {
      final id = seed.media['id'];
      if (id is! int ||
          !seed.weight.isFinite ||
          seed.weight <= 0 ||
          (!adultAllowed && seed.media['isAdult'] != false) ||
          UserTasteProfile.features(seed.media, config: config).isEmpty)
        continue;
      positive.update(
        id,
        (weight) => math.max(weight, seed.weight),
        ifAbsent: () => seed.weight,
      );
    }
    if (positive.length < 3 ||
        positive.values.fold<double>(0, (sum, weight) => sum + weight) < 6)
      return {};
    final eligible = ranked
        .where((row) => row.affinity != null && row.affinity!.isFinite)
        .toList();
    if (eligible.length < 5) return {};
    final values = eligible.map((row) => row.affinity!).toList()..sort();
    if (values.last - values.first < .10) return {};
    const epsilon = 1e-9;
    final result = <int, int>{};
    for (final row in eligible) {
      final affinity = row.affinity!;
      if (affinity < .20) continue;
      final below = values.where((value) => value < affinity - epsilon).length;
      final tied = values
          .where((value) => (value - affinity).abs() <= epsilon)
          .length;
      // Midrank percentile gives identical affinities identical labels.
      result[row.media['id'] as int] =
          (100 * (below + tied / 2) / values.length).round();
    }
    return result;
  }

  static Map<int, int> franchises(Iterable<CatalogMedia> media) {
    final parent = <int, int>{};
    int root(int id) {
      final previous = parent[id];
      if (previous == null || previous == id) return id;
      return parent[id] = root(previous);
    }

    for (final item in media) {
      final id = item['id'];
      if (id is! int) continue;
      parent.putIfAbsent(id, () => id);
      final relations = item['relations'];
      final edges = relations is Map ? relations['edges'] : null;
      if (edges is! List) continue;
      for (final edge in edges.whereType<Map<Object?, Object?>>()) {
        if (!const {
          'SEQUEL',
          'PREQUEL',
          'PARENT',
          'SIDE_STORY',
          'ALTERNATIVE',
        }.contains(edge['relationType']))
          continue;
        final node = edge['node'];
        if (node is! Map || node['type'] != 'ANIME' || node['id'] is! int)
          continue;
        final left = root(id);
        final right = root(node['id'] as int);
        if (left != right)
          parent[math.max(left, right)] = math.min(left, right);
      }
    }
    return {for (final id in parent.keys.toList()) id: root(id)};
  }

  /// Pick representative positive tastes by MMR. A manual renewal replaces
  /// one or two of the representatives with other positive tastes, instead of
  /// merely sending the same IDs in another order. The stable part preserves
  /// useful interests; the rotating part explores the rest of the profile.
  static List<AnimeTaste> selectSeeds(
    Iterable<AnimeTaste> history, {
    int limit = 5,
    int rotation = 0,
    bool adultAllowed = false,
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    if (limit <= 0) return [];
    final unique = <int, AnimeTaste>{};
    for (final seed in history) {
      final id = seed.media['id'];
      if (id is! int ||
          id <= 0 ||
          !seed.weight.isFinite ||
          seed.weight <= 0 ||
          !adultAllowed && seed.media['isAdult'] != false)
        continue;
      final old = unique[id];
      if (old == null || seed.weight > old.weight) unique[id] = seed;
    }
    final pool = unique.values.toList()..sort(_compareSeeds);
    final initial = _selectMmr(pool, limit, config);
    if (rotation <= 0 || pool.length <= limit) return initial;
    final selected = initial.map((seed) => seed.media['id']).toSet();
    final others = pool
        .where((seed) => !selected.contains(seed.media['id']))
        .toList();
    final slots = math.min(others.length, math.max(1, limit ~/ 2));
    final cycle = rotation - 1;
    final offset = cycle * slots % others.length;
    final replacements = [
      for (var i = 0; i < slots; i++) others[(offset + i) % others.length],
    ];
    final removed = {
      for (var i = 0; i < slots; i++)
        (initial.length - 1 - (cycle + i) % initial.length),
    };
    return _selectMmr(
      [
        for (var i = 0; i < initial.length; i++)
          if (!removed.contains(i)) initial[i],
        ...replacements,
      ],
      limit,
      config,
    );
  }

  static int _compareSeeds(AnimeTaste a, AnimeTaste b) {
    final byWeight = b.weight.compareTo(a.weight);
    return byWeight != 0
        ? byWeight
        : (a.media['id'] as int).compareTo(b.media['id'] as int);
  }

  static List<AnimeTaste> _selectMmr(
    List<AnimeTaste> pool,
    int limit,
    RecommendationConfig config,
  ) {
    if (pool.isEmpty) return [];
    final remaining = [...pool]..sort(_compareSeeds);
    final maxWeight = remaining.first.weight;
    final vectors = {
      for (final seed in remaining)
        seed.media['id']: UserTasteProfile.features(seed.media, config: config),
    };
    final selected = <AnimeTaste>[];
    while (remaining.isNotEmpty && selected.length < limit) {
      double score(AnimeTaste seed) {
        final vector = vectors[seed.media['id']]!;
        final redundancy = selected.fold<double>(
          0,
          (value, other) =>
              math.max(value, _cosine(vector, vectors[other.media['id']]!)),
        );
        return config.seedRelevanceWeight * math.sqrt(seed.weight / maxWeight) -
            (1 - config.seedRelevanceWeight) * redundancy;
      }

      var best = remaining.first;
      var bestScore = score(best);
      for (final seed in remaining.skip(1)) {
        final value = score(seed);
        if (value > bestScore) {
          best = seed;
          bestScore = value;
        }
      }
      selected.add(best);
      remaining.remove(best);
    }
    return selected;
  }

  /// MMR keeps the top eligible title, then balances relevance and redundancy.
  /// Manual renewal favors fresh candidates without changing their affinity
  /// percentiles or permanently penalizing a previously displayed title.
  static List<RankedAnime> renewOrder(
    List<RankedAnime> ranked,
    Set<int> previousHero, {
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    if (ranked.length < 2 || previousHero.isEmpty) return List.of(ranked);
    final adjusted =
        <RankedAnime>[
          for (final row in ranked)
            (
              media: row.media,
              score:
                  row.score -
                  (previousHero.contains(row.media['id'])
                      ? config.renewalPenalty
                      : 0.0),
              affinity: row.affinity,
              reason: row.reason,
              traits: row.traits,
            ),
        ]..sort((a, b) {
          final score = b.score.compareTo(a.score);
          return score != 0
              ? score
              : (a.media['id'] as int).compareTo(b.media['id'] as int);
        });
    // When the catalog is exhausted, alternate the lead card rather than
    // repeating the previous lead. The caller's set preserves carousel order.
    if (adjusted.every((row) => previousHero.contains(row.media['id'])) &&
        adjusted.first.media['id'] == previousHero.first) {
      adjusted.add(adjusted.removeAt(0));
    }
    return adjusted;
  }

  static List<RankedAnime> diversify(
    List<RankedAnime> ranked, {
    required int limit,
    Set<int>? eligible,
    Map<int, int>? franchiseIds,
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    if (limit <= 0) return [];
    final groups = franchiseIds ?? franchises(ranked.map((item) => item.media));
    final remaining = ranked
        .where(
          (item) => eligible == null || eligible.contains(item.media['id']),
        )
        .toList();
    final selected = <RankedAnime>[];
    final used = <int>{};
    double redundancy(RankedAnime item) => selected.fold<double>(
      0,
      (highest, other) => math.max(highest, _cosine(item.traits, other.traits)),
    );
    int family(RankedAnime item) {
      final id = item.media['id'] as int;
      return groups[id] ?? id;
    }

    while (remaining.isNotEmpty && selected.length < limit) {
      remaining.removeWhere((item) => used.contains(family(item)));
      if (remaining.isEmpty) break;
      var best = remaining.first;
      if (selected.isNotEmpty) {
        final exploring = limit >= 3 && selected.length == limit - 1;
        final fresh = exploring
            ? remaining
                  .where(
                    (item) =>
                        (item.affinity ?? 0) >= .25 && redundancy(item) < .5,
                  )
                  .toList()
            : <RankedAnime>[];
        final pool = fresh.isNotEmpty ? fresh : remaining;
        double mmr(RankedAnime item) =>
            config.diversityRelevanceWeight * item.score -
            (1 - config.diversityRelevanceWeight) * redundancy(item);
        best = pool.reduce((a, b) => mmr(a) >= mmr(b) ? a : b);
      }
      remaining.remove(best);
      used.add(family(best));
      selected.add(best);
    }
    return selected;
  }

  /// Attenuate broad traits in the dot product, while retaining the original
  /// norms. Re-normalizing an attenuated genre-only negative would otherwise
  /// cancel the attenuation and make one disliked Fantasy title repel all
  /// Fantasy as strongly as a very specific tag.
  static double _negativeSimilarity(
    Map<String, double> candidate,
    Map<String, double> negative,
    RecommendationConfig config,
  ) {
    final normA = candidate.values.fold<double>(
      0,
      (sum, value) => sum + value * value,
    );
    final normB = negative.values.fold<double>(
      0,
      (sum, value) => sum + value * value,
    );
    if (normA == 0 || normB == 0) return 0;
    double strength(String trait) => trait.startsWith('tag:')
        ? 1.0
        : trait.startsWith('genre:')
        ? config.negativeGenreFactor
        : config.negativeContextFactor;
    final dot = candidate.entries.fold<double>(
      0,
      (sum, entry) =>
          sum + entry.value * (negative[entry.key] ?? 0) * strength(entry.key),
    );
    return (dot / math.sqrt(normA * normB)).clamp(0, 1).toDouble();
  }

  static double _cosine(Map<String, double> a, Map<String, double> b) {
    final normA = a.values.fold<double>(0, (sum, v) => sum + v * v);
    final normB = b.values.fold<double>(0, (sum, v) => sum + v * v);
    if (normA == 0 || normB == 0) return 0;
    final dot = a.entries.fold<double>(
      0,
      (sum, e) => sum + e.value * (b[e.key] ?? 0),
    );
    return (dot / math.sqrt(normA * normB)).clamp(0, 1).toDouble();
  }

  static double? _average(CatalogMedia media) {
    final value = media['averageScore'];
    return value is num && value.isFinite
        ? value.clamp(0, 100).toDouble()
        : null;
  }

  static int _votes(CatalogMedia media) {
    final stats = media['stats'];
    final rows = stats is Map ? stats['scoreDistribution'] : null;
    if (rows is! List) return 0;
    return rows
        .whereType<Map<Object?, Object?>>()
        .map((row) => row['amount'])
        .whereType<int>()
        .where((n) => n > 0)
        .fold(0, (a, b) => a + b);
  }
}
