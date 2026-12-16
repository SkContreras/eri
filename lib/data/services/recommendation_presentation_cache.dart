import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

typedef CachedRecommendationPresentation = ({
  List<Featured> hero,
  List<Featured> items,
});

/// A small last-render snapshot. The fingerprint binds it to the exact local
/// profile, permission, language and rotation; changed feedback never flashes
/// previously hidden cards while the network is loading.
class RecommendationPresentationCache {
  static const key = 'sameeri.discovery.v3.rec.presentation.v2';
  static const rotationKey = 'sameeri.discovery.v3.rec.rotation.v1';
  static const ttl = Duration(hours: 24);
  static Future<void> _writes = Future.value();
  static int _epoch = 0;
  // Discard in-memory presentations too when preferences are reset.
  static int get epoch => _epoch;

  static String fingerprint(String profileKey) =>
      sha256.convert(utf8.encode(profileKey)).toString();

  static CachedRecommendationPresentation? read(
    String profileKey,
    DateTime now,
  ) {
    if (!AnimeDiscovery.enabled) return null;
    final raw = JiruHubStorage.settings.get(key);
    if (raw is! Map ||
        raw['fingerprint'] != fingerprint(profileKey) ||
        raw['at'] is! int ||
        raw['hero'] is! List ||
        raw['items'] is! List)
      return null;
    final age = now.millisecondsSinceEpoch - (raw['at'] as int);
    if (age < 0 || age >= ttl.inMilliseconds) return null;
    List<Featured> decode(Object? value, int limit) => (value as List)
        .take(limit)
        .map(_decode)
        .whereType<Featured>()
        .toList(growable: false);
    final hero = decode(raw['hero'], 8);
    final items = decode(raw['items'], 12);
    return hero.isEmpty && items.isEmpty ? null : (hero: hero, items: items);
  }

  static Future<void> write(
    String profileKey,
    CachedRecommendationPresentation value,
    DateTime now, {
    required bool Function() current,
  }) {
    final epoch = _epoch;
    final permissionEpoch = AnimeDiscovery.recommendationPermissionEpoch;
    bool active() =>
        current() &&
        AnimeDiscovery.enabled &&
        epoch == _epoch &&
        permissionEpoch == AnimeDiscovery.recommendationPermissionEpoch;
    final result = _writes.then((_) async {
      if (!active()) return;
      final row = {
        'fingerprint': fingerprint(profileKey),
        'at': now.millisecondsSinceEpoch,
        'hero': value.hero.take(8).map(_encode).toList(),
        'items': value.items.take(12).map(_encode).toList(),
      };
      await JiruHubStorage.settings.put(key, row);
      if (!active() && identical(JiruHubStorage.settings.get(key), row)) {
        await JiruHubStorage.settings.delete(key);
      }
    });
    _writes = result.catchError((Object _) {});
    return result;
  }

  static Future<void> clear() {
    _epoch++;
    final result = _writes.then(
      (_) => JiruHubStorage.settings.deleteAll([key, rotationKey]),
    );
    _writes = result.catchError((Object _) {});
    return result;
  }

  static Map<String, Object?> _encode(Featured item) => {
    'title': item.title,
    'overview': item.overview,
    'meta': item.meta,
    'backdrop': item.backdrop,
    'reason': item.reason,
    'match': item.match,
    'adult': item.adult,
    'youtubeId': item.youtubeId,
    'cover': item.cover,
    'coverHeaders': PublicCoverRequest.headers(item.cover, item.coverHeaders),
    'anilistId': item.anilistId,
    'malId': item.malId,
    'genres': item.genres,
    'artworkYear': item.artworkYear,
    'artworkFormat': item.artworkFormat,
    'artworkAliases': item.artworkAliases,
    'trailerAniListId': item.trailerAniListId,
    'trailerHasPrequel': item.trailerHasPrequel,
    'recommendationId': item.recommendationId,
    'episodeCount': item.episodeCount,
  };

  static Featured? _decode(Object? raw) {
    if (raw is! Map ||
        raw['title'] is! String ||
        (raw['title'] as String).trim().isEmpty ||
        raw['reason'] is! String)
      return null;
    int? integer(String key) => raw[key] is int ? raw[key] as int : null;
    String? string(String key) =>
        raw[key] is String ? raw[key] as String : null;
    List<String> strings(String key) => raw[key] is List
        ? (raw[key] as List).whereType<String>().toList()
        : const [];
    return Featured(
      title: raw['title'] as String,
      overview: string('overview') ?? '',
      meta: strings('meta'),
      backdrop: string('backdrop') ?? '',
      reason: raw['reason'] as String,
      match: integer('match'),
      adult: raw['adult'] == true || raw['adult'] == null && (integer('recommendationId') ?? 0) < 0,
      youtubeId: string('youtubeId'),
      cover: string('cover'),
      coverHeaders: raw['coverHeaders'] is Map
          ? PublicCoverRequest.headers(string('cover'), {
              for (final entry in (raw['coverHeaders'] as Map).entries)
                if (entry.key is String && entry.value is String)
                  entry.key as String: entry.value as String,
            })
          : null,
      anilistId: integer('anilistId'),
      malId: integer('malId'),
      genres: strings('genres'),
      artworkYear: integer('artworkYear'),
      artworkFormat: string('artworkFormat'),
      artworkAliases: strings('artworkAliases'),
      trailerAniListId: integer('trailerAniListId'),
      trailerHasPrequel: raw['trailerHasPrequel'] is bool
          ? raw['trailerHasPrequel'] as bool
          : null,
      recommendationId: integer('recommendationId'),
      episodeCount: integer('episodeCount'),
    );
  }
}
