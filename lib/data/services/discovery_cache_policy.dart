/// Only remote response-cache entries are disposable. Durable AniList
/// identities, library data and application settings are never pruned here.
class DiscoveryCachePolicy {
  static const _prefixes = [
    'sameeri.discovery.v1.',
    'sameeri.discovery.v2.rec.',
    'sameeri.discovery.v2.meta.',
    'sameeri.discovery.v3.rec.',
    'sameeri.discovery.v3.meta.',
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
      if (suffix.startsWith('title.') ||
          suffix.startsWith('detail-relations.') ||
          suffix.startsWith('trailer.') ||
          suffix.startsWith('series.installment.') ||
          suffix.startsWith('series.mal.') ||
          suffix.startsWith('series.artwork.') ||
          suffix.startsWith('series.title.') ||
          suffix == 'popular' ||
          suffix.startsWith('home.catalog.') ||
          suffix.startsWith('candidate.pool.') ||
          suffix.startsWith('anime.id.') ||
          suffix.startsWith('global.trait.frequency.'))
        return suffix;
    }
    return null;
  }

  static Duration ttlFor(String key) {
    if (key.startsWith('global.trait.frequency.') || key.startsWith('series.'))
      return const Duration(days: 7);
    if (key.startsWith('home.catalog.') || key.startsWith('candidate.pool.'))
      return const Duration(hours: 1);
    return const Duration(hours: 24);
  }

  static Duration freshness(String key, Object? data, {Duration? base}) {
    if (data == null) return const Duration(minutes: 5);
    final ttl = base ?? ttlFor(key);
    if (key.startsWith('candidate.pool.') &&
        data is Map &&
        data['partial'] == true)
      return const Duration(minutes: 5);
    if (key.startsWith('title.') ||
        key.startsWith('anime.id.') ||
        key.startsWith('series.installment.')) {
      final status = data is Map ? data['status'] : null;
      if (status == 'RELEASING') return const Duration(hours: 2);
      if (status == 'FINISHED' && ttl < const Duration(days: 3))
        return const Duration(days: 3);
    }
    return ttl;
  }

  // Freshness is not retention. A valid old response can serve as a fallback
  // during an outage, but a negative lookup never becomes a stale result.
  static Duration retention(String key, Object? data) {
    if (data == null) return const Duration(minutes: 5);
    if (key.startsWith('home.catalog.') || key.startsWith('candidate.pool.'))
      return const Duration(days: 1);
    if (key.startsWith('series.') || key.startsWith('global.trait.frequency.'))
      return const Duration(days: 14);
    return const Duration(days: 7);
  }

  static bool usable(
    Map<Object?, Object?> saved,
    String key,
    DateTime now, {
    Duration? ttl,
    bool stale = false,
  }) {
    final at = saved['at'];
    if (at is! int || !saved.containsKey('data')) return false;
    final age = now.millisecondsSinceEpoch - at;
    return age >= 0 &&
        age <
            (stale
                    ? retention(key, saved['data'])
                    : freshness(key, saved['data'], base: ttl))
                .inMilliseconds;
  }

  static List<String> pruneKeys(
    Iterable<Object?> keys,
    Object? Function(String) read,
    DateTime now, {
    int capacity = maxEntries,
  }) {
    final expired = <String>[];
    final retained = <MapEntry<String, int>>[];
    for (final key in keys) {
      final suffix = responseKey(key);
      if (suffix == null || key is! String) continue;
      final raw = read(key);
      final at = raw is Map ? raw['at'] : null;
      if (raw is! Map || !usable(raw, suffix, now, stale: true)) {
        expired.add(key);
      } else {
        retained.add(MapEntry(key, at as int));
      }
    }
    retained.sort((a, b) => b.value.compareTo(a.value));
    expired.addAll(
      retained.skip(capacity < 0 ? 0 : capacity).map((e) => e.key),
    );
    return expired;
  }
}
