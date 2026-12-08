import 'dart:math' as math;

import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

typedef AnimeTaste = ({Map media, double weight, bool favorite});
typedef RankedAnime = ({
  Map media, double score, double? affinity, String? reason,
  Map<String, double> traits,
});

/// Local ranking. Network data provides descriptors, never the user profile.
class RecommendationService {
  static const historyHalfLife = Duration(days: 90);

  static double implicitWeight(double base, DateTime at, DateTime now) {
    final age = math.max(0, now.difference(at).inHours);
    return base * math.pow(0.5, age / historyHalfLife.inHours).toDouble();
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
  }) {
    final implicit = watched && lastWatched != null
        ? implicitWeight(completed ? 3 : 1.25, lastWatched, now) : 0.0;
    final explicit = rating == null ? 0.0 : (rating - 5) * 1.2;
    // Favorites stay meaningful even when an old watch has decayed.
    final abandoned = dropped ? implicitWeight(1.5, ratedAt ?? now, now) : 0.0;
    return (favorite ? 6.0 : 0.0) + implicit + explicit - abandoned;
  }

  static List<RankedAnime> rank(Iterable<Map> candidates, Iterable<AnimeTaste> history, {
    Map<int, Map<int, int>> community = const {},
    Set<int> knownIds = const {},
    Set<String> knownTitles = const {},
    Map<int, DateTime> exposed = const {},
    required DateTime now,
    bool adultAllowed = false,
  }) {
    final unique = <int, Map>{};
    final aliases = <String>{...knownTitles};
    for (final media in candidates) {
      final id = media['id'];
      final titles = AnimeDiscovery.titles(media).map(AnimeDiscovery.normalize).toSet()
        ..remove('');
      if (id is! int || knownIds.contains(id) || unique.containsKey(id) ||
          titles.isEmpty || titles.any(aliases.contains) ||
          (!adultAllowed && media['isAdult'] != false)) continue;
      aliases.addAll(titles);
      unique[id] = media;
      if (unique.length == 100) break;
    }
    final seeds = <int, AnimeTaste>{};
    for (final signal in history) {
      final id = signal.media['id'];
      if (id is! int || signal.weight == 0 ||
          (!adultAllowed && signal.media['isAdult'] != false)) continue;
      final previous = seeds[id];
      if (previous == null || signal.weight.abs() > previous.weight.abs()) {
        seeds[id] = signal;
      }
    }

    final raw = {for (final entry in unique.entries)
      entry.key: UserTasteProfile.features(entry.value)};
    final frequency = <String, int>{};
    for (final traits in raw.values) {
      for (final key in traits.keys) {
        frequency.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    Map<String, double> weighted(Map<String, double> traits) => {
      for (final entry in traits.entries)
        entry.key: entry.value * (1 + math.log((raw.length + 1) / ((frequency[entry.key] ?? 0) + 1))),
    };

    final profile = <String, double>{};
    final bySeed = <int, Map<String, double>>{};
    for (final entry in seeds.entries) {
      final vector = weighted(UserTasteProfile.features(entry.value.media));
      bySeed[entry.key] = vector;
      for (final trait in vector.entries) {
        profile.update(trait.key, (weight) => weight + trait.value * entry.value.weight,
          ifAbsent: () => trait.value * entry.value.weight);
      }
    }
    profile.removeWhere((_, weight) => weight <= 0);
    final maxSeed = seeds.values.fold<double>(0, (n, seed) => math.max(n, seed.weight));
    final scoreValues = unique.values.map(_average).whereType<double>().toList();
    final average = scoreValues.isEmpty ? 65.0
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
        }
      }
      double? affinity;
      if (vector.isNotEmpty && profile.isNotEmpty) {
        final general = _cosine(vector, profile);
        affinity = hasFavorite ? .65 * general + .35 * favoriteMatch : general;
      }
      double? endorsed;
      if (maxSeed > 0) {
        for (final link in (community[id] ?? const <int, int>{}).entries) {
          final strength = seeds[link.key]?.weight ?? 0;
          if (strength <= 0 || link.value <= 0) continue;
          final evidence = link.value / (link.value + 8) * math.sqrt(strength / maxSeed);
          if (endorsed == null || evidence > endorsed) endorsed = evidence;
        }
      }
      final rating = _average(media);
      final votes = _votes(media);
      final quality = rating == null ? null
          : ((rating * votes + average * 50) / (votes + 50)) / 100;
      var score = 0.0;
      var weights = 0.0;
      if (affinity != null) { score += .60 * affinity; weights += .60; }
      if (endorsed != null) { score += .25 * endorsed; weights += .25; }
      if (quality != null) { score += .15 * quality; weights += .15; }
      score = weights == 0 ? .5 : score / weights;
      final exposure = exposed[id];
      if (exposure != null) {
        final age = now.difference(exposure).inMinutes;
        if (age >= 0 && age < 1440) score -= .08 * (1 - age / 1440);
      }
      ranked.add((media: media, score: score, affinity: affinity, traits: vector,
        reason: bestTitle != null && closest >= .18 ? 'Porque te gustó $bestTitle' : null));
    }

    return ranked..sort((a, b) {
      final score = b.score.compareTo(a.score);
      if (score != 0) return score;
      return (a.media['id'] as int).compareTo(b.media['id'] as int);
    });
  }

  static Map<int, int> franchises(Iterable<Map> media) {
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
      for (final edge in edges.whereType<Map>()) {
        if (!const {'SEQUEL', 'PREQUEL', 'PARENT', 'SIDE_STORY', 'ALTERNATIVE'}
            .contains(edge['relationType'])) continue;
        final node = edge['node'];
        if (node is! Map || node['type'] != 'ANIME' || node['id'] is! int) continue;
        final left = root(id);
        final right = root(node['id'] as int);
        if (left != right) parent[math.max(left, right)] = math.min(left, right);
      }
    }
    return {for (final id in parent.keys.toList()) id: root(id)};
  }

  /// MMR keeps the top eligible title, then balances relevance and redundancy.
  static List<RankedAnime> diversify(List<RankedAnime> ranked, {
    required int limit,
    Set<int>? eligible,
    Map<int, int>? franchiseIds,
  }) {
    if (limit <= 0) return [];
    final groups = franchiseIds ?? franchises(ranked.map((item) => item.media));
    final remaining = ranked.where((item) => eligible == null || eligible.contains(item.media['id'])).toList();
    final selected = <RankedAnime>[];
    final used = <int>{};
    double redundancy(RankedAnime item) => selected.fold<double>(0,
        (highest, other) => math.max(highest, _cosine(item.traits, other.traits)));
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
        final fresh = exploring ? remaining.where((item) =>
          (item.affinity ?? 0) >= .25 && redundancy(item) < .5).toList() : <RankedAnime>[];
        final pool = fresh.isNotEmpty ? fresh : remaining;
        double mmr(RankedAnime item) => .75 * item.score - .25 * redundancy(item);
        best = pool.reduce((a, b) => mmr(a) >= mmr(b) ? a : b);
      }
      remaining.remove(best);
      used.add(family(best));
      selected.add(best);
    }
    return selected;
  }

  static double _cosine(Map<String, double> a, Map<String, double> b) {
    final normA = a.values.fold<double>(0, (sum, v) => sum + v * v);
    final normB = b.values.fold<double>(0, (sum, v) => sum + v * v);
    if (normA == 0 || normB == 0) return 0;
    final dot = a.entries.fold<double>(0, (sum, e) => sum + e.value * (b[e.key] ?? 0));
    return (dot / math.sqrt(normA * normB)).clamp(0, 1).toDouble();
  }

  static double? _average(Map media) {
    final value = media['averageScore'];
    return value is num && value.isFinite ? value.clamp(0, 100).toDouble() : null;
  }

  static int _votes(Map media) {
    final stats = media['stats'];
    final rows = stats is Map ? stats['scoreDistribution'] : null;
    if (rows is! List) return 0;
    return rows.whereType<Map>().map((row) => row['amount']).whereType<int>()
        .where((n) => n > 0).fold(0, (a, b) => a + b);
  }
}
