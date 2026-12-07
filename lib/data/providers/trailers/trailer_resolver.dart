import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'anilist_trailer_provider.dart';
import 'jikan_trailer_provider.dart';
import 'direct_trailer_provider.dart';
import 'trailer_provider.dart';
import 'tmdb_trailer_provider.dart';

class TrailerResolver {
  static TrailerAsset? direct(
    String? authorizedUrl, {
    String provider = 'direct',
    String? language,
    bool official = false,
    Duration? duration,
    int? resolution,
  }) => DirectTrailerProvider().resolveAuthorized(
    authorizedUrl, provider: provider, language: language, official: official,
    duration: duration, resolution: resolution,
  );

  static Future<TrailerAsset?> youtube({
    required String? id,
    required int? malId,
    required bool recommendation,
    bool Function()? stillCurrent,
    List<String> titles = const [],
    int? year,
    String? format,
    List<TrailerProvider>? providers,
  }) async {
    bool allowed() => (stillCurrent?.call() ?? true) &&
        (recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled);
    if (!allowed()) return null;
    final media = <String, dynamic>{
      'trailer': {'site': 'youtube', 'id': id},
      'idMal': malId,
      'titles': titles,
      'year': year,
      'format': format,
    };
    for (final provider in providers ??
        [AniListTrailerProvider(), JikanTrailerProvider(), TmdbTrailerProvider()]) {
      if (!allowed()) return null;
      try {
        final asset = await provider.resolve(media, recommendation: recommendation);
        if (!allowed()) return null;
        if (asset != null && asset.source == TrailerSource.youtube) return asset;
      } catch (_) {
        if (!allowed()) return null;
      }
    }
    return null;
  }
}
