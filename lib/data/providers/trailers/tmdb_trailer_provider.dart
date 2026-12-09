import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_candidate.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'trailer_provider.dart';

/// TMDB references are YouTube IDs, never direct playable media URLs.
class TmdbTrailerProvider implements MultiTrailerProvider {
  TmdbTrailerProvider({Dio? dio}) : _dio = dio ?? Dio(BaseOptions(
    baseUrl: TmdbCredential.baseUrl,
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 5),
  ));
  final Dio _dio;
  static int generation = 0;

  static void clear() {
    ++generation;
    TrailerCache.shared.clear();
  }

  static final _seasonSuffix = RegExp(
    r'\s*[:\-]?\s*(?:season\s+(\d+)|(\d+)(?:st|nd|rd|th)\s+season)\s*$',
    caseSensitive: false);
  static final _part = RegExp(r'\b(part|cour)\s*\d+\b', caseSensitive: false);

  static int? explicitSeason(List<String> titles) {
    final numbers = <int>{};
    for (final title in titles) {
      final match = _seasonSuffix.firstMatch(title);
      final n = int.tryParse(match?.group(1) ?? match?.group(2) ?? '');
      if (n != null && n > 0) numbers.add(n);
    }
    return numbers.length == 1 ? numbers.single : null;
  }

  static List<String> seriesTitles(List<String> titles) => [
    ...titles.where(_seasonSuffix.hasMatch),
    ...titles.where((title) => !_seasonSuffix.hasMatch(title)),
  ].map((title) => title.replaceFirst(_seasonSuffix, '').trim())
      .where((title) => title.isNotEmpty).toSet().toList();

  static int? matchSeries(Iterable<dynamic> rows, List<String> titles) {
    final names = seriesTitles(titles).map(AnimeDiscovery.normalize).toSet();
    final ids = <int>{};
    for (final row in rows.whereType<Map<dynamic, dynamic>>()) {
      if (row['original_language'] != 'ja' || row['adult'] == true ||
          row['genre_ids'] is! List<dynamic> || !(row['genre_ids'] as List<dynamic>).contains(16)) continue;
      if ([row['name'], row['original_name']].whereType<String>()
          .any((name) => names.contains(AnimeDiscovery.normalize(name))) &&
          row['id'] is int && (row['id'] as int) > 0) ids.add(row['id'] as int);
    }
    return ids.length == 1 ? ids.single : null;
  }

  /// Year alone cannot identify a later season or a split cour.
  static int? matchSeason(Object? rows, List<String> titles, int year,
      {int? seasonNumber, bool? hasPrequel}) {
    if (rows is! List<dynamic>) return null;
    final explicit = explicitSeason(titles);
    if (seasonNumber != null && explicit != null && seasonNumber != explicit) return null;
    final number = seasonNumber ?? explicit;
    final split = titles.any(_part.hasMatch);
    if (explicit == null && titles.any(_seasonSuffix.hasMatch)) return null;
    final names = titles.map(AnimeDiscovery.normalize).toSet();
    final seasons = rows.whereType<Map<dynamic, dynamic>>().where((row) =>
      row['season_number'] is int && (row['season_number'] as int) > 0).toList();
    final matches = <int>{};
    final sameYear = seasons.where((row) =>
      row['air_date'] is String && (row['air_date'] as String).startsWith('$year-')).toList();
    for (final row in sameYear) {
      final n = row['season_number'] as int;
      if (number != null && n != number) continue;
      final exact = row['name'] is String &&
        names.contains(AnimeDiscovery.normalize(row['name'] as String));
      if (exact || (!split && number == n) ||
          (!split && number == null && hasPrequel == false && n == 1 && sameYear.length == 1 &&
            titles.every((title) => !_seasonSuffix.hasMatch(title)))) matches.add(n);
    }
    return matches.length == 1 ? matches.single : null;
  }

  static List<TrailerCandidate> parseVideos(Object? rows,
      {required bool seasonConfirmed}) {
    if (rows is! List<dynamic>) throw StateError('Invalid TMDB video response');
    final candidates = <TrailerCandidate>[];
    for (final row in rows.whereType<Map<dynamic, dynamic>>()) {
      if (row['site'] != 'YouTube' || !['Trailer', 'Teaser'].contains(row['type']) ||
          row['key'] is! String) continue;
      final asset = TrailerAsset.youtube(row['key'] as String, provider: 'tmdb',
        language: row['iso_639_1'] is String ? row['iso_639_1'] as String : null,
        official: row['official'] == true,
        resolution: row['size'] is int ? row['size'] as int : null);
      if (asset == null) continue;
      candidates.add(TrailerCandidate(asset: asset, seasonConfirmed: seasonConfirmed,
        videoType: row['type'] as String,
        publishedAt: row['published_at'] is String
          ? DateTime.tryParse(row['published_at'] as String) : null));
    }
    return candidates;
  }

  static TrailerAsset? chooseTrailer(Object? rows, {String language = 'ja'}) {
    final candidates = TrailerCandidate.rank(parseVideos(rows, seasonConfirmed: false),
      language, DateTime.now());
    return candidates.isEmpty ? null : candidates.first.asset;
  }

  @override
  Future<TrailerAsset?> resolve(Map<dynamic, dynamic> media, {required bool recommendation}) async {
    final values = await candidates(media, recommendation: recommendation);
    return values.isEmpty ? null : values.first.asset;
  }

  @override
  Future<List<TrailerCandidate>> candidates(Map<dynamic, dynamic> media, {required bool recommendation}) async {
    final key = JiruHubStorage.getSetting(SettingKey.tmdbKey);
    final epoch = generation;
    final token = media['cancelToken'] as CancelToken?;
    final binding = recommendation ? null : media['tmdbBinding'];
    final bound = binding is ({int id, String type}) && binding.id > 0 &&
        const {'tv', 'movie'}.contains(binding.type) ? binding : null;
    bool allowed() => epoch == generation && token?.isCancelled != true &&
        (bound != null || HeroTmdbArtwork.enabled) &&
        (recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled) &&
        JiruHubStorage.getSetting(SettingKey.tmdbKey) == key;
    final credential = TmdbCredential.parse(key);
    if (!allowed() || credential == null) return [];
    final titles = media['titles'];
    final year = media['year'];
    final language = media['preferredLanguage'] is String ? media['preferredLanguage'] as String : 'ja';
    Future<Map<dynamic, dynamic>> get(String path, Map<String, dynamic> params) async {
      if (!allowed()) throw StateError('Trailer search cancelled');
      final response = await TrailerProviderBackoff.shared.request<Response<dynamic>>(PreviewDiagnosticProvider.tmdb,
        () => credential.get<dynamic>(_dio, path, cancelToken: token, query: params));
      if (!allowed() || response.data is! Map<dynamic, dynamic>) throw StateError('Invalid or cancelled TMDB response');
      return response.data as Map<dynamic, dynamic>;
    }
    if (bound != null) {
      final season = media['seasonNumber'];
      final laterRelease = media['hasPrequel'] == true ||
          (titles is List<String> && (explicitSeason(titles) ?? 1) > 1);
      final root = '${bound.type}/${bound.id}';
      final confirmedSeason = bound.type == 'tv' && season is int && season > 0;
      if (bound.type == 'tv' && !confirmedSeason && laterRelease) return [];
      final paths = [
        if (confirmedSeason) '$root/season/$season/videos',
        if (!confirmedSeason || season == 1) '$root/videos',
      ];
      for (final path in paths) {
        for (final locale in {language, 'ja-JP', 'en-US'}) {
          final response = await get(path, {'language': locale});
          final values = parseVideos(response['results'], seasonConfirmed: confirmedSeason);
          if (values.isNotEmpty) return TrailerCandidate.rank(values, language, DateTime.now());
        }
      }
      return [];
    }
    final type = AnimeDiscovery.tmdbType(media['format']);
    if (titles is! List<String> || titles.isEmpty || year is! int ||
        type == null) return [];
    final searchTitles = type == 'movie' ? titles : seriesTitles(titles);
    if (searchTitles.isEmpty) return [];
    final query = searchTitles.first;
    final search = await get('search/$type', {
      'query': query, 'include_adult': false, if (type == 'movie') 'year': year,
    });
    final rows = search['results'];
    if (rows is! List<dynamic> || search['total_pages'] is! int) throw StateError('Invalid TMDB search response');
    if (search['total_pages'] != 1) return [];
    final id = type == 'movie'
      ? HeroTmdbArtwork.exactMatch(rows, titles, year, type) : matchSeries(rows, titles);
    if (id == null) return [];
    var path = '$type/$id/videos';
    var seasonConfirmed = false;
    var allowSeriesFallback = false;
    if (type == 'tv') {
      final detail = await get('tv/$id', {});
      final season = matchSeason(detail['seasons'], titles, year,
        seasonNumber: media['seasonNumber'] is int ? media['seasonNumber'] as int : null,
        hasPrequel: media['hasPrequel'] is bool ? media['hasPrequel'] as bool : null);
      if (season == null) return [];
      path = 'tv/$id/season/$season/videos';
      seasonConfirmed = true;
      // A series trailer can stand in for season one after both matches.
      allowSeriesFallback = season == 1;
    }
    Future<List<TrailerCandidate>> videos(String endpoint, String locale) async {
      final result = await get(endpoint, {'language': locale});
      return parseVideos(result['results'], seasonConfirmed: seasonConfirmed);
    }
    var values = await videos(path, language);
    if (values.isEmpty && !language.toLowerCase().startsWith('ja')) {
      values = await videos(path, 'ja-JP');
    }
    if (values.isEmpty && allowSeriesFallback) {
      values = await videos('tv/$id/videos', language);
    }
    return TrailerCandidate.rank(values, language, DateTime.now());
  }
}
