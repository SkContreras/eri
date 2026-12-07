import 'package:jiruhub/data/providers/anime_discovery.dart';

/// Pure ranking logic; no network or persistence.
class RecommendationService {
  static List<({Map media, int score})> rank(
    Iterable<Map> candidates, Map<String, int> taste, {
    Set<int> knownIds = const {},
    Set<String> knownTitles = const {},
    Set<int> recentlyShown = const {},
    int limit = 6,
  }) {
    final ranked = <({Map media, int score})>[];
    final ids = <int>{};
    for (final media in candidates) {
      final id = media['id'];
      if (id is! int || media['isAdult'] == true ||
          knownIds.contains(id) || !ids.add(id)) continue;
      final titles = AnimeDiscovery.titles(media);
      if (titles.isEmpty || titles.any((t) =>
          knownTitles.contains(AnimeDiscovery.normalize(t)))) continue;
      final affinity = AnimeDiscovery.matchPercent(
          AnimeDiscovery.genres(media), taste);
      if (affinity == 0 && taste.isNotEmpty) continue;
      final rating = media['averageScore'];
      final quality = rating is num ? rating.clamp(0, 100) : 50;
      final score = (affinity * .85 + quality * .15).round();
      ranked.add((media: media, score: score));
    }
    ranked.sort((a, b) {
      final recent = (recentlyShown.contains(a.media['id']) ? 1 : 0)
          .compareTo(recentlyShown.contains(b.media['id']) ? 1 : 0);
      if (recent != 0) return recent;
      final score = b.score.compareTo(a.score);
      return score != 0 ? score :
          (a.media['id'] as int).compareTo(b.media['id'] as int);
    });
    final result = <({Map media, int score})>[];
    final usedTitles = <String>{};
    while (ranked.isNotEmpty && result.length < limit) {
      // Prefer a different primary genre when comparable candidates exist.
      final first = ranked.first;
      final previousGenres = result.isEmpty ? <String>{} :
          AnimeDiscovery.genres(result.last.media).toSet();
      final index = ranked.indexWhere((r) =>
          recentlyShown.contains(r.media['id']) ==
              recentlyShown.contains(first.media['id']) &&
          r.score >= first.score - 12 &&
          AnimeDiscovery.genres(r.media).any((g) => !previousGenres.contains(g)));
      final candidate = ranked.removeAt(index < 0 ? 0 : index);
      final titles = AnimeDiscovery.titles(candidate.media)
          .map(AnimeDiscovery.normalize).toSet();
      if (titles.any(usedTitles.contains)) continue;
      usedTitles.addAll(titles);
      result.add(candidate);
    }
    return result;
  }
}
