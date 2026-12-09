/// Only remote response-cache entries are disposable. Durable AniList
/// identities, library data and application settings are never pruned here.
class DiscoveryCachePolicy {
  static const _prefixes = [
    'sameeri.discovery.v1.',
    'sameeri.discovery.v2.rec.', 'sameeri.discovery.v2.meta.',
    'sameeri.discovery.v3.rec.', 'sameeri.discovery.v3.meta.',
  ];
  static const maxEntries = 500;

  static String? responseKey(Object? key) {
    if (key is! String) return null;
    for (final prefix in _prefixes) {
      if (!key.startsWith(prefix)) continue;
      var suffix = key.substring(prefix.length);
      if (suffix.startsWith('rec.') || suffix.startsWith('meta.')) {
        suffix = suffix.substring(suffix.indexOf('.') + 1);
      }
      if (suffix.startsWith('title.') || suffix.startsWith('trailer.') || suffix.startsWith('series.installment.') || suffix.startsWith('series.title.') ||
          suffix == 'popular' || suffix.startsWith('home.catalog.') ||
          suffix.startsWith('global.trait.frequency.')) return suffix;
    }
    return null;
  }

  static Duration ttlFor(String key) {
    if (key.startsWith('global.trait.frequency.') || key.startsWith('series.')) return const Duration(days: 7);
    if (key.startsWith('home.catalog.')) return const Duration(hours: 1);
    return const Duration(hours: 24);
  }

  static List<String> pruneKeys(Iterable<Object?> keys, Object? Function(String) read,
      DateTime now, {int capacity = maxEntries}) {
    final expired = <String>[];
    final retained = <MapEntry<String, int>>[];
    final timestamp = now.millisecondsSinceEpoch;
    for (final key in keys) {
      final suffix = responseKey(key);
      if (suffix == null || key is! String) continue;
      final raw = read(key);
      final at = raw is Map ? raw['at'] : null;
      if (at is! int || at > timestamp ||
          timestamp - at >= ttlFor(suffix).inMilliseconds) {
        expired.add(key);
      } else {
        retained.add(MapEntry(key, at));
      }
    }
    retained.sort((a,b) => b.value.compareTo(a.value));
    expired.addAll(retained.skip(capacity < 0 ? 0 : capacity).map((e) => e.key));
    return expired;
  }
}
