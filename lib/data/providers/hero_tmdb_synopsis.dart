import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class HeroTmdbSynopsis {
  static final _dio = Dio(BaseOptions(
    baseUrl: TmdbCredential.baseUrl,
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 5),
  ));
  static final _cache = <String, ({String? overview, DateTime expires})>{};
  static final _romanSuffix = RegExp(r'\s+(II|III|IV|V|VI|VII|VIII|IX|X)$',
    caseSensitive: false);
  static const _romanSeasons = {
    'II': 2, 'III': 3, 'IV': 4, 'V': 5, 'VI': 6,
    'VII': 7, 'VIII': 8, 'IX': 9, 'X': 10,
  };

  static bool usesSpanish(Object? locale) => locale is String &&
      locale.toLowerCase().split(RegExp('[-_]')).first == 'es';

  static bool permitted(Featured item, Object? locale) => usesSpanish(locale) &&
      TmdbCredential.parse(JiruHubStorage.getSetting(SettingKey.tmdbKey)) != null &&
      (item.anilistId != null ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled);

  static Future<String?> resolve(Featured item, {required String locale,
      required CancelToken token}) async {
    final rawCredential = JiruHubStorage.getSetting(SettingKey.tmdbKey);
    final credential = TmdbCredential.parse(rawCredential);
    final year = item.artworkYear;
    final type = switch (item.artworkFormat) {
      'MOVIE' => 'movie',
      'TV' || 'TV_SHORT' || 'ONA' => 'tv',
      _ => null,
    };
    bool allowed() => !token.isCancelled && permitted(item, locale) &&
        JiruHubStorage.getSetting(SettingKey.tmdbKey) == rawCredential &&
        JiruHubStorage.getSetting(SettingKey.language) == locale;
    if (credential == null || type == null || year == null || !allowed()) return null;

    final titles = item.artworkAliases.isEmpty ? [item.title] : item.artworkAliases;
    final key = jsonEncode([rawCredential.hashCode, locale, type, year,
      titles, item.trailerSeasonNumber, item.trailerHasPrequel]);
    final previous = _cache.remove(key);
    if (previous != null && DateTime.now().isBefore(previous.expires)) {
      _cache[key] = previous;
      return previous.overview;
    }

    Future<Map> get(String path, [Map<String, dynamic> query = const {}]) async {
      if (!allowed()) throw StateError('Synopsis lookup cancelled');
      final response = await TrailerProviderBackoff.shared.request<Response<dynamic>>(
        PreviewDiagnosticProvider.tmdb,
        () => credential.get<dynamic>(_dio, path, query: query, cancelToken: token),
      );
      final data = response.data;
      if (!allowed() || data is! Map) throw StateError('Invalid synopsis response');
      return data;
    }

    Future<String?> lookup() async {
      final seriesNames = type == 'tv'
          ? TmdbTrailerProvider.seriesTitles(titles.map((name) =>
              name.replaceFirst(_romanSuffix, '')).toList())
          : titles;
      if (seriesNames.isEmpty) return null;
      final search = await get('search/$type', {
        'query': seriesNames.first, 'include_adult': false,
        if (type == 'movie') 'year': year,
      });
      final results = search['results'];
      if (results is! List) throw StateError('Invalid synopsis search');
      final id = type == 'movie'
          ? HeroTmdbArtwork.exactMatch(results, titles, year, type)
          : TmdbTrailerProvider.matchSeries(results, seriesNames);
      if (id == null) return null;

      if (type == 'movie') {
        final translations = await get('movie/$id/translations');
        return _spanishOverview(translations['translations'], locale);
      }

      final roman = titles.map((title) =>
        _romanSeasons[_romanSuffix.firstMatch(title)?.group(1)?.toUpperCase()])
        .whereType<int>().toSet();
      final seasonHint = item.trailerSeasonNumber ?? TmdbTrailerProvider.explicitSeason(titles)
          ?? (roman.length == 1 ? roman.single : null);
      final series = await get('tv/$id');
      final season = TmdbTrailerProvider.matchSeason(series['seasons'], titles, year,
        seasonNumber: seasonHint, hasPrequel: item.trailerHasPrequel);
      if (season == null) return null;
      final translations = await get('tv/$id/season/$season/translations');
      final overview = _spanishOverview(translations['translations'], locale);
      if (overview != null || season != 1) return overview;
      final seriesTranslations = await get('tv/$id/translations');
      return _spanishOverview(seriesTranslations['translations'], locale);
    }

    try {
      final overview = await lookup();
      if (!allowed()) return null;
      final ttl = overview == null ? const Duration(hours: 1) : const Duration(hours: 24);
      _cache[key] = (overview: overview, expires: DateTime.now().add(ttl));
      while (_cache.length > 64) { _cache.remove(_cache.keys.first); }
      return overview;
    } catch (_) {
      return null;
    }
  }

  static String? _spanishOverview(Object? rows, String locale) {
    if (rows is! List) throw StateError('Invalid TMDB translations');
    final region = locale.toUpperCase().split(RegExp('[-_]')).last;
    final preferred = {if (region != 'ES' || locale.length > 2) region, 'MX', 'ES'}.toList();
    String? best;
    var bestRank = preferred.length + 1;
    for (final row in rows.whereType<Map>()) {
      if (row['iso_639_1'] != 'es') continue;
      final data = row['data'];
      final text = data is Map ? data['overview'] : null;
      if (text is! String || text.trim().isEmpty) continue;
      final country = row['iso_3166_1'];
      final index = country is String ? preferred.indexOf(country) : -1;
      final rank = index < 0 ? preferred.length : index;
      if (rank < bestRank) {
        best = text.trim();
        bestRank = rank;
      }
    }
    return best;
  }
}
