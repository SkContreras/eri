import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

Map<String, dynamic> fixture() =>
    jsonDecode(File('test/fixtures/anime_themes.json').readAsStringSync())
        as Map<String, dynamic>;

Map<String, dynamic> graph(int id, {bool partial = false}) => {
  if (partial)
    'errors': [
      {'message': 'Image unavailable'},
    ],
  'data': {
    'findAnimeByExternalSite': [
      {
        'slug': 'example',
        'resources': {
          'nodes': [
            {'site': 'ANILIST', 'external_id': id},
          ],
        },
        'images': null,
        'animethemes': [
          if (partial) null,
          for (final n in [1, 2])
            {
              'id': 500 + n,
              'slug': 'OP$n',
              'type': 'OP',
              'song': {
                'title': {'romaji': 'Track $n'},
                if (n == 2)
                  'performances': [
                    null,
                    {'artist': null},
                  ],
              },
              'animethemeentries': [
                {'id': n, 'nsfw': false, 'spoiler': false, 'videos': null},
                {
                  'id': n + 2,
                  'nsfw': false,
                  'spoiler': true,
                  'videos': {
                    'nodes': [
                      {
                        'audio': {
                          'link': 'https://a.animethemes.moe/hidden.ogg',
                        },
                      },
                    ],
                  },
                },
                {
                  'id': n + 4,
                  'nsfw': false,
                  'spoiler': false,
                  'videos': {
                    'nodes': [
                      {
                        'audio': {
                          'link': 'https://a.animethemes.moe/song$n.ogg',
                        },
                      },
                    ],
                  },
                },
              ],
            },
        ],
      },
    ],
  },
};

class _Adapter implements HttpClientAdapter {
  _Adapter(this.request);
  final Future<ResponseBody> Function(RequestOptions) request;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => request(options);
  @override
  void close({bool force = false}) {}
}

ResponseBody response(
  Object data, {
  int status = 200,
  Map<String, List<String>> headers = const {},
}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
    ...headers,
  },
);

Dio transport(Future<ResponseBody> Function(RequestOptions) request) =>
    Dio()..httpClientAdapter = _Adapter(request);

class _MemoryCache {
  final rows = <String, Map<dynamic, dynamic>>{};
  int reads = 0, writes = 0, clears = 0;
  final retentions = <Duration>[];
  Future<Map<dynamic, dynamic>?> read(String key, DateTime _) async {
    reads++;
    return rows[key];
  }

  Future<void> write(
    String key,
    Map<dynamic, dynamic> value,
    Duration retention,
    bool Function() allowed,
  ) async {
    if (!allowed()) return;
    writes++;
    retentions.add(retention);
    rows[key] = value;
  }

  Future<void> clear() async {
    clears++;
    rows.clear();
  }
}

AnimeThemesProvider _provider(
  Dio dio,
  _MemoryCache cache, {
  bool Function()? allowed,
  DateTime Function()? clock,
  TrailerProviderBackoff? backoff,
}) => AnimeThemesProvider(
  dio: dio,
  allowed: allowed ?? () => true,
  readCache: cache.read,
  writeCache: cache.write,
  clearCache: cache.clear,
  clock: clock,
  backoff: backoff,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory storage;
  setUpAll(() async {
    storage = await Directory.systemTemp.createTemp('sameeri-music-test-');
    Hive.init(storage.path);
    // Keep the shared cache queue outside the isolated simulated clocks below.
    await AnimeThemesProvider.shared.invalidate(clearDisk: false);
    JiruHubStorage.settings = await Hive.openBox<dynamic>('music_settings');
  });
  tearDownAll(() async {
    await AnimeThemesProvider.shared.invalidate();
    await Hive.close();
    await storage.delete(recursive: true);
  });

  test('slow REST starts a bounded backup before the original timeout', () {
    fakeAsync((time) {
      final requests = <RequestOptions>[];
      final rest = Completer<ResponseBody>();
      final cache = _MemoryCache();
      final service = _provider(
        transport((options) {
          requests.add(options);
          if (options.method == 'GET') return rest.future;
          return Future.delayed(
            const Duration(milliseconds: 13330),
            () => response(graph(1)),
          );
        }),
        cache,
      );
      AnimeThemesResult? result;
      service.load(1, allowNsfw: false).then((r) => result = r);
      time.elapse(const Duration(milliseconds: 2999));
      expect(requests, hasLength(1));
      time.elapse(const Duration(milliseconds: 1));
      expect(requests.map((r) => r.method), ['GET', 'POST']);
      expect(
        requests.last.receiveTimeout,
        greaterThan(const Duration(seconds: 13)),
      );
      expect(requests.last.data['variables'], {'id': 1});
      expect(result, isNull);
      time.elapse(const Duration(milliseconds: 13330));
      expect(result?.themes, hasLength(2));
      expect(requests.first.cancelToken?.isCancelled, isTrue);
      rest.complete(response({'anime': <Object?>[]}));
      time.flushMicrotasks();
      expect(cache.writes, 1);
      expect(
        service.cached(1, allowNsfw: false)?.status,
        AnimeThemesStatus.ready,
      );
    });
  });

  test('a stalled adapter cannot keep both requests alive indefinitely', () {
    fakeAsync((time) {
      final requests = <RequestOptions>[];
      final service = _provider(
        transport((r) {
          requests.add(r);
          return Completer<ResponseBody>().future;
        }),
        _MemoryCache(),
      );
      AnimeThemesResult? result;
      service.load(1, allowNsfw: false).then((r) => result = r);
      time.elapse(const Duration(seconds: 31));
      expect(result?.problem, AnimeThemesProblem.timeout);
      expect(requests, hasLength(2));
      expect(requests.every((r) => r.cancelToken!.isCancelled), isTrue);
    });
  });

  test(
    'a slow valid primary survives a failed backup and cancels on revocation',
    () {
      for (final revoke in [false, true]) {
        fakeAsync((time) {
          final requests = <RequestOptions>[];
          final cache = _MemoryCache();
          final service = _provider(
            transport((options) async {
              requests.add(options);
              if (options.method == 'POST') return response({}, status: 503);
              await Future<void>.delayed(const Duration(seconds: 4));
              return response(fixture());
            }),
            cache,
          );
          AnimeThemesResult? result;
          service.load(1, allowNsfw: false).then((r) => result = r);
          time.elapse(const Duration(seconds: 3));
          expect(requests, hasLength(2));
          if (revoke) unawaited(service.invalidate());
          time.elapse(const Duration(seconds: 1));
          expect(
            result?.status,
            revoke ? AnimeThemesStatus.disabled : AnimeThemesStatus.ready,
          );
          expect(cache.writes, revoke ? 0 : 1);
        });
      }
    },
  );

  test(
    '522 and timeout skip repeated REST waits across releases, then recover',
    () async {
      for (final timeout in [false, true]) {
        var now = DateTime.utc(2026, 12, 15);
        final methods = <String>[];
        final service = _provider(
          transport((r) async {
            methods.add(r.method);
            if (r.method == 'POST') {
              return response(graph(r.data['variables']['id'] as int));
            }
            if (methods.length > 1) return response(fixture());
            if (timeout) {
              throw DioException(
                requestOptions: r,
                type: DioExceptionType.receiveTimeout,
              );
            }
            return response(
              {},
              status: 522,
              headers: {
                'retry-after': ['120'],
              },
            );
          }),
          _MemoryCache(),
          clock: () => now,
        );
        expect((await service.load(1, allowNsfw: false)).themes, hasLength(2));
        now = now.add(Duration(seconds: timeout ? 59 : 119));
        expect(
          (await service.load(2, allowNsfw: false)).themes.first.aniListId,
          2,
        );
        expect(methods, ['GET', 'POST', 'POST']);
        now = now.add(const Duration(seconds: 1));
        expect(
          (await service.load(1, allowNsfw: false, refresh: true)).status,
          AnimeThemesStatus.ready,
        );
        expect(methods.last, 'GET');
      }
    },
  );

  test(
    '429 on either transport blocks both until the absolute deadline',
    () async {
      for (final fallback in [false, true]) {
        final start = DateTime.utc(2026, 12, 15);
        var now = start;
        int count = 0;
        final cache = _MemoryCache();
        final service = _provider(
          transport((r) async {
            count++;
            if (now.difference(start).inSeconds >= 30) {
              return response(fixture());
            }
            if (fallback && r.method == 'GET') return response({'bad': true});
            return response(
              {},
              status: 429,
              headers: {
                'retry-after': ['30'],
              },
            );
          }),
          cache,
          clock: () => now,
          backoff: TrailerProviderBackoff(clock: () => now),
        );
        for (final second in [0, 1, 29]) {
          now = start.add(Duration(seconds: second));
          final result = await service.load(1, allowNsfw: false, refresh: true);
          expect(result.problem, AnimeThemesProblem.rateLimited);
          expect(result.retryAt?.difference(now).inSeconds, 30 - second);
          expect(count, fallback ? 2 : 1);
          expect(cache.writes, 0);
        }
        now = start.add(const Duration(seconds: 30));
        expect(
          (await service.load(1, allowNsfw: false)).status,
          AnimeThemesStatus.ready,
        );
        expect(count, fallback ? 3 : 2);
      }
    },
  );

  test(
    'partial GraphQL data recovers invalid REST and picks safe playable versions',
    () async {
      final missingId = fixture();
      (missingId['anime'][0] as Map<Object?, Object?>).remove('resources');
      for (final bad in [
        {'message': 'outage'},
        missingId,
        graph(5),
      ]) {
        final methods = <String>[];
        final service = _provider(
          transport((r) async {
            methods.add(r.method);
            return response(r.method == 'GET' ? bad : graph(1, partial: true));
          }),
          _MemoryCache(),
        );
        final result = await service.load(1, allowNsfw: false);
        expect(methods, ['GET', 'POST']);
        expect(result.status, AnimeThemesStatus.ready);
        expect(result.themes.map((t) => t.entryId), [5, 6]);
        expect(
          result.themes.every((t) => t.playable && t.artists.isEmpty),
          isTrue,
        );
        expect(
          result.themes.first.audioUrl,
          'https://a.animethemes.moe/song1.ogg',
        );
      }
    },
  );

  test(
    'mixed GraphQL errors never validate an empty or unrelated release',
    () async {
      for (final bad in [
        graph(5, partial: true),
        {
          'errors': [
            {'message': 'failed'},
          ],
          'data': {'findAnimeByExternalSite': <Object?>[]},
        },
        {
          'errors': [
            {'message': 'failed'},
          ],
        },
      ]) {
        final disk = _MemoryCache();
        final service = _provider(transport((r) async => response(bad)), disk);
        final result = await service.load(1, allowNsfw: false);
        expect(result.problem, AnimeThemesProblem.invalidResponse);
        expect(disk.writes, 0);
      }
    },
  );

  test(
    'missing safety flags and filtered sets stay retryable after 23 hours',
    () async {
      for (final missing in [false, true]) {
        final data = fixture();
        for (final theme in data['anime'][0]['animethemes'] as List<dynamic>) {
          for (final row in theme['animethemeentries'] as List<dynamic>) {
            if (missing) {
              (row as Map<Object?, Object?>).remove('spoiler');
            } else {
              row['spoiler'] = true;
            }
          }
        }
        var requests = 0;
        var now = DateTime.utc(2026, 12, 15);
        final disk = _MemoryCache();
        final service = _provider(
          transport((_) async {
            requests++;
            return response(data);
          }),
          disk,
          clock: () => now,
        );
        for (final hour in [0, 23]) {
          now = now.add(Duration(hours: hour));
          final result = await service.load(1, allowNsfw: false);
          expect(
            result.problem,
            missing
                ? AnimeThemesProblem.invalidResponse
                : AnimeThemesProblem.filtered,
          );
          expect(result.fromCache, isFalse);
          expect(disk.writes, 0);
          expect(service.cached(1, allowNsfw: false), isNull);
        }
        expect(requests, missing ? 4 : 2);
      }
    },
  );

  test('unconfirmed old negatives are ignored across a restart', () async {
    final disk = _MemoryCache();
    final key = AnimeThemesProvider.cacheKey(1, allowNsfw: false);
    disk.rows[key] = {
      'at': DateTime.now().millisecondsSinceEpoch,
      'data': {
        'version': 1,
        'aniListId': 1,
        'allowNsfw': false,
        'themes': <Object?>[],
      },
    };
    final service = _provider(
      transport((_) async => response(fixture())),
      disk,
    );
    expect(
      (await service.load(1, allowNsfw: false)).status,
      AnimeThemesStatus.ready,
    );
    expect(disk.writes, 1);
  });

  test(
    'connection, timeout, format and service errors have distinct causes',
    () async {
      for (final pair in {
        DioExceptionType.connectionError: AnimeThemesProblem.network,
        DioExceptionType.receiveTimeout: AnimeThemesProblem.timeout,
        DioExceptionType.badResponse: AnimeThemesProblem.service,
        DioExceptionType.unknown: AnimeThemesProblem.invalidResponse,
      }.entries) {
        final disk = _MemoryCache();
        final service = _provider(
          transport((r) async {
            if (pair.key == DioExceptionType.badResponse) {
              return response({}, status: 503);
            }
            if (pair.key == DioExceptionType.unknown) {
              return response({'invalid': true});
            }
            throw DioException(requestOptions: r, type: pair.key);
          }),
          disk,
        );
        expect((await service.load(1, allowNsfw: false)).problem, pair.value);
        expect(disk.writes, 0);
      }
    },
  );

  test(
    'disk failures are visible on fresh results and subsequent memory hits',
    () async {
      for (final full in [false, true]) {
        var writes = 0;
        final disk = _MemoryCache();
        final service = AnimeThemesProvider(
          dio: transport((_) async => response(fixture())),
          allowed: () => true,
          readCache: disk.read,
          writeCache: (key, value, retention, allowed) async {
            if (++writes > 1) return disk.write(key, value, retention, allowed);
            if (!full) throw StateError('closed');
            throw FileSystemException(
              'write',
              '',
              OSError('full', Platform.isWindows ? 112 : 28),
            );
          },
        );
        final result = await service.load(1, allowNsfw: false);
        expect(result.status, AnimeThemesStatus.ready);
        expect(result.themes.first.playable, isTrue);
        expect(
          result.cacheIssue,
          full ? AnimeThemesCacheIssue.full : AnimeThemesCacheIssue.unavailable,
        );
        final inMemory = await service.load(1, allowNsfw: false);
        expect(inMemory.fromCache, isTrue);
        expect(inMemory.cacheIssue, result.cacheIssue);
        expect(disk.rows, isEmpty);
        final saved = await service.load(1, allowNsfw: false, refresh: true);
        expect(saved.cacheIssue, isNull);
        expect(disk.rows, hasLength(1));
      }
    },
  );

  test(
    'Hive ENOSPC keeps a playable result with a disk-full notice',
    () async {
      final volume = Directory(Platform.environment['ERI_TEST_FULL_VOLUME']!);
      final folder = await volume.createTemp('eri-hive-');
      addTearDown(() => folder.delete(recursive: true));
      final box = await Hive.openLazyBox<dynamic>(
        'themes_full',
        path: folder.path,
      );
      addTearDown(box.close);
      final disk = DiscoveryResponseCache(box);
      final service = AnimeThemesProvider(
        dio: transport((_) async => response(fixture())),
        allowed: () => true,
        readCache: disk.read,
        writeCache: (key, value, retention, allowed) async {
          await disk.put(key, value, retention, allowed: allowed);
        },
      );
      final result = await service.load(1, allowNsfw: false);
      expect(result.status, AnimeThemesStatus.ready);
      expect(result.themes.first.playable, isTrue);
      expect(result.cacheIssue, AnimeThemesCacheIssue.full);
      expect(box.isEmpty, isTrue);
    },
    skip:
        !Platform.isLinux ||
        Platform.environment['ERI_TEST_FULL_VOLUME'] == null,
  );

  test('music load counts for repeated and concurrent detail visits', () async {
    final disk = _MemoryCache();
    var requests = 0;
    final dio = transport((_) async {
      requests++;
      return response(fixture());
    });
    // Seed the lazy cache once. Recreate the provider to model a new session.
    await _provider(dio, disk).load(1, allowNsfw: false);
    final reopened = _provider(dio, disk);
    disk.reads = 0;
    requests = 0;
    for (var i = 0; i < 12; i++) {
      final result = await reopened.load(1, allowNsfw: false, cancelToken: CancelToken());
      expect(result.status, AnimeThemesStatus.ready);
      expect(result.fromCache, isTrue);
    }
    expect(requests, 0);
    final cold = _MemoryCache();
    final concurrent = _provider(dio, cold);
    final results = await Future.wait([
      for (var i = 0; i < 4; i++)
        concurrent.load(1, allowNsfw: false, cancelToken: CancelToken()),
    ]);
    expect(results.every((r) => r.status == AnimeThemesStatus.ready), isTrue);
    print('ERI_MUSIC visits=12 diskReads=${disk.reads} parallel=4 '
        'coldReads=${cold.reads} http=$requests writes=${cold.writes}');
    expect(disk.reads, 1);
    expect(cold.reads, 1);
    expect(requests, 1);
    expect(cold.writes, 1);
  });

  test('leaving one detail does not cancel another waiting for the same release', () async {
    final arrived = Completer<void>();
    final responseGate = Completer<ResponseBody>();
    final disk = _MemoryCache();
    var requests = 0;
    final provider = _provider(transport((_) {
      requests++;
      if (!arrived.isCompleted) arrived.complete();
      return responseGate.future;
    }), disk);
    final first = CancelToken();
    final a = provider.load(1, allowNsfw: false, cancelToken: first);
    await arrived.future;
    final b = provider.load(1, allowNsfw: false, cancelToken: CancelToken());
    first.cancel('left');
    expect((await a).status, AnimeThemesStatus.disabled);
    responseGate.complete(response(fixture()));
    final result = await b;
    expect(result.status, AnimeThemesStatus.ready);
    expect(requests, 1);
    expect(disk.writes, 1);
    expect(provider.cached(1, allowNsfw: false)?.themes, same(result.themes));
    expect(provider.cached(1, allowNsfw: true), isNull);
    await provider.invalidate(clearDisk: false);
    expect(provider.cached(1, allowNsfw: false), isNull);
  });

  test('reopening a cancelled request immediately starts fresh work', () async {
    final disk = _MemoryCache();
    final arrived = Completer<void>();
    final delayed = Completer<ResponseBody>();
    var requests = 0;
    final service = _provider(transport((_) async {
      if (++requests == 1) {
        arrived.complete();
        return delayed.future;
      }
      return response(fixture());
    }), disk);
    final token = CancelToken();
    final first = service.load(1, allowNsfw: false, cancelToken: token);
    await arrived.future;
    token.cancel();
    final next = service.load(1, allowNsfw: false);
    delayed.complete(response({'anime': <Object?>[]}));
    expect((await first).status, AnimeThemesStatus.disabled);
    expect((await next).status, AnimeThemesStatus.ready);
    expect(requests, 2);
    expect(disk.writes, 1);
  });

  test('promoting a disk hit does not extend its expiration or mask refresh', () async {
    var now = DateTime.utc(2026, 12, 1);
    var requests = 0;
    final disk = _MemoryCache();
    final dio = transport((_) async {
      requests++;
      return response(fixture());
    });
    await _provider(dio, disk, clock: () => now).load(1, allowNsfw: false);
    now = now.add(const Duration(days: 6));
    final service = _provider(dio, disk, clock: () => now);
    final hit = await service.load(1, allowNsfw: false);
    expect(service.cached(1, allowNsfw: false)?.themes, same(hit.themes));
    now = now.add(const Duration(days: 1));
    expect(service.cached(1, allowNsfw: false), isNull);
    await service.load(1, allowNsfw: false);
    await service.load(1, allowNsfw: false, refresh: true);
    expect(requests, 3);
  });

  test(
    'JSON fixture selects first safe entry and prefers OGG among its videos',
    () {
      final themes = AnimeThemesProvider.parseResponse(
        fixture(),
        aniListId: 1,
        allowNsfw: false,
      );
      expect(themes.map((theme) => theme.slug), ['OP1', 'OP2']);
      expect(themes.first.aniListId, 1);
      expect(themes.first.title, 'A Song & Its Echo');
      expect(themes.first.artists, ['First Artist', 'Second Artist']);
      expect(themes.first.episodes, '2-12');
      expect(
        themes.first.audioUrl,
        'https://a.animethemes.moe/Example-OP1.ogg',
      );
      expect(
        themes.first.videoUrl,
        'https://v.animethemes.moe/Example-OP1-NCBD1080.webm',
      );
      expect(themes.first.nsfw, false);
      expect(themes.first.spoiler, false);
      expect(themes.last.playable, false);
      expect(
        themes.last.pageUrl,
        'https://animethemes.moe/anime/example_series/OP2',
      );
      expect(themes.last.videoUrl, isNotNull);
      expect(() => themes.add(themes.first), throwsUnsupportedError);
    },
  );

  test('cover fallback is validated and survives favorite storage', () {
    final payload = fixture();
    final anime =
        (payload['anime'] as List<dynamic>).first as Map<String, dynamic>;
    const cover =
        'https://pub-92474f7785774e91a790e086dfa6b2ef.r2.dev/anime/small-cover/song.avif';
    anime['title'] = {'romaji': 'Example Series'};
    anime['year'] = 2024;
    anime['images'] = [
      {'facet': 'BANNER', 'link': 'https://animethemes.moe.example/banner.jpg'},
      {'facet': 'SMALL_COVER', 'link': cover},
    ];
    final theme = AnimeThemesProvider.parseResponse(
      payload,
      aniListId: 1,
      allowNsfw: false,
    ).first;
    expect(theme.displayAnimeTitle, 'Example Series');
    expect(theme.animeYear, 2024);
    final restored = AnimeTheme.fromJson(theme.toJson(), allowNsfw: false);
    expect(restored?.animeTitle, theme.animeTitle);
    expect(restored?.animeYear, 2024);
    expect(theme.artworkUrl, cover);
    expect(
      AnimeTheme.fromJson(theme.toJson(), allowNsfw: false)?.artworkUrl,
      cover,
    );
    final oldFavorite = theme.toJson()..remove('artworkUrl');
    expect(
      AnimeTheme.fromJson(oldFavorite, allowNsfw: false)?.videoUrl,
      theme.videoUrl,
    );
  });

  test('NSFW opt-in changes eligible version but never allows a spoiler', () {
    final themes = AnimeThemesProvider.parseResponse(
      fixture(),
      aniListId: 1,
      allowNsfw: true,
    );
    expect(themes.length, 2);
    expect(themes.first.nsfw, true);
    expect(
      themes.first.audioUrl,
      'https://a.animethemes.moe/Example-OP1-NSFW.ogg',
    );
    expect(themes.any((theme) => theme.spoiler), false);
  });

  test(
    'media URLs reject lookalikes, credentials, ports and unsafe schemes',
    () {
      for (final value in [
        'http://a.animethemes.moe/song.ogg',
        'https://animethemes.moe.evil.example/song.ogg',
        'https://fakeanimethemes.moe/song.ogg',
        'https://user@a.animethemes.moe/song.ogg',
        'https://a.animethemes.moe:444/song.ogg',
        'file:///song.ogg',
        'data:audio/ogg;base64,a',
        'https://a.animethemes.moe/song.ogg#fragment',
        ' https://a.animethemes.moe/song.ogg',
        'https://a.animethemes.moe\\@evil.example/song.ogg',
      ]) {
        expect(AnimeTheme.trustedMediaUri(value), isNull, reason: value);
      }
      expect(
        AnimeTheme.trustedMediaUri('https://a.animethemes.moe/song.ogg'),
        isNotNull,
      );
      final payload = fixture();
      final entry =
          payload['anime'][0]['animethemes'][0]['animethemeentries'][2];
      entry['videos'] = [
        {
          'link': 'https://evil.example/video.webm',
          'audio': {'link': 'https://evil.example/audio.ogg'},
        },
      ];
      final parsed = AnimeThemesProvider.parseResponse(
        payload,
        aniListId: 1,
        allowNsfw: false,
      ).first;
      expect(parsed.playable, false);
      expect(parsed.videoUrl, isNull);
      expect(parsed.pageUrl, startsWith('https://animethemes.moe/'));
    },
  );

  test(
    'browser searches escape title/artist and only accept direct known resources',
    () {
      const theme = AnimeTheme(
        id: '1',
        aniListId: 1,
        slug: 'OP1',
        title: 'Title / & ?',
        artists: ['Artist + one'],
        youtubeResourceUrl:
            'https://youtube.com.evil.example/watch?v=12345678901',
        spotifyResourceUrl: 'javascript:alert(1)',
      );
      expect(
        Uri.parse(theme.youtubeUrl).queryParameters['search_query'],
        'Title / & ? Artist + one',
      );
      expect(
        Uri.decodeComponent(Uri.parse(theme.spotifyUrl).pathSegments.last),
        'Title / & ? Artist + one',
      );
      const direct = AnimeTheme(
        id: '1',
        aniListId: 1,
        slug: 'OP1',
        title: 'Title',
        youtubeResourceUrl: 'https://www.youtube.com/watch?v=abcdefghijk',
        spotifyResourceUrl: 'https://open.spotify.com/track/ABC123',
      );
      expect(direct.youtubeUrl, direct.youtubeResourceUrl);
      expect(direct.spotifyUrl, direct.spotifyResourceUrl);
      expect(
        AnimeTheme.youtubeUri('https://youtube.com/redirect?q=evil'),
        isNull,
      );
    },
  );

  test(
    'mismatched release or malformed relationships are errors, not empty',
    () {
      expect(
        () => AnimeThemesProvider.parseResponse(
          fixture(),
          aniListId: 2,
          allowNsfw: false,
        ),
        throwsFormatException,
      );
      expect(
        () => AnimeThemesProvider.parseResponse(
          {'message': 'outage'},
          aniListId: 1,
          allowNsfw: false,
        ),
        throwsFormatException,
      );
      final data = fixture();
      data['anime'][0]['animethemes'] = null;
      expect(
        () => AnimeThemesProvider.parseResponse(
          data,
          aniListId: 1,
          allowNsfw: false,
        ),
        throwsFormatException,
      );
      expect(
        AnimeThemesProvider.parseResponse(
          {'anime': <Object?>[]},
          aniListId: 1,
          allowNsfw: false,
        ),
        isEmpty,
      );
    },
  );

  test('disabled provider never reads metadata or makes a request', () async {
    var requests = 0;
    final cache = _MemoryCache();
    final service = _provider(
      transport((_) async {
        requests++;
        return response(fixture());
      }),
      cache,
      allowed: () => false,
    );
    expect(
      (await service.load(1, allowNsfw: false)).status,
      AnimeThemesStatus.disabled,
    );
    expect(requests, 0);
    expect(cache.reads, 0);
  });

  test(
    'request is per AniList release, uses supported includes and refuses redirects',
    () async {
      late RequestOptions request;
      final service = _provider(
        transport((options) async {
          request = options;
          return response(fixture());
        }),
        _MemoryCache(),
      );
      final result = await service.load(1, allowNsfw: false);
      expect(result.status, AnimeThemesStatus.ready);
      expect(request.uri.origin, 'https://api.animethemes.moe');
      expect(request.queryParameters['filter[external_id]'], 1);
      expect(request.queryParameters['filter[site]'], 'AniList');
      expect(request.queryParameters['include'], AnimeThemesProvider.includes);
      expect(request.followRedirects, false);
      expect(request.maxRedirects, 0);
    },
  );

  test(
    'positive and negative cache TTLs are distinct and errors are retryable',
    () async {
      var now = DateTime.utc(2026, 12, 11);
      var requests = 0;
      final cache = _MemoryCache();
      final service = _provider(
        transport((_) async {
          requests++;
          return requests <= 2
              ? response(fixture())
              : response({'anime': <Object?>[]});
        }),
        cache,
        clock: () => now,
      );
      await service.load(1, allowNsfw: false);
      now = now.add(const Duration(days: 6, hours: 23));
      expect((await service.load(1, allowNsfw: false)).fromCache, true);
      expect(requests, 1);
      now = now.add(const Duration(hours: 1));
      expect((await service.load(1, allowNsfw: false)).fromCache, false);
      expect(requests, 2);
      now = now.add(const Duration(days: 7));
      expect(
        (await service.load(1, allowNsfw: false)).status,
        AnimeThemesStatus.empty,
      );
      now = now.add(const Duration(hours: 23));
      expect((await service.load(1, allowNsfw: false)).fromCache, true);
      now = now.add(const Duration(hours: 1));
      expect((await service.load(1, allowNsfw: false)).fromCache, false);
      expect(requests, 4);
      expect(cache.retentions, [
        const Duration(days: 7),
        const Duration(days: 7),
        const Duration(hours: 24),
        const Duration(hours: 24),
      ]);

      var failures = 0;
      final failedCache = _MemoryCache();
      final failing = _provider(
        transport((_) async {
          failures++;
          return response({'error': 'unavailable'}, status: 503);
        }),
        failedCache,
      );
      expect(
        (await failing.load(1, allowNsfw: false)).status,
        AnimeThemesStatus.unavailable,
      );
      await failing.load(1, allowNsfw: false);
      expect(
        failures,
        3,
        reason: 'Retry goes directly to GraphQL while REST is unavailable.',
      );
      expect(failedCache.writes, 0);
    },
  );

  test(
    'uses the GraphQL catalog for the same AniList ID when REST is down',
    () async {
      final requests = <RequestOptions>[];
      final service = _provider(
        transport((options) async {
          requests.add(options);
          if (options.method == 'GET')
            return response({'error': 'unavailable'}, status: 503);
          return response({
            'data': {
              'findAnimeByExternalSite': [
                {
                  'slug': 'chuunibyou_demo_koi_ga_shitai',
                  'resources': {
                    'nodes': [
                      {'site': 'ANILIST', 'external_id': 14741},
                    ],
                  },
                  'animethemes': [
                    {
                      'id': 93,
                      'slug': 'OP1',
                      'type': 'OP',
                      'song': {
                        'title': {'romaji': 'Sparkling Daydream'},
                        'performances': [
                          {
                            'artist': {
                              'name': {'main': 'ZAQ'},
                            },
                          },
                        ],
                        'resources': {'nodes': <Object?>[]},
                      },
                      'animethemeentries': [
                        {
                          'nsfw': false,
                          'spoiler': false,
                          'episodes': '1-12',
                          'videos': {
                            'nodes': [
                              {
                                'link':
                                    'https://v.animethemes.moe/Chuunibyou-OP1.webm',
                                'audio': {
                                  'link':
                                      'https://a.animethemes.moe/Chuunibyou-OP1.ogg',
                                },
                              },
                            ],
                          },
                        },
                      ],
                    },
                  ],
                },
              ],
            },
          });
        }),
        _MemoryCache(),
      );
      final result = await service.load(14741, allowNsfw: false);
      expect(requests.map((request) => request.method), ['GET', 'POST']);
      expect(requests.last.data['variables'], {'id': 14741});
      expect(requests.last.uri.host, 'graphql.animethemes.moe');
      expect(result.status, AnimeThemesStatus.ready);
      expect(result.themes.single.title, 'Sparkling Daydream');
      expect(
        result.themes.single.audioUrl,
        'https://a.animethemes.moe/Chuunibyou-OP1.ogg',
      );
    },
  );

  test(
    'NSFW cache partitions and cached payloads retain playback validation',
    () async {
      var requests = 0;
      final cache = _MemoryCache();
      final dio = transport((_) async {
        requests++;
        return response(fixture());
      });
      final service = _provider(dio, cache);
      final adult = await service.load(1, allowNsfw: true);
      final safe = await service.load(1, allowNsfw: false);
      expect(requests, 2);
      expect(adult.themes.first.nsfw, true);
      expect(safe.themes.first.nsfw, false);
      final raw =
          cache.rows[AnimeThemesProvider.cacheKey(1, allowNsfw: false)]!;
      (raw['data']['themes'][0] as Map<dynamic, dynamic>)['audioUrl'] =
          'https://evil.example/audio.ogg';
      final reloaded = await _provider(dio, cache).load(1, allowNsfw: false);
      expect(reloaded.fromCache, true);
      expect(reloaded.themes.first.audioUrl, isNull);
      expect(requests, 2);
    },
  );

  test(
    'backoff respects 429 Retry-After without caching an empty result',
    () async {
      var now = DateTime.utc(2026, 12, 11);
      var requests = 0;
      final cache = _MemoryCache();
      final service = _provider(
        transport((_) async {
          requests++;
          return requests == 1
              ? response(
                  {},
                  status: 429,
                  headers: {
                    'retry-after': ['10'],
                  },
                )
              : response(fixture());
        }),
        cache,
        clock: () => now,
        backoff: TrailerProviderBackoff(clock: () => now),
      );
      expect(
        (await service.load(1, allowNsfw: false)).status,
        AnimeThemesStatus.unavailable,
      );
      await service.load(1, allowNsfw: false);
      expect(requests, 1);
      expect(cache.writes, 0);
      now = now.add(const Duration(seconds: 11));
      expect(
        (await service.load(1, allowNsfw: false)).status,
        AnimeThemesStatus.ready,
      );
      expect(requests, 2);
    },
  );

  test(
    'caller cancellation and permission revocation discard pending responses',
    () async {
      final arrived = Completer<void>(), release = Completer<ResponseBody>();
      final cache = _MemoryCache();
      final service = _provider(
        transport((_) {
          arrived.complete();
          return release.future;
        }),
        cache,
      );
      final token = CancelToken();
      final work = service.load(1, allowNsfw: false, cancelToken: token);
      await arrived.future;
      token.cancel('Changed season');
      release.complete(response(fixture()));
      expect((await work).status, AnimeThemesStatus.disabled);
      expect(cache.writes, 0);
    },
  );

  test(
    'revocation serializes purge after pending write and blocks old off/on work',
    () async {
      var allowed = true, requests = 0;
      final cache = _MemoryCache();
      final writing = Completer<void>(), finishWrite = Completer<void>();
      final service = AnimeThemesProvider(
        dio: transport((_) async {
          requests++;
          return response(fixture());
        }),
        allowed: () => allowed,
        readCache: cache.read,
        clearCache: cache.clear,
        writeCache: (key, value, ttl, active) async {
          if (!writing.isCompleted) {
            writing.complete();
            await finishWrite.future;
          }
          // Deliberately emulate a storage backend whose write already began.
          cache.rows[key] = value;
        },
      );
      final old = service.load(1, allowNsfw: false);
      await writing.future;
      allowed = false;
      final revoked = service.invalidate();
      allowed = true;
      final fresh = service.load(1, allowNsfw: false);
      finishWrite.complete();
      expect((await old).status, AnimeThemesStatus.disabled);
      await revoked;
      expect((await fresh).status, AnimeThemesStatus.ready);
      expect(requests, 2);
      expect(cache.clears, 1);
    },
  );

  test(
    'disk cache can reopen without loading metadata before a request',
    () async {
      var requests = 0;
      const name = 'music_reopen';
      var box = await Hive.openLazyBox<dynamic>(name);
      var disk = DiscoveryResponseCache(box);
      final now = DateTime.now();
      AnimeThemesProvider create() => AnimeThemesProvider(
        dio: transport((_) async {
          requests++;
          return response(fixture());
        }),
        allowed: () => true,
        clock: () => now,
        readCache: (key, at) => disk.read(key, at),
        writeCache: (key, value, ttl, active) async {
          await disk.put(key, value, ttl, allowed: active);
        },
        clearCache: () => disk.clearScope(false),
      );
      await create().load(1, allowNsfw: false);
      await box.close();
      box = await Hive.openLazyBox<dynamic>(name);
      disk = DiscoveryResponseCache(box);
      final restored = await create().load(1, allowNsfw: false);
      expect(restored.status, AnimeThemesStatus.ready);
      expect(restored.fromCache, true);
      expect(restored.themes.first.artists, ['First Artist', 'Second Artist']);
      expect(requests, 1);
      await box.close();
    },
  );

  test(
    'global consent invalidates immediately and purges only music metadata',
    () async {
      await JiruHubStorage.setSetting(SettingKey.animeThemesEnabled, false);
      expect(AnimeThemesProvider.enabled, false);
      final epoch = AnimeThemesProvider.permissionEpoch;
      final enabled = AnimeThemesProvider.setEnabled(true);
      expect(AnimeThemesProvider.enabled, true);
      expect(AnimeThemesProvider.permissionEpoch, greaterThan(epoch));
      await enabled;
      final revoked = AnimeThemesProvider.setEnabled(false);
      expect(AnimeThemesProvider.enabled, false);
      await revoked;
      expect(Hive.lazyBox<dynamic>('anime_themes_v1').isEmpty, true);
    },
  );

  test(
    'permission notifier observes API off/on before either Future completes',
    () async {
      await AnimeThemesProvider.setEnabled(true);
      final observations = <({int epoch, bool enabled})>[];
      void changed() => observations.add((
        epoch: AnimeThemesProvider.permissionEpoch,
        enabled: AnimeThemesProvider.enabled,
      ));
      AnimeThemesProvider.permissionChanges.addListener(changed);
      try {
        final off = AnimeThemesProvider.setEnabled(false);
        expect(observations.last.enabled, false);
        final offEpoch = observations.last.epoch;
        final on = AnimeThemesProvider.setEnabled(true);
        expect(observations.last.enabled, true);
        expect(observations.last.epoch, greaterThan(offEpoch));
        await Future.wait([off, on]);
      } finally {
        AnimeThemesProvider.permissionChanges.removeListener(changed);
      }
    },
  );

  test(
    'raw off/on uses each event and purges cache; unrelated writes do nothing',
    () async {
      await AnimeThemesProvider.setEnabled(true);
      final box = await Hive.openLazyBox<dynamic>('anime_themes_v1');
      final disk = DiscoveryResponseCache(box);
      final key = AnimeThemesProvider.cacheKey(1, allowNsfw: false);
      await disk.put(key, {
        'at': DateTime.now().millisecondsSinceEpoch,
        'data': {'fixture': true},
      }, const Duration(days: 7));
      final epoch = AnimeThemesProvider.permissionEpoch;
      await JiruHubStorage.settings.put('unrelated-music-test', true);
      await Future<void>.delayed(Duration.zero);
      expect(AnimeThemesProvider.permissionEpoch, epoch);
      final deleted = box.watch().firstWhere((event) => event.deleted);
      final off = JiruHubStorage.settings.put(
        SettingKey.animeThemesEnabled,
        false,
      );
      final on = JiruHubStorage.settings.put(
        SettingKey.animeThemesEnabled,
        true,
      );
      // Both raw writes already changed the in-memory value, before watch runs.
      expect(JiruHubStorage.getSetting(SettingKey.animeThemesEnabled), true);
      await Future.wait([off, on]);
      await deleted.timeout(const Duration(seconds: 2));
      expect(
        AnimeThemesProvider.permissionEpoch,
        greaterThanOrEqualTo(epoch + 2),
      );
      expect(box.isEmpty, true);
      expect(AnimeThemesProvider.enabled, true);
    },
  );

  test(
    'raw consent and NSFW changes invalidate in-flight globally permitted work',
    () async {
      await AnimeThemesProvider.setEnabled(true);
      for (final key in [
        SettingKey.animeThemesEnabled,
        SettingKey.enableNSFW,
      ]) {
        await JiruHubStorage.settings.put(key, true);
        await Future<void>.delayed(Duration.zero);
        final arrived = Completer<void>(), release = Completer<ResponseBody>();
        final cache = _MemoryCache();
        final service = AnimeThemesProvider(
          dio: transport((_) {
            arrived.complete();
            return release.future;
          }),
          readCache: cache.read,
          writeCache: cache.write,
          clearCache: cache.clear,
        );
        final work = service.load(1, allowNsfw: true);
        await arrived.future;
        final off = JiruHubStorage.settings.put(key, false);
        final on = JiruHubStorage.settings.put(key, true);
        await Future.wait([off, on]);
        await Future<void>.delayed(Duration.zero);
        release.complete(response(fixture()));
        expect((await work).status, AnimeThemesStatus.disabled, reason: key);
        expect(cache.writes, 0, reason: key);
      }
    },
  );

  test(
    'deleting a raw consent key revokes and purges previously cached music',
    () async {
      await AnimeThemesProvider.setEnabled(true);
      final box = await Hive.openLazyBox<dynamic>('anime_themes_v1');
      final disk = DiscoveryResponseCache(box);
      await disk.put(AnimeThemesProvider.cacheKey(1, allowNsfw: false), {
        'at': DateTime.now().millisecondsSinceEpoch,
        'data': {'fixture': true},
      }, const Duration(days: 7));
      final deleted = box.watch().firstWhere((event) => event.deleted);
      final epoch = AnimeThemesProvider.permissionEpoch;
      await JiruHubStorage.settings.delete(SettingKey.animeThemesEnabled);
      await deleted.timeout(const Duration(seconds: 2));
      expect(AnimeThemesProvider.enabled, false);
      expect(AnimeThemesProvider.permissionEpoch, greaterThan(epoch));
      expect(box.isEmpty, true);
    },
  );
}
