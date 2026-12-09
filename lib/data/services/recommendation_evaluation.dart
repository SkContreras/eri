import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

typedef LaterAnimeOutcome = ({
  int id,
  DateTime startedAt,
  DateTime outcomeAt,
  bool completed,
  double? rating,
});
typedef RecommendationMetrics = ({
  int hits, int eligiblePositives, double? recallAt10,
  int topFranchises, int heroCards, int playableHeroCards,
});

/// Compares three rankers against the same point-in-time catalog and history.
class RecommendationEvaluation {
  static Map<String, RecommendationMetrics> compare({
    required DateTime cutoff,
    required DateTime through,
    required Iterable<Map> catalogAtCutoff,
    required Iterable<AnimeTaste> tasteAtCutoff,
    required Set<int> seenOrSavedAtCutoff,
    required Set<int> playableAtCutoff,
    required Iterable<LaterAnimeOutcome> outcomes,
    Map<int, Map<int, int>> communityAtCutoff = const {},
    TraitFrequency? traitFrequencyAtCutoff,
    bool adultAllowed = false,
    int heroSize = 6,
  }) {
    final history = tasteAtCutoff.toList();
    final ranked = RecommendationService.rank(catalogAtCutoff, history,
      community: communityAtCutoff, knownIds: seenOrSavedAtCutoff,
      adultAllowed: adultAllowed, now: cutoff, traitFrequency: traitFrequencyAtCutoff);
    int id(RankedAnime entry) => entry.media['id'] as int;
    final eligible = ranked.map(id).toSet();
    final positives = outcomes.where((item) =>
      eligible.contains(item.id) && item.startedAt.isAfter(cutoff) &&
      !item.outcomeAt.isBefore(item.startedAt) && !item.outcomeAt.isAfter(through) &&
      (item.completed || (item.rating ?? 0) >= 8)).map((item) => item.id).toSet();
    final groups = RecommendationService.franchises([
      ...ranked.map((item) => item.media), ...history.map((item) => item.media),
    ]);

    final interests = <String, double>{};
    for (final seed in history) {
      if (!adultAllowed && seed.media['isAdult'] != false) continue;
      for (final genre in AnimeDiscovery.genres(seed.media)) {
        interests.update(genre, (value) => value + seed.weight, ifAbsent: () => seed.weight);
      }
    }
    interests.removeWhere((_, weight) => weight <= 0);
    final totalInterest = interests.values.fold<double>(0, (sum, weight) => sum + weight);
    double genreScore(RankedAnime entry) {
      final genres = AnimeDiscovery.genres(entry.media);
      if (totalInterest == 0 || genres.isEmpty) return 0;
      return genres.fold<double>(0, (sum, genre) => sum + (interests[genre] ?? 0)) / totalInterest;
    }

    num popularity(RankedAnime entry) {
      final value = entry.media['popularity'];
      return value is num ? value : 0;
    }

    List<RankedAnime> baseline(num Function(RankedAnime) score) => [...ranked]..sort((a, b) {
      final order = score(b).compareTo(score(a));
      return order == 0 ? id(a).compareTo(id(b)) : order;
    });

    RecommendationMetrics measure(List<RankedAnime> top, List<RankedAnime> hero) {
      final ids = top.map(id).toSet();
      final hits = ids.intersection(positives).length;
      return (hits: hits, eligiblePositives: positives.length,
        recallAt10: positives.isEmpty ? null : hits / positives.length,
        topFranchises: ids.map((id) => groups[id] ?? id).toSet().length,
        heroCards: hero.length,
        playableHeroCards: hero.map(id).where(playableAtCutoff.contains).length);
    }

    final genre = baseline(genreScore);
    final popular = baseline(popularity);
    return {
      'hybrid': measure(
        RecommendationService.diversify(ranked, limit: 10, franchiseIds: groups),
        RecommendationService.diversify(ranked, limit: heroSize, franchiseIds: groups,
          eligible: playableAtCutoff)),
      'genres': measure(genre.take(10).toList(), genre.take(heroSize).toList()),
      'popularity': measure(popular.take(10).toList(), popular.take(heroSize).toList()),
    };
  }
}
