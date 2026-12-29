import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Bounded local counters by explanation, with no titles, URLs or per-click
/// timeline. These metrics are never included in an AniList request.
class RecommendationInteractionStore {
  static const actions = {'open', 'hide', 'later', 'similar', 'skip'};
  static const reasons = {
    'liked_seed',
    'interest_seed',
    'discover',
    'sequel',
    'recent',
    'trending',
  };

  static String reasonCategory(String reason) {
    if (reason.startsWith('Porque te gustó ')) return 'liked_seed';
    if (reason.startsWith('Por tu interés en ')) return 'interest_seed';
    if (reason == 'Siguiente temporada') return 'sequel';
    if (reason == 'Estreno reciente') return 'recent';
    if (reason == 'En tendencia') return 'trending';
    return 'discover';
  }

  static Future<void> record(Featured item, String action) =>
      recordCategory(reasonCategory(item.reason), action);

  static Future<void> recordCategory(String reason, String action) async {
    final store = JiruHubStorage.homeActivity;
    if (store == null ||
        !actions.contains(action) ||
        !reasons.contains(reason) ||
        !AnimeDiscovery.enabled)
      return;
    final permissionEpoch = AnimeDiscovery.recommendationPermissionEpoch;
    await store.updateMap(
      HomeActivityStore.recommendationInteractionsKey,
      (rows) {
        final raw = rows[reason];
        final counts = raw is Map
            ? Map<String, int>.fromEntries(
                raw.entries
                    .where(
                      (entry) =>
                          actions.contains(entry.key) && entry.value is int,
                    )
                    .map(
                      (entry) =>
                          MapEntry(entry.key as String, entry.value as int),
                    ),
              )
            : <String, int>{};
        counts[action] = ((counts[action] ?? 0) + 1).clamp(0, 1000000000);
        rows[reason] = counts;
        rows.removeWhere((key, _) => !reasons.contains(key));
      },
      allowed: () =>
          AnimeDiscovery.enabled &&
          permissionEpoch == AnimeDiscovery.recommendationPermissionEpoch,
    );
  }

  static Future<Map<Object?, Object?>> read() async =>
      await JiruHubStorage.homeActivity?.readMap(
        HomeActivityStore.recommendationInteractionsKey,
      ) ??
      {};

  static Future<void> clear() async => await JiruHubStorage.homeActivity
      ?.clearMap(HomeActivityStore.recommendationInteractionsKey);
}
