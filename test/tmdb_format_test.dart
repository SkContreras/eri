import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';
import 'package:jiruhub/data/providers/hero_tmdb_synopsis.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class _Settings extends Fake implements Box<dynamic> {
  final entries = <String, dynamic>{};
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => entries[key] ?? defaultValue;
}

void main() {
  final settings = _Settings();
  setUpAll(() {
    JiruHubStorage.settings = settings;
  });
  setUp(() {
    settings.entries
      ..clear()
      ..addAll({
        SettingKey.homeOnlineDiscovery: true,
        SettingKey.homeMetadata: true,
        SettingKey.homeTmdbArtwork: true,
        SettingKey.tmdbKey: '0' * 32,
        SettingKey.language: 'es-MX',
      });
    HeroTmdbArtwork.clear();
  });

  test('artwork reuses empty responses but retries malformed data', () async {
    final dio = Dio(BaseOptions(baseUrl: TmdbCredential.baseUrl));
    addTearDown(() => dio.close(force: true));
    var calls = 0;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      calls++;
      handler.resolve(Response<Map<String, Object?>>(
        requestOptions: options,
        statusCode: 200,
        data: {'results': calls == 1 ? null : <Object?>[], 'total_pages': 0},
      ));
    }));
    Future<HeroTmdbImages> load(List<String> titles) => HeroTmdbArtwork.resolve(
      titles: titles, year: 2023, format: 'TV', recommendation: true, dio: dio);
    await load(['A|B']);
    await load(['A|B']);
    await load(['A|B']);
    expect(calls, 2);
    await load(['A', 'B']);
    expect(calls, 3);
    HeroTmdbArtwork.clear();
    await load(['A|B']);
    expect(calls, 4);
  });

  const supported = {
    'MOVIE': 'movie',
    'TV': 'tv',
    'TV_SHORT': 'tv',
    'ONA': 'tv',
  };

  test('AniList format mapping rejects unknown and unsupported formats', () {
    for (final entry in supported.entries) {
      expect(AnimeDiscovery.tmdbType(entry.key), entry.value);
    }
    for (final format in [null, '', 'OVA', 'SPECIAL', 'MUSIC', 'MANGA', 'UNKNOWN', 1]) {
      expect(AnimeDiscovery.tmdbType(format), isNull);
    }
  });

  for (final entry in supported.entries) {
    test('${entry.key} uses ${entry.value} consistently for artwork, synopsis and trailers', () async {
      final format = entry.key;
      final type = entry.value;
      final title = 'Fixture $format';
      final season = type == 'tv' ? '/season/1' : '';
      final requests = <String>[];
      final dio = Dio(BaseOptions(baseUrl: TmdbCredential.baseUrl));
      addTearDown(() => dio.close(force: true));
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final path = options.path;
        requests.add(path);
        final responses = <String, dynamic>{
          'search/$type': {
            'total_pages': 1,
            'results': [{
              'id': 123, 'original_language': 'ja', 'genre_ids': [16],
              'adult': false,
              if (type == 'movie') ...{'title': title, 'release_date': '2022-01-01'}
              else ...{'name': title, 'first_air_date': '2022-01-01'},
            }],
          },
          '$type/123/images': {
            'backdrops': [{
              'file_path': '/backdrop.jpg', 'width': 1280, 'height': 720,
            }],
            'logos': [{
              'file_path': '/logo.png', 'width': 500, 'height': 250,
              'iso_639_1': 'es',
            }],
          },
          if (type == 'tv') 'tv/123': {
            'seasons': [{
              'season_number': 1, 'name': 'Season 1', 'air_date': '2022-01-01',
            }],
          },
          '$type/123$season/translations': {
            'translations': [{
              'iso_639_1': 'es', 'iso_3166_1': 'MX',
              'data': {'overview': 'Sinopsis de prueba.'},
            }],
          },
          '$type/123$season/videos': {
            'results': [{
              'site': 'YouTube', 'key': 'abcdefghijk', 'official': true,
              'type': 'Trailer', 'iso_639_1': 'es',
            }],
          },
        };
        expect(responses.containsKey(path), isTrue, reason: 'Unexpected endpoint: $path');
        handler.resolve(Response(requestOptions: options, statusCode: 200,
          data: responses[path]));
      }));

      final item = Featured(title: title, overview: '', meta: [], backdrop: '',
        reason: '', match: null, anilistId: 123, artworkYear: 2022,
        artworkFormat: format, artworkAliases: [title], trailerHasPrequel: false);
      final art = await HeroTmdbArtwork.resolve(titles: [title], year: 2022,
        format: format, recommendation: true, dio: dio);
      expect(art.backdrop, 'https://image.tmdb.org/t/p/w1280/backdrop.jpg');
      expect(art.logo, 'https://image.tmdb.org/t/p/w500/logo.png');
      expect(await HeroTmdbSynopsis.resolve(item, locale: 'es-MX',
        token: CancelToken(), dio: dio), 'Sinopsis de prueba.');
      final trailers = await TmdbTrailerProvider(dio: dio).candidates({
        'titles': [title], 'year': 2022, 'format': format,
        'preferredLanguage': 'es-MX', 'hasPrequel': false,
      }, recommendation: true);
      expect(trailers.single.asset.reference, 'abcdefghijk');
      expect(trailers.single.seasonConfirmed, type == 'tv');
      expect(requests, [
        'search/$type', '$type/123/images',
        'search/$type', if (type == 'tv') 'tv/123', '$type/123$season/translations',
        'search/$type', if (type == 'tv') 'tv/123', '$type/123$season/videos',
      ]);
    });
  }

  test('detail requests trailers by its bound TMDB entry and verified season', () async {
    settings.entries[SettingKey.homeTmdbArtwork] = false;
    final dio = Dio(BaseOptions(baseUrl: TmdbCredential.baseUrl));
    addTearDown(() => dio.close(force: true));
    final requests = <String>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      requests.add('${options.path} ${options.queryParameters['language']}');
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: {
        'results': [
          if (options.queryParameters['language'] == 'en-US')
            {'site': 'YouTube', 'type': 'Trailer', 'key': 'abcdefghijk', 'official': true},
        ],
      }));
    }));
    final trailers = await TmdbTrailerProvider(dio: dio).candidates({
      'tmdbBinding': (id: 123, type: 'tv'),
      'seasonNumber': 2, 'hasPrequel': true, 'preferredLanguage': 'es-MX',
    }, recommendation: false);
    expect(trailers.single.asset.reference, 'abcdefghijk');
    expect(requests, [
      'tv/123/season/2/videos es-MX', 'tv/123/season/2/videos ja-JP',
      'tv/123/season/2/videos en-US',
    ]);
  });

  test('unsupported formats and revoked permissions never request TMDB', () async {
    final dio = Dio(BaseOptions(baseUrl: TmdbCredential.baseUrl));
    addTearDown(() => dio.close(force: true));
    var requests = 0;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      requests++;
      handler.resolve(Response(requestOptions: options, statusCode: 200, data: <String, Object?>{}));
    }));

    Future<void> check(String? format) async {
      final item = Featured(title: 'Blocked fixture', overview: '', meta: [],
        backdrop: '', reason: '', match: null, anilistId: 123,
        artworkYear: 2022, artworkFormat: format);
      expect(await HeroTmdbArtwork.resolve(titles: [item.title], year: 2022,
        format: format, recommendation: true, dio: dio), HeroTmdbArtwork.empty);
      expect(await HeroTmdbSynopsis.resolve(item, locale: 'es-MX',
        token: CancelToken(), dio: dio), isNull);
      expect(await TmdbTrailerProvider(dio: dio).candidates({
        'titles': [item.title], 'year': 2022, 'format': format,
      }, recommendation: true), isEmpty);
    }

    for (final format in [null, 'OVA', 'SPECIAL', 'MUSIC']) {
      await check(format);
    }
    settings.entries[SettingKey.homeOnlineDiscovery] = false;
    await check('ONA');
    expect(requests, 0);
  });
}
