import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';

import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';

typedef HeroTmdbImages = ({String? backdrop, String? logo});

class HeroTmdbArtwork {
  static final _dio = Dio(BaseOptions(baseUrl: TmdbCredential.baseUrl,
    connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 6)));
  static final _cache = <String, ({DateTime at, HeroTmdbImages value})>{};
  static final _pending = <String, Future<HeroTmdbImages>>{};
  static const HeroTmdbImages empty = (backdrop: null, logo: null);
  static bool get enabled => JiruHubStorage.getSetting(SettingKey.homeTmdbArtwork) == true;
  static bool _allowed(bool recommendation) => enabled &&
    (recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled);

  static int? exactMatch(Iterable rows, List<String> titles, int year, String type) {
    final names = titles.map(AnimeDiscovery.normalize).where((s) => s.isNotEmpty).toSet();
    final ids = <int>{};
    for (final row in rows.whereType<Map>()) {
      final date = row[type == 'movie' ? 'release_date' : 'first_air_date'];
      if (date is! String || !date.startsWith('$year-') ||
          row['original_language'] != 'ja' || row['adult'] == true ||
          row['genre_ids'] is! List || !(row['genre_ids'] as List).contains(16)) continue;
      final values = [row['title'],row['original_title'],row['name'],row['original_name']];
      if (values.whereType<String>().any((s) => names.contains(AnimeDiscovery.normalize(s))) &&
          row['id'] is int && (row['id'] as int) > 0) ids.add(row['id'] as int);
    }
    return ids.length == 1 ? ids.single : null;
  }

  static String? chooseImage(Object? rows, String language, {required bool logo}) {
    if (rows is! List) return null;
    final accepted = rows.whereType<Map>().where((row) {
      final path = row['file_path'];
      final width = row['width'];
      final height = row['height'];
      return path is String && RegExp(logo ? r'^/[A-Za-z0-9_-]+\.png$' : r'^/[A-Za-z0-9_-]+\.(jpg|png)$').hasMatch(path) &&
        width is num && height is num && height > 0 &&
        (logo ? width >= 240 : width >= 960 && width / height >= 1.5);
    }).toList();
    int preference(Map r) => logo
      ? (r['iso_639_1'] == language ? 3 : r['iso_639_1'] == 'en' ? 2 : r['iso_639_1'] == 'ja' ? 1 : 0)
      : (r['iso_639_1'] == null ? 1 : 0);
    accepted.sort((a,b) {
      final lang = preference(b).compareTo(preference(a));
      if (lang != 0) return lang;
      final width = (b['width'] as num).compareTo(a['width'] as num);
      return width;
    });
    if (accepted.isEmpty) return null;
    return 'https://image.tmdb.org/t/p/${logo ? 'w500' : 'w1280'}${accepted.first['file_path']}';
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
    final cacheKey = '${key.hashCode}|${recommendation ? 'rec' : 'meta'}|$type|$year|$lang|${titles.join('|')}';
    final cached = _cache[cacheKey];
    if (cached != null && DateTime.now().difference(cached.at) < const Duration(hours:24)) return cached.value;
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
        if (id == null) return empty;
        final images = await credential.get<dynamic>(dio ?? _dio, '$type/$id/images', cancelToken: token, query: {
          'include_image_language':'$lang,en,ja,null',
        });
        if (epoch != _epoch || !_allowed(recommendation) || images.data is! Map) return empty;
        final result = (backdrop: chooseImage(images.data['backdrops'],lang,logo:false),
          logo: chooseImage(images.data['logos'],lang,logo:true));
        _cache[cacheKey] = (at: DateTime.now(), value: result);
        while (_cache.length > 64) { _cache.remove(_cache.keys.first); }
        return result;
      } catch (_) { return empty; }
    });
    try { return await work; } finally { if (identical(_pending[cacheKey],work)) _pending.remove(cacheKey); }
  }
}
