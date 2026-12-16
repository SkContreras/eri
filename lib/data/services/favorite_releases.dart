import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/index.dart';

/// A source can be linked by the user even without an up-to-date catalog.
/// Never infer an AniList release from a series root, artwork or title.
class FavoriteReleases {
  const FavoriteReleases([this.links = const {}]);

  final Map<CatalogSourceKey, int> links;

  static CatalogSourceKey key(Favorite item) =>
      (package: item.package, url: item.url);

  static Future<FavoriteReleases> load(Iterable<Favorite> rows) async {
    final keys = rows
        .where((f) => f.type == ExtensionType.bangumi)
        .map(key)
        .toSet()
        .toList(growable: false);
    final result = <CatalogSourceKey, int>{};
    // Read user links even if the catalog currently knows this URL. It can
    // be invalidated during a session or superseded by a manual correction.
    for (var i = 0; i < keys.length; i += 64) {
      final batch = keys.sublist(i, (i + 64).clamp(0, keys.length));
      final details = await DatabaseService.getLinkedDetails(batch);
      for (final row in details) {
        final id = int.tryParse(row.aniListID ?? '');
        if (id == null || id <= 0) continue;
        result.putIfAbsent((package: row.package, url: row.url), () => id);
      }
    }
    return FavoriteReleases(result);
  }

  FavoriteReleases changed(CatalogSourceKey source, int? id) {
    final result = Map.of(links);
    if (id == null || id <= 0) {
      result.remove(source);
    } else {
      result[source] = id;
    }
    return FavoriteReleases(result);
  }

  int? release(Favorite item) => item.type != ExtensionType.bangumi
      ? null
      : links[key(item)] ??
            UnifiedCatalogStore.releaseFor(item.package, item.url);

  CatalogSourceKey destination(Favorite item) {
    if (item.type != ExtensionType.bangumi) return key(item);
    return UnifiedCatalogStore.playableDestination(
      item.package,
      item.url,
      releaseId: release(item),
      linkedIds: links,
    );
  }

  /// Keep the most recent available local copy of each visible release.
  /// Filtering never deletes the original sources, history or progress.
  List<Favorite> visible(Iterable<Favorite> favorites) {
    final rows = <Favorite>[];
    final positions = <int, int>{};
    bool available(Favorite f) =>
        SearchSourceAccess.canOpen(f.package, requireAvailable: true);
    for (final item in favorites) {
      final id = release(item);
      if (id != null) {
        if (!AniListLibrarySync.shared.isSaved(id, locally: true)) continue;
        final previous = positions[id];
        if (previous != null) {
          if (!available(rows[previous]) && available(item)) {
            rows[previous] = item;
          }
          continue;
        }
        positions[id] = rows.length;
      }
      rows.add(item);
    }
    return rows;
  }
}
