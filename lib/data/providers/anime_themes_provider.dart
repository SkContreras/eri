import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

enum AnimeThemesStatus { ready, empty, disabled, unavailable }

class AnimeThemesResult {
  const AnimeThemesResult({
    required this.aniListId,
    required this.status,
    this.themes = const [],
    this.fromCache = false,
  });

  final int aniListId;
  final AnimeThemesStatus status;
  final List<AnimeTheme> themes;
  final bool fromCache;
}

typedef AnimeThemesCacheRead =
    Future<Map<Object?, Object?>?> Function(String key, DateTime now);
typedef AnimeThemesCacheWrite =
    Future<void> Function(
      String key,
      Map<String, Object?> value,
      Duration retention,
      bool Function() allowed,
    );

// Each route owns its cancellation token. The shared request can stop only
// after all callers have left, or immediately when permission is revoked.
class _ThemeRequest {
  final token = CancelToken();
  final listeners = <CancelToken?>[];
  bool refresh = false;
  late final Future<AnimeThemesResult> result;

  bool get active => !token.isCancelled &&
      listeners.any((listener) => listener?.isCancelled != true);
}

/// Opt-in, per-release metadata. Selecting a season makes one request for that
/// AniList ID; no speculative bulk lookup of the viewer's other seasons occurs.
class AnimeThemesProvider {
  AnimeThemesProvider({
    Dio? dio,
    bool Function()? allowed,
    AnimeThemesCacheRead? readCache,
    AnimeThemesCacheWrite? writeCache,
    Future<void> Function()? clearCache,
    DateTime Function()? clock,
    TrailerProviderBackoff? backoff,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 5),
               receiveTimeout: const Duration(seconds: 10),
             ),
           ),
       _allowed = allowed ?? (() => enabled),
       _usesGlobalPermission = allowed == null,
       _readCache = readCache ?? _readDisk,
       _writeCache = writeCache ?? _writeDisk,
       _clearCache = clearCache ?? _clearDisk,
       _clock = clock ?? DateTime.now,
       _backoff = backoff ?? TrailerProviderBackoff.shared;

  static final shared = AnimeThemesProvider();
  static const positiveTtl = Duration(days: 7);
  static const negativeTtl = Duration(hours: 24);
  static const endpoint = 'https://api.animethemes.moe/anime';
  static const graphqlEndpoint = 'https://graphql.animethemes.moe/';
  static const includes =
      'resources,images,animethemes.song.artists,'
      'animethemes.animethemeentries.videos.audio';
  static Future<DiscoveryResponseCache>? _disk;
  static bool? _permissionOverride;
  static int _permissionRevision = 0;
  static final _permissionChanges = ValueNotifier<int>(0);
  static Box<dynamic>? _watchedSettings;
  static StreamSubscription<BoxEvent>? _settingsWatcher;
  static bool _lastRawPermission = false, _lastRawNsfw = false;

  static ValueListenable<int> get permissionChanges {
    _watchSettings();
    return _permissionChanges;
  }

  static bool get enabled {
    _watchSettings();
    final override = _permissionOverride;
    if (override != null) return override;
    try {
      return JiruHubStorage.getSetting(SettingKey.animeThemesEnabled) == true;
    } catch (_) {
      return false;
    }
  }

  static int get permissionEpoch {
    _watchSettings();
    return shared._epoch;
  }

  static void _watchSettings() {
    try {
      final box = JiruHubStorage.settings;
      if (!box.isOpen || identical(box, _watchedSettings)) return;
      unawaited(_settingsWatcher?.cancel());
      _watchedSettings = box;
      _lastRawPermission = box.get(SettingKey.animeThemesEnabled) == true;
      _lastRawNsfw = box.get(SettingKey.enableNSFW) == true;
      _settingsWatcher = box.watch().listen(
        (event) {
          if (!identical(box, _watchedSettings)) return;
          if (event.key == SettingKey.animeThemesEnabled) {
            final next = !event.deleted && event.value == true;
            if (next == _lastRawPermission && !event.deleted) return;
            _lastRawPermission = next;
            // Read the event, not just box.get(): a raw false/true pair may
            // already have its final true value by the time this listener runs.
            unawaited(shared.invalidate(clearDisk: !next));
          } else if (event.key == SettingKey.enableNSFW) {
            final next = !event.deleted && event.value == true;
            if (next == _lastRawNsfw && !event.deleted) return;
            _lastRawNsfw = next;
            // The metadata keys are partitioned by this policy; invalidate
            // pending work and active queues without discarding both caches.
            unawaited(shared.invalidate(clearDisk: false));
          }
        },
        onDone: () {
          if (!identical(box, _watchedSettings)) return;
          _settingsWatcher = null;
          _watchedSettings = null;
          unawaited(shared.invalidate(clearDisk: false));
        },
      );
    } catch (_) {
      // Startup/tests may not have opened storage yet. The permission getter
      // fails closed and the next access retries attaching the watcher.
    }
  }

  /// Invalidates synchronously, before the setting write or cache cleanup can
  /// yield. A quick disable/enable never authorizes work from the old lease.
  static Future<void> setEnabled(bool value) async {
    _watchSettings();
    final revision = ++_permissionRevision;
    // An enabled override must not mask a later raw revocation while the disk
    // write settles. Hive updates its in-memory value before its Future yields.
    _permissionOverride = value ? null : false;
    final saving = JiruHubStorage.setSetting(
      SettingKey.animeThemesEnabled,
      value,
    );
    _lastRawPermission = value;
    final cleared = shared.invalidate(clearDisk: !value);
    var saved = false;
    try {
      await Future.wait([saving, cleared]);
      saved = true;
    } catch (_) {
      // A failed setting write must not restore an earlier enabled permission.
      if (revision == _permissionRevision) {
        _permissionOverride = false;
        unawaited(shared.invalidate());
      }
      rethrow;
    } finally {
      if (saved && revision == _permissionRevision) {
        final previouslyEnabled = enabled;
        _permissionOverride = null;
        if (enabled != previouslyEnabled) {
          unawaited(shared.invalidate(clearDisk: !enabled));
        }
      }
    }
  }

  final Dio _dio;
  final bool Function() _allowed;
  final bool _usesGlobalPermission;
  final AnimeThemesCacheRead _readCache;
  final AnimeThemesCacheWrite _writeCache;
  final Future<void> Function() _clearCache;
  final DateTime Function() _clock;
  final TrailerProviderBackoff _backoff;
  final _memory = <String, ({int at, AnimeThemesResult result})>{};
  final _flights = <(String, int, int?), _ThemeRequest>{};
  Future<void> _cacheTail = Future<void>.value();
  int _epoch = 0;
  int? _lastGlobalEpoch;

  /// Also call when a settings reset changes consent without setEnabled().
  Future<void> invalidate({bool clearDisk = true}) {
    _epoch++;
    _memory.clear();
    for (final request in _flights.values.toList(growable: false)) {
      request.token.cancel('AnimeThemes permission or context changed');
    }
    _flights.clear();
    final cleanup = clearDisk
        ? _serialCache(() async {
            try {
              await _clearCache();
            } catch (_) {
              /* Disposable cache. */
            }
          })
        : Future<void>.value();
    if (identical(this, shared)) _permissionChanges.value = _epoch;
    return cleanup;
  }

  Future<void> _serialCache(Future<void> Function() action) {
    final next = _cacheTail.then((_) => action());
    _cacheTail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  static String cacheKey(int aniListId, {required bool allowNsfw}) =>
      'sameeri.anime-themes.v4.$aniListId.${allowNsfw ? 'adult' : 'safe'}';

  void _remember(String key, int at, AnimeThemesResult result) {
    _memory.remove(key);
    _memory[key] = (at: at, result: result);
    if (_memory.length > 96) _memory.remove(_memory.keys.first);
  }

  /// Returning to a season can reuse its immutable list before the next frame.
  AnimeThemesResult? cached(int aniListId, {required bool allowNsfw}) {
    if (!_allowed() || aniListId <= 0 ||
        (_usesGlobalPermission && permissionEpoch != _lastGlobalEpoch)) {
      return null;
    }
    final key = cacheKey(aniListId, allowNsfw: allowNsfw);
    final entry = _memory.remove(key);
    if (entry == null) return null;
    final age = _clock().millisecondsSinceEpoch - entry.at;
    final ttl = entry.result.themes.isEmpty ? negativeTtl : positiveTtl;
    if (age < 0 || age >= ttl.inMilliseconds) return null;
    _memory[key] = entry;
    return entry.result;
  }

  Future<AnimeThemesResult> load(
    int aniListId, {
    required bool allowNsfw,
    CancelToken? cancelToken,
    bool refresh = false,
  }) async {
    final epoch = _epoch;
    final globalEpoch = _usesGlobalPermission ? permissionEpoch : null;
    if (globalEpoch != _lastGlobalEpoch) {
      _lastGlobalEpoch = globalEpoch;
      _memory.clear();
    }
    bool permitted() => _allowed() && epoch == _epoch &&
        (globalEpoch == null || permissionEpoch == globalEpoch);
    final disabled = AnimeThemesResult(
      aniListId: aniListId, status: AnimeThemesStatus.disabled,
    );
    if (!permitted() || cancelToken?.isCancelled == true) return disabled;
    if (aniListId <= 0) {
      return AnimeThemesResult(aniListId: aniListId, status: AnimeThemesStatus.empty);
    }
    if (!refresh) {
      final hit = cached(aniListId, allowNsfw: allowNsfw);
      if (hit != null) return hit;
    }
    final key = cacheKey(aniListId, allowNsfw: allowNsfw);
    final scope = (key, epoch, globalEpoch);
    final pending = _flights[scope];
    final request = pending != null && pending.active ? pending : _ThemeRequest();
    request.listeners.add(cancelToken);
    if (refresh) request.refresh = true;
    if (!identical(request, pending)) {
      pending?.token.cancel('Previous music listeners left');
      _flights[scope] = request;
      request.result = _loadShared(
        request, key, aniListId, allowNsfw, permitted, disabled,
      ).whenComplete(() {
        if (identical(_flights[scope], request)) _flights.remove(scope);
      });
    }
    try {
      final result = cancelToken == null
          ? await request.result
          : await Future.any<AnimeThemesResult>([
              request.result,
              cancelToken.whenCancel.then((_) => disabled),
            ]);
      return permitted() && cancelToken?.isCancelled != true ? result : disabled;
    } finally {
      request.listeners.remove(cancelToken);
      if (!request.active && identical(_flights[scope], request)) {
        _flights.remove(scope);
        request.token.cancel('No remaining music listeners');
      }
    }
  }

  Future<AnimeThemesResult> _loadShared(
    _ThemeRequest request,
    String key,
    int aniListId,
    bool allowNsfw,
    bool Function() permitted,
    AnimeThemesResult disabled,
  ) async {
    bool active() => request.active && permitted();
    // Await pending revocation cleanup before reading a newly enabled cache.
    if (_usesGlobalPermission && !identical(this, shared)) {
      await shared._cacheTail;
    }
    await _cacheTail;
    if (!active()) return disabled;
    if (!request.refresh) {
      Map<Object?, Object?>? saved;
      try {
        saved = await _readCache(key, _clock());
      } catch (_) {
        // A broken disk cache must not prevent a network lookup.
      }
      if (!active()) return disabled;
      if (!request.refresh && saved != null) {
        final hit = _cached(saved, aniListId, allowNsfw);
        if (hit != null) {
          _remember(key, saved['at'] as int, hit);
          return hit;
        }
      }
    }
    try {
      final payload = await _backoff.request<Object?>(
        PreviewDiagnosticProvider.animeThemes,
        () => _requestThemes(aniListId, request.token),
      );
      if (!active()) return disabled;
      final themes = parseResponse(
        payload, aniListId: aniListId, allowNsfw: allowNsfw,
      );
      final at = _clock().millisecondsSinceEpoch;
      final saved = <String, Object?>{
        'at': at,
        'data': {
          'version': 1,
          'aniListId': aniListId,
          'allowNsfw': allowNsfw,
          'themes': themes.map((theme) => theme.toJson()).toList(),
        },
      };
      final status = themes.isEmpty ? AnimeThemesStatus.empty : AnimeThemesStatus.ready;
      await _serialCache(() async {
        if (!active()) return;
        try {
          await _writeCache(
            key, saved, themes.isEmpty ? negativeTtl : positiveTtl, active,
          );
        } catch (_) {
          // The optional disk cache may be unavailable.
        }
      });
      if (!active()) return disabled;
      _remember(key, at, AnimeThemesResult(
        aniListId: aniListId, status: status, themes: themes, fromCache: true,
      ));
      return AnimeThemesResult(aniListId: aniListId, status: status, themes: themes);
    } catch (_) {
      return active()
          ? AnimeThemesResult(aniListId: aniListId, status: AnimeThemesStatus.unavailable)
          : disabled;
    }
  }

  Future<Object?> _requestThemes(int id, CancelToken token) async {
    final options = Options(
      followRedirects: false,
      maxRedirects: 0,
      responseType: ResponseType.json,
      receiveDataWhenStatusError: false,
      validateStatus: (status) => status == 200,
      headers: const {'Accept': 'application/json'},
    );
    try {
      return (await _dio.get<Object?>(
        endpoint,
        queryParameters: {
          'filter[has]': 'resources',
          'filter[site]': 'AniList',
          'filter[external_id]': id,
          'include': includes,
        },
        options: options,
        cancelToken: token,
      )).data;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      final unavailable =
          (status != null && status >= 500) ||
          const {
            DioExceptionType.connectionError,
            DioExceptionType.connectionTimeout,
            DioExceptionType.receiveTimeout,
          }.contains(error.type);
      if (!unavailable || token.isCancelled) rethrow;
      final response = await _dio.post<Object?>(
        graphqlEndpoint,
        data: {
          'query': _graphqlQuery,
          'variables': {'id': id},
        },
        options: options,
        cancelToken: token,
      );
      return _graphqlPayload(response.data);
    }
  }

  static const _graphqlQuery = r'''
    query SearchThemes($id: Int!) {
      findAnimeByExternalSite(site: ANILIST, id: [$id]) {
        slug
        title { romaji english native }
        year
        images(first: 15) { nodes { facet link } }
        resources(site: ANILIST, externalId: $id, first: 5) { nodes { site external_id: externalId } }
        animethemes(first: 100) {
          id slug type
          song {
            title { romaji native }
            performances { artist { name { main native } } }
            resources(first: 15) { nodes { link } }
          }
          animethemeentries(first: 30) {
            id episodes nsfw spoiler
            videos(first: 15) { nodes { link audio { link } } }
          }
        }
      }
    }
  ''';

  static Object _graphqlPayload(Object? payload) {
    if (payload is! Map || payload['errors'] != null) {
      throw const FormatException('Invalid AnimeThemes GraphQL response');
    }
    final data = payload['data'];
    final anime = data is Map ? data['findAnimeByExternalSite'] : null;
    if (anime is! List)
      throw const FormatException('Missing AnimeThemes results');

    List nodes(Object? connection) {
      final nodes = connection is Map ? connection['nodes'] : null;
      if (nodes is! List)
        throw const FormatException('Missing AnimeThemes nodes');
      return nodes;
    }

    return {
      'anime': [
        for (final item in anime.cast<Map>())
          {
            'slug': item['slug'],
            'title': item['title'],
            'year': item['year'],
            if (item['images'] != null) 'images': nodes(item['images']),
            'resources': nodes(item['resources']),
            'animethemes': [
              for (final theme in (item['animethemes'] as List).cast<Map>())
                {
                  'id': theme['id'],
                  'slug': theme['slug'],
                  'type': theme['type'],
                  if (theme['song'] case final Map song)
                    'song': {
                      'title':
                          song['title']['romaji'] ?? song['title']['native'],
                      'artists': [
                        for (final performance
                            in (song['performances'] as List).cast<Map>())
                          {
                            'name':
                                performance['artist']['name']['main'] ??
                                performance['artist']['name']['native'],
                          },
                      ],
                      'resources': nodes(song['resources']),
                    },
                  'animethemeentries': [
                    for (final entry
                        in (theme['animethemeentries'] as List).cast<Map>())
                      {...entry, 'videos': nodes(entry['videos'])},
                  ],
                },
            ],
          },
      ],
    };
  }

  AnimeThemesResult? _cached(
    Map<Object?, Object?>? saved,
    int id,
    bool allowNsfw,
  ) {
    if (saved == null) return null;
    final at = saved['at'], data = saved['data'];
    if (at is! int ||
        at < 0 ||
        data is! Map<Object?, Object?> ||
        data['version'] != 1 ||
        data['aniListId'] != id ||
        data['allowNsfw'] != allowNsfw) {
      return null;
    }
    final rawThemes = data['themes'];
    if (rawThemes is! List || rawThemes.length > 200) return null;
    final themes = rawThemes
        .map((value) => AnimeTheme.fromJson(value, allowNsfw: allowNsfw))
        .whereType<AnimeTheme>()
        .toList();
    if (themes.length != rawThemes.length ||
        themes.any((theme) => theme.aniListId != id)) {
      return null;
    }
    final now = _clock().millisecondsSinceEpoch;
    final ttl = themes.isEmpty ? negativeTtl : positiveTtl;
    if (at > now || now - at >= ttl.inMilliseconds) return null;
    return AnimeThemesResult(
      aniListId: id,
      status: themes.isEmpty
          ? AnimeThemesStatus.empty
          : AnimeThemesStatus.ready,
      themes: List.unmodifiable(themes),
      fromCache: true,
    );
  }

  /// Parses only the requested release and the first allowed entry per theme.
  /// An API outage or an unexpected payload throws, so neither becomes a cached
  /// "no themes" response. A valid empty anime list is the negative result.
  static List<AnimeTheme> parseResponse(
    Object? payload, {
    required int aniListId,
    required bool allowNsfw,
  }) {
    if (payload is! Map<Object?, Object?> || payload['anime'] is! List) {
      throw const FormatException('Invalid AnimeThemes response');
    }
    final animeRows = payload['anime'] as List;
    if (animeRows.isEmpty) return const [];
    if (animeRows.length > 100) {
      throw const FormatException('Unbounded AnimeThemes response');
    }
    var matched = false;
    final selected = <String, AnimeTheme>{};
    for (final anime in animeRows.whereType<Map<Object?, Object?>>()) {
      final resources = anime['resources'];
      if (resources is! List) {
        throw const FormatException('Missing AnimeThemes identity');
      }
      if (!resources.whereType<Map<Object?, Object?>>().any(
        (resource) =>
            AnimeTheme.text(resource['site'])?.toLowerCase() == 'anilist' &&
            AnimeTheme.integer(resource['external_id']) == aniListId,
      )) {
        continue;
      }
      matched = true;
      final animeSlug = _slug(anime['slug']);
      final artwork = AnimeTheme.selectArtwork(anime['images']);
      final themes = anime['animethemes'];
      if (themes is! List || themes.length > 200) {
        throw const FormatException('Missing AnimeThemes relationships');
      }
      for (final theme in themes.whereType<Map<Object?, Object?>>()) {
        final slug = _slug(theme['slug']);
        final id = AnimeTheme.integer(theme['id']);
        if (slug == null || id == null || id <= 0) continue;
        final entries = theme['animethemeentries'];
        if (entries is! List) {
          throw const FormatException('Missing AnimeThemes entries');
        }
        Map<Object?, Object?>? entry;
        for (final candidate in entries.whereType<Map<Object?, Object?>>()) {
          if (candidate['spoiler'] == false &&
              candidate['nsfw'] is bool &&
              (allowNsfw || candidate['nsfw'] == false)) {
            entry = candidate;
            break;
          }
        }
        if (entry == null) continue;
        String? audioUrl, videoUrl;
        final videos = entry['videos'];
        if (videos is List) {
          for (final video in videos.whereType<Map<Object?, Object?>>()) {
            final safeVideo = AnimeTheme.trustedMediaUri(
              AnimeTheme.text(video['link']),
            )?.toString();
            videoUrl ??= safeVideo;
            final audio = video['audio'];
            final safeAudio = audio is Map<Object?, Object?>
                ? AnimeTheme.trustedMediaUri(
                    AnimeTheme.text(audio['link']),
                  )?.toString()
                : null;
            if (safeAudio != null &&
                (audioUrl == null ||
                    !Uri.parse(audioUrl).path.endsWith('.ogg') &&
                        Uri.parse(safeAudio).path.endsWith('.ogg'))) {
              audioUrl = safeAudio;
              videoUrl = safeVideo ?? videoUrl;
            }
          }
        }
        final rawSong = theme['song'];
        final song = rawSong is Map<Object?, Object?>
            ? rawSong
            : const <String, Object?>{};
        final rawArtists = song['artists'];
        final artists = rawArtists is List
            ? rawArtists
                  .whereType<Map<Object?, Object?>>()
                  .map((artist) => AnimeTheme.text(artist['name']))
                  .whereType<String>()
                  .toSet()
                  .take(20)
                  .toList()
            : <String>[];
        String? youtube, spotify;
        final songResources = song['resources'];
        if (songResources is List) {
          for (final resource
              in songResources.whereType<Map<Object?, Object?>>()) {
            final link = AnimeTheme.text(resource['link']);
            youtube ??= AnimeTheme.youtubeUri(link)?.toString();
            spotify ??= AnimeTheme.spotifyUri(link)?.toString();
          }
        }
        final value = AnimeTheme(
          id: id.toString(),
          aniListId: aniListId,
          slug: slug,
          type: AnimeTheme.text(theme['type']) ?? '',
          title: AnimeTheme.text(song['title']) ?? slug,
          entryId: switch (AnimeTheme.integer(entry['id'])) {
            final int id when id > 0 => id,
            _ => null,
          },
          artists: List.unmodifiable(artists),
          audioUrl: audioUrl,
          videoUrl: videoUrl,
          artworkUrl: artwork,
          animeTitle: AnimeTheme.readAnimeTitle(anime['title'] ?? anime['name']),
          animeYear: AnimeTheme.readAnimeYear(anime['year']),
          pageUrl: animeSlug == null
              ? null
              : 'https://animethemes.moe/anime/$animeSlug/$slug',
          episodes: AnimeTheme.text(entry['episodes']),
          nsfw: entry['nsfw'] == true,
          youtubeResourceUrl: youtube,
          spotifyResourceUrl: spotify,
        );
        selected[value.key] = value;
      }
    }
    if (!matched) {
      throw const FormatException('AnimeThemes returned another release');
    }
    final result = selected.values.toList();
    int group(AnimeTheme theme) => theme.type == 'OP'
        ? 0
        : theme.type == 'ED'
        ? 1
        : 2;
    int sequence(AnimeTheme theme) =>
        int.tryParse(RegExp(r'\d+').firstMatch(theme.slug)?.group(0) ?? '') ??
        0;
    result.sort((a, b) {
      final type = group(a).compareTo(group(b));
      final number = sequence(a).compareTo(sequence(b));
      return type != 0
          ? type
          : number != 0
          ? number
          : a.slug.compareTo(b.slug);
    });
    return List.unmodifiable(result);
  }

  static String? _slug(Object? value) {
    final text = AnimeTheme.text(value);
    return text != null &&
            text.length <= 200 &&
            RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(text)
        ? text
        : null;
  }

  static Future<DiscoveryResponseCache> _openDisk() {
    final existing = _disk;
    if (existing != null) return existing;
    final pending = Hive.openLazyBox<dynamic>(
      'anime_themes_v1',
    ).then(DiscoveryResponseCache.new);
    _disk = pending;
    return pending.catchError((Object error) {
      if (identical(_disk, pending)) _disk = null;
      throw error;
    });
  }

  static Future<Map<Object?, Object?>?> _readDisk(
    String key,
    DateTime now,
  ) async => (await _openDisk()).read(key, now);

  static Future<void> _writeDisk(
    String key,
    Map<String, Object?> value,
    Duration retention,
    bool Function() allowed,
  ) async {
    if (!allowed()) return;
    final cache = await _openDisk();
    await cache.put(key, value, retention, allowed: allowed);
  }

  static Future<void> _clearDisk() async {
    // A separate lazy box lets this consent purge only AnimeThemes metadata.
    await (await _openDisk()).clearScope(false);
  }
}
