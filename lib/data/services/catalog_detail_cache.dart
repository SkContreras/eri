import 'package:jiruhub/data/services/catalog_runtime_cache.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';

/// Retain only details accepted by the identity engine. The cache is transient,
/// bounded, and keyed by runtime identity, never by URL alone.
class CatalogDetailCache extends CatalogRuntimeCache<ExtensionDetail> {
  CatalogDetailCache({super.clock});
  static final shared = CatalogDetailCache();
  static const maxEntries = CatalogRuntimeCache.maxEntries;
  static const maxUnits = CatalogRuntimeCache.maxUnits;

  @override
  bool accepts(ExtensionService runtime) =>
      runtime.isAvailable && super.accepts(runtime);

  void put(
    ExtensionService runtime,
    String url,
    ExtensionDetail detail, {
    required bool finished,
  }) {
    if (!accepts(runtime)) return;
    // Bound the actual serialized payload (including nested headers, related
    // titles and playlist entries) without retaining the serialization.
    int units;
    try {
      units = _cost(detail.toJson()) + url.length;
    } catch (_) {
      return;
    }
    store(
      runtime,
      url,
      detail,
      ttl: finished ? const Duration(minutes: 10) : const Duration(minutes: 2),
      units: units,
    );
  }

  static int _cost(Object? value) {
    if (value is String) return 24 + 2 * value.length;
    if (value is Map<Object?, Object?>) {
      return 64 +
          value.entries.fold<int>(
            0,
            (n, e) => n + _cost(e.key) + _cost(e.value),
          );
    }
    if (value is Iterable<Object?>) {
      return 32 + value.fold<int>(0, (n, e) => n + _cost(e));
    }
    // Generated toJson may contain nested model instances.
    if (value is ExtensionEpisodeGroup) return _cost(value.toJson());
    if (value is ExtensionEpisode) return _cost(value.toJson());
    if (value is ExtensionListItem) return _cost(value.toJson());
    return 32;
  }
}
