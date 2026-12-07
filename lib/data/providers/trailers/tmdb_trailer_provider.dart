import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_candidate.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'trailer_provider.dart';

/// Optional fallback for exact anime matches, using official YouTube trailers.
class TmdbTrailerProvider implements TrailerProvider {
  TmdbTrailerProvider({Dio? dio}) : _dio = dio ?? Dio(BaseOptions(
    baseUrl: 'https://api.themoviedb.org/3/',
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 6),
  ));
  final Dio _dio;
  static final _cache = TrailerCache();
  static int _generation = 0;
  static CancelToken _token = CancelToken();

  static void clear() {
    ++_generation;
    _token.cancel('Trailer configuration changed');
    _token = CancelToken();
    _cache.clear();
  }

  static TrailerAsset? chooseTrailer(Object? rows) {
    if (rows is! List) return null;
    for (final row in rows.whereType<Map>()) {
      if (row['site'] != 'YouTube' || row['type'] != 'Trailer' ||
          row['official'] != true || row['key'] is! String) continue;
      final asset = TrailerAsset.youtube(
        row['key'] as String,
        provider: 'tmdb',
        language: row['iso_639_1'] is String ? row['iso_639_1'] as String : null,
        official: row['official'] == true,
        resolution: row['size'] is int ? row['size'] as int : null,
      );
      if (asset != null) return asset;
    }
    return null;
  }

  @override
  Future<TrailerAsset?> resolve(Map media, {required bool recommendation}) async {
    final key = JiruHubStorage.getSetting(SettingKey.tmdbKey);
    final generation = _generation;
    final token = _token;
    bool allowed() => generation == _generation && !token.isCancelled &&
        HeroTmdbArtwork.enabled &&
        (recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled) &&
        JiruHubStorage.getSetting(SettingKey.tmdbKey) == key;
    if (!allowed() || key is! String || key.trim().isEmpty) return null;
    final titles = media['titles'];
    final year = media['year'];
    final format = media['format'];
    if (titles is! List<String> || titles.isEmpty || year is! int ||
        !['MOVIE', 'TV'].contains(format)) return null;
    final type = format == 'MOVIE' ? 'movie' : 'tv';
    final cacheKey = '$generation|${key.hashCode}|$recommendation|$type|$year|${titles.join('|')}';
    final cached = _cache.get(cacheKey);
    if (cached != null) return cached.asset;
    try {
      final response = await _dio.get('search/$type', cancelToken: token,
        queryParameters: {'api_key': key, 'query': titles.first,
          'include_adult': false,
          if (type == 'movie') 'year': year else 'first_air_date_year': year});
      if (!allowed() || response.data is! Map) return null;
      final rows = response.data['results'];
      if (rows is! List || response.data['total_pages'] != 1) return null;
      final id = HeroTmdbArtwork.exactMatch(rows, titles, year, type);
      if (id == null) return null;
      final videos = await _dio.get('$type/$id/videos', cancelToken: token,
        queryParameters: {'api_key': key, 'language': 'ja-JP'});
      if (!allowed() || videos.data is! Map) return null;
      final asset = chooseTrailer(videos.data['results']);
      if (asset != null) _cache.put(cacheKey,
        TrailerCandidate(asset: asset));
      return asset;
    } catch (_) {
      return null;
    }
  }
}
