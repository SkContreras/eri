import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';

import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';

typedef HeroTmdbImages = ({String? backdrop, String? logo});

class HeroTmdbArtwork {
  static final _dio = Dio(BaseOptions(baseUrl: TmdbCredential.baseUrl,
    connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 6)));
  static final _cache = <String, ({DateTime expires, HeroTmdbImages value})>{};
  static final _pending = <String, Future<HeroTmdbImages>>{};
  static const HeroTmdbImages empty = (backdrop: null, logo: null);
  static bool get enabled => JiruHubStorage.getSetting(SettingKey.homeTmdbArtwork) == true;
  static bool _allowed(bool recommendation) => enabled &&
    (recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled);

  static int? exactMatch(Iterable<Object?> rows, List<String> titles, int year, String type) {
    final names = titles.map(AnimeDiscovery.normalize).where((s) => s.isNotEmpty).toSet();
    if (names.isEmpty) return null;
    int? match;
    final prefix = '$year-';
    for (final row in rows.whereType<Map<Object?, Object?>>()) {
      final date = row[type == 'movie' ? 'release_date' : 'first_air_date'];
      if (date is! String || !date.startsWith(prefix) ||
          row['original_language'] != 'ja' || row['adult'] == true ||
          row['genre_ids'] is! List || !(row['genre_ids'] as List).contains(16)) continue;
      final id = row['id'];
      if (id is! int || id <= 0 || id == match) continue;
      for (final key in const ['title', 'original_title', 'name', 'original_name']) {
        final text = row[key];
        if (text is String && names.contains(AnimeDiscovery.normalize(text))) {
          if (match != null) return null;
          match = id;
          break;
        }
      }
    }
    return match;
  }

  static final _logoPath = RegExp(r'^/[A-Za-z0-9_-]+\.png$');
  static final _backdropPath = RegExp(r'^/[A-Za-z0-9_-]+\.(jpg|png)$');

  static String? chooseImage(Object? rows, String language, {required bool logo}) {
    if (rows is! List) return null;
    final pattern = logo ? _logoPath : _backdropPath;
    String? best;
    var bestRank = -1;
    num bestWidth = 0;
    for (final row in rows.whereType<Map<Object?, Object?>>()) {
      final width = row['width'];
      final height = row['height'];
      if (width is! num || height is! num || !width.isFinite ||
          !height.isFinite || height <= 0) continue;
      if (logo ? width < 240 : width < 960 || width / height < 1.5) continue;
      final lang = row['iso_639_1'];
      final rank = logo
          ? (lang == language ? 3 : lang == 'en' ? 2 : lang == 'ja' ? 1 : 0)
          : (lang == null ? 1 : 0);
      // Keep the first match on ties. No need to copy and sort the whole gallery.
      if (rank < bestRank || (rank == bestRank && width <= bestWidth)) continue;
      final path = row['file_path'];
      if (path is! String || !pattern.hasMatch(path)) continue;
      bestRank = rank;
      bestWidth = width;
      best = path;
    }
    if (best == null) return null;
    return 'https://image.tmdb.org/t/p/${logo ? 'w500' : 'w1280'}$best';
  }

  static CancelToken _token = CancelToken();
  static int _epoch = 0;
  static void clear() {
    TmdbTrailerProvider.clear();
    ++_epoch;
    _token.cancel('Artwork permissions or configuration changed');
    _token = CancelToken();
    _pending.clear();
    _cache.clear();
  }

  static Future<HeroTmdbImages> resolve({
    required List<String> titles, required int? year, required String? format,
    required bool recommendation, Dio? dio,
  }) async {
    final type = AnimeDiscovery.tmdbType(format);
    if (!_allowed(recommendation) || year == null || titles.isEmpty ||
        type == null) return empty;
    final key = JiruHubStorage.getSetting(SettingKey.tmdbKey);
    final credential = TmdbCredential.parse(key);
    if (credential == null) return empty;
    final lang = (JiruHubStorage.getSetting(SettingKey.language) as String? ?? 'en').split('-').first;
    final cacheKey = jsonEncode([key.hashCode, recommendation, type, year, lang, titles]);
    final cached = _cache[cacheKey];
    if (cached != null && DateTime.now().isBefore(cached.expires)) return cached.value;

    HeroTmdbImages remember(HeroTmdbImages value) {
      final ttl = value == empty ? const Duration(hours: 1) : const Duration(hours: 24);
      _cache[cacheKey] = (expires: DateTime.now().add(ttl), value: value);
      while (_cache.length > 64) { _cache.remove(_cache.keys.first); }
      return value;
    }

    final epoch = _epoch;
    final token = _token;
    final work = _pending.putIfAbsent(cacheKey, () async {
      try {
        final response = await credential.get<dynamic>(dio ?? _dio, 'search/$type', cancelToken: token, query: {
          'query':titles.first, 'include_adult':false,
          if (type == 'movie') 'year':year else 'first_air_date_year':year,
        });
        if (epoch != _epoch || !_allowed(recommendation) || response.data is! Map) return empty;
        final rows = response.data['results'];
        final Object? totalPages = response.data['total_pages'];
        if (rows is! List || (totalPages is num && totalPages > 1)) return empty;
        final id = exactMatch(rows, titles, year, type);
        if (id == null) return rows.isEmpty ? remember(empty) : empty;
        final images = await credential.get<dynamic>(dio ?? _dio, '$type/$id/images', cancelToken: token, query: {
          'include_image_language':'$lang,en,ja,null',
        });
        if (epoch != _epoch || !_allowed(recommendation) || images.data is! Map) return empty;
        final result = (backdrop: chooseImage(images.data['backdrops'],lang,logo:false),
          logo: chooseImage(images.data['logos'],lang,logo:true));
        return remember(result);
      } catch (_) { return empty; }
    });
    try { return await work; } finally { if (identical(_pending[cacheKey],work)) _pending.remove(cacheKey); }
  }
}
