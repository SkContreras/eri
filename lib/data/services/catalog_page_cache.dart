import 'package:jiruhub/data/services/catalog_runtime_cache.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';

/// A deliberately small, short-lived LRU for first pages. No disk persistence
/// of extension URLs or request headers. Runtime identity is part of the key,
/// including same-version reinstallations.
class CatalogPageCache extends CatalogRuntimeCache<List<ExtensionListItem>> {
  CatalogPageCache({super.clock}) : super(maxRows: maxRows);
  static final shared = CatalogPageCache();
  static const maxEntries = CatalogRuntimeCache.maxEntries;
  static const maxUnits = CatalogRuntimeCache.maxUnits;
  static const maxRows = 600;

  /// Reuse the most recent listing with evidence from this exact source.
  ExtensionListItem? findByUrl(ExtensionService runtime, String url) =>
      newestMatch(runtime, (rows) {
        for (final item in rows) {
          if (item.url == url) return item;
        }
        return null;
      });

  void put(
    ExtensionService runtime,
    String query,
    List<ExtensionListItem> rows,
  ) {
    if (!accepts(runtime) ||
        rows.isEmpty ||
        rows.length > maxRows ||
        query.length > 200) {
      return;
    }
    // Account for variable string payloads as well as the row count. This
    // conservative estimate is not a Dart heap measurement.
    var units = query.length + 64;
    for (final row in rows) {
      units +=
          128 +
          row.title.length +
          row.url.length +
          (row.cover?.length ?? 0) +
          (row.update?.length ?? 0) +
          (row.releaseDate?.length ?? 0);
      for (final tag in row.tags) {
        units += tag.length + 16;
      }
      for (final header
          in row.headers?.entries ?? const <MapEntry<String, String>>[]) {
        units += header.key.length + header.value.length + 32;
      }
      if (units > maxUnits) return;
    }
    store(
      runtime,
      query,
      List.unmodifiable(rows),
      ttl: query.isEmpty
          ? const Duration(seconds: 45)
          : const Duration(minutes: 2),
      units: units,
      rows: rows.length,
    );
  }
}
