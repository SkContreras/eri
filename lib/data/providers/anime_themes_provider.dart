import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/volume_space.dart';

enum AnimeThemesStatus { ready, empty, disabled, unavailable }

enum AnimeThemesProblem {
  timeout,
  network,
  service,
  invalidResponse,
  rateLimited,
  filtered,
}

enum AnimeThemesCacheIssue { full, unavailable }

typedef _Selection = ({List<AnimeTheme> themes, bool filtered});
typedef _Attempt = ({bool rest, _Selection? result, Object? error});

class AnimeThemesResult {
  const AnimeThemesResult({
    required this.aniListId,
    required this.status,
    this.themes = const [],
    this.fromCache = false,
    this.problem,
    this.retryAt,
    this.cacheIssue,
  });

  final int aniListId;
  final AnimeThemesStatus status;
  final List<AnimeTheme> themes;
  final bool fromCache;
  final AnimeThemesProblem? problem;
  final DateTime? retryAt;
  final AnimeThemesCacheIssue? cacheIssue;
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

  bool get active =>
      !token.isCancelled &&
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
  }) : _dio = dio ?? Dio(),
       _allowed = allowed ?? (() => enabled),
       _usesGlobalPermission = allowed == null,
       _readCache = readCache ?? _readDisk,
       _writeCache = writeCache ?? _writeDisk,
       _clearCache = clearCache ?? _clearDisk,
       _clock = clock ?? DateTime.now,
       _backoff = backoff ?? TrailerProviderBackoff.shared;

  static final shared = AnimeThemesProvider();
  static const restHeadStart = Duration(seconds: 3);
  static const _provider = PreviewDiagnosticProvider.animeThemes;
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
  DateTime? _skipRestUntil;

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
    if (!_allowed() ||
        aniListId <= 0 ||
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
    bool permitted() =>
        _allowed() &&
        epoch == _epoch &&
        (globalEpoch == null || permissionEpoch == globalEpoch);
    final disabled = AnimeThemesResult(
      aniListId: aniListId,
      status: AnimeThemesStatus.disabled,
    );
    if (!permitted() || cancelToken?.isCancelled == true) return disabled;
    if (aniListId <= 0) {
      return AnimeThemesResult(
        aniListId: aniListId,
        status: AnimeThemesStatus.empty,
      );
    }
    if (!refresh) {
      final hit = cached(aniListId, allowNsfw: allowNsfw);
      if (hit != null) return hit;
    }
    final key = cacheKey(aniListId, allowNsfw: allowNsfw);
    final scope = (key, epoch, globalEpoch);
    final pending = _flights[scope];
    final request = pending != null && pending.active
        ? pending
        : _ThemeRequest();
    request.listeners.add(cancelToken);
    if (refresh) request.refresh = true;
    if (!identical(request, pending)) {
      pending?.token.cancel('Previous music listeners left');
      _flights[scope] = request;
      request.result =
          _loadShared(
            request,
            key,
            aniListId,
            allowNsfw,
            permitted,
            disabled,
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
      return permitted() && cancelToken?.isCancelled != true
          ? result
          : disabled;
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
    final _Selection selection;
    try {
      selection = await _requestThemes(
        aniListId,
        allowNsfw,
        request.token,
        active,
      );
    } catch (error) {
      if (!active()) return disabled;
      final until = _backoff.retryAt(_provider);
      return AnimeThemesResult(
        aniListId: aniListId,
        status: AnimeThemesStatus.unavailable,
        problem: until != null
            ? AnimeThemesProblem.rateLimited
            : _problem(error),
        retryAt: until,
      );
    }
    if (!active()) return disabled;
    if (selection.filtered) {
      return AnimeThemesResult(
        aniListId: aniListId,
        status: AnimeThemesStatus.unavailable,
        problem: AnimeThemesProblem.filtered,
      );
    }
    final themes = selection.themes;
    final at = _clock().millisecondsSinceEpoch;
    final saved = <String, Object?>{
      'at': at,
      'data': {
        'version': 1,
        'aniListId': aniListId,
        'allowNsfw': allowNsfw,
        if (themes.isEmpty) 'confirmedEmpty': true,
        'themes': themes.map((theme) => theme.toJson()).toList(),
      },
    };
    final status = themes.isEmpty
        ? AnimeThemesStatus.empty
        : AnimeThemesStatus.ready;
    AnimeThemesCacheIssue? cacheIssue;
    await _serialCache(() async {
      if (!active()) return;
      try {
        await _writeCache(
          key,
          saved,
          themes.isEmpty ? negativeTtl : positiveTtl,
          active,
        );
      } catch (error) {
        cacheIssue = diskIsFull(error)
            ? AnimeThemesCacheIssue.full
            : AnimeThemesCacheIssue.unavailable;
      }
    });
    if (!active()) return disabled;
    AnimeThemesResult result(bool fromCache) => AnimeThemesResult(
      aniListId: aniListId,
      status: status,
      themes: themes,
      fromCache: fromCache,
      cacheIssue: cacheIssue,
    );
    _remember(key, at, result(true));
    return result(false);
  }

  static AnimeThemesProblem _problem(Object error) {
    if (error is FormatException ||
        error is DioException && error.error is FormatException) {
      return AnimeThemesProblem.invalidResponse;
    }
    if (error is TimeoutException ||
        error is DioException &&
            const {
              DioExceptionType.connectionTimeout,
              DioExceptionType.sendTimeout,
              DioExceptionType.receiveTimeout,
            }.contains(error.type)) {
      return AnimeThemesProblem.timeout;
    }
    if (error is DioException && error.response == null) {
      return AnimeThemesProblem.network;
    }
    return AnimeThemesProblem.service;
  }

  void _pauseRest([String? retryAfter]) {
    final now = _clock();
    final until = now.add(TrailerProviderBackoff.retryDelay(retryAfter, now));
    if (_skipRestUntil == null || _skipRestUntil!.isBefore(until)) {
      _skipRestUntil = until;
    }
  }

  /// Let a fast REST request finish alone. A slow one may still succeed while
  /// the backup is in flight. Both requests stop on cancellation or a 429.
  Future<_Selection> _requestThemes(
    int id,
    bool allowNsfw,
    CancelToken token,
    bool Function() active,
  ) async {
    final wire = CancelToken();
    unawaited(token.whenCancel.then((_) => wire.cancel()));
    Future<_Attempt> attempt(bool rest) async {
      try {
        if (!active()) throw const ProviderCoolingDown();
        // A stream of tiny chunks can otherwise keep resetting receiveTimeout.
        final payload = await _backoff
            .request(_provider, () => _fetch(id, rest, wire))
            .timeout(Duration(seconds: rest ? 15 : 28));
        final result = _selectThemes(
          payload,
          aniListId: id,
          allowNsfw: allowNsfw,
        );
        return (rest: rest, result: result, error: null);
      } catch (error) {
        return (rest: rest, result: null, error: error);
      }
    }

    bool recoverable(_Attempt attempt) {
      if (!active() || !_backoff.allows(_provider)) return false;
      final error = attempt.error;
      if (error is FormatException) return true;
      if (error is TimeoutException) {
        if (attempt.rest) _pauseRest();
        return true;
      }
      if (error is! DioException || CancelToken.isCancel(error)) return false;
      if (error.error is FormatException) return true;
      final status = error.response?.statusCode;
      final outage =
          (status != null && status >= 500) ||
          error.type == DioExceptionType.connectionError ||
          _problem(error) == AnimeThemesProblem.timeout;
      if (outage && attempt.rest) {
        _pauseRest(error.response?.headers.value('retry-after'));
      }
      return outage;
    }

    _Selection finish(_Attempt attempt) =>
        attempt.result ?? (throw attempt.error!);

    try {
      final skipUntil = _skipRestUntil;
      if (skipUntil != null && _clock().isBefore(skipUntil)) {
        return finish(await attempt(false));
      }
      final primary = attempt(true);
      final headStart = primary.then<_Attempt?>((value) => value);
      final early = await headStart.timeout(
        restHeadStart,
        onTimeout: () => null,
      );
      if (early != null) {
        if (early.result != null || !recoverable(early)) return finish(early);
        return finish(await attempt(false));
      }
      if (!active()) throw const ProviderCoolingDown();
      _pauseRest();
      final backup = attempt(false);
      final first = await Future.any([primary, backup]);
      if (first.result != null) return first.result!;
      // A failed backup need not cancel a still viable primary. Rate limiting
      // and revocation apply to both transports immediately.
      if (!active() || !_backoff.allows(_provider)) return finish(first);
      if (first.rest) recoverable(first);
      return finish(await (first.rest ? backup : primary));
    } finally {
      wire.cancel('Music lookup finished');
    }
  }

  Future<Object?> _fetch(int id, bool rest, CancelToken token) async {
    final options = Options(
      connectTimeout: Duration(seconds: rest ? 5 : 8),
      receiveTimeout: Duration(seconds: rest ? 10 : 20),
      sendTimeout: const Duration(seconds: 5),
      followRedirects: false,
      maxRedirects: 0,
      responseType: ResponseType.json,
      receiveDataWhenStatusError: false,
      validateStatus: (status) => status == 200,
      headers: const {'Accept': 'application/json'},
    );
    if (rest) {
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
    }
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

  static const _graphqlQuery = r'''
    query SearchThemes($id: Int!) {
      findAnimeByExternalSite(site: ANILIST, id: [$id]) {
        slug
        title { romaji english native }
        year season
        studios(first: 8) { nodes { slug name } }
        series(first: 8) { nodes { slug name } }
        images(first: 15) { nodes { facet link } }
        resources(site: ANILIST, externalId: $id, first: 5) { nodes { site external_id: externalId } }
        animethemes(first: 100) {
          id slug type
          song {
            id title { romaji native }
            performances(first: 20) { artist { slug name { main native } } }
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
    if (payload is! Map) {
      throw const FormatException('Invalid AnimeThemes GraphQL response');
    }
    final data = payload['data'];
    final anime = data is Map ? data['findAnimeByExternalSite'] : null;
    if (anime is! List || anime.length > 100) {
      throw const FormatException('Missing AnimeThemes results');
    }

    // Optional connections can be null in a partial GraphQL response. Leave
    // required fields missing so validation can reject just the affected row.
    List<Object?>? nodes(Object? connection) {
      final nodes = connection is Map ? connection['nodes'] : null;
      return nodes is List ? nodes : null;
    }

    String? artistName(Object? performance) {
      final artist = performance is Map ? performance['artist'] : null;
      final name = artist is Map ? artist['name'] : null;
      return name is Map
          ? AnimeTheme.text(name['main']) ?? AnimeTheme.text(name['native'])
          : null;
    }

    return {
      'errors': payload['errors'],
      'anime': [
        for (final item in anime)
          if (item is Map)
            {
              'slug': item['slug'],
              'title': item['title'],
              'year': item['year'],
              'season': item['season'],
              'studios': nodes(item['studios']),
              'series': nodes(item['series']),
              'images': nodes(item['images']),
              'resources': nodes(item['resources']),
              if (item['animethemes'] case final List<Object?> themes)
                'animethemes': [
                  for (final theme in themes)
                    if (theme is Map)
                      {
                        'id': theme['id'],
                        'slug': theme['slug'],
                        'type': theme['type'],
                        if (theme['song'] case final Map<Object?, Object?> song)
                          'song': {
                            'id': song['id'],
                            'title': AnimeTheme.readAnimeTitle(song['title']),
                            if (song['performances']
                                case final List<Object?> artists)
                              'artistLinks': [
                                for (final row in artists)
                                  if (row is Map) row['artist'],
                              ],
                            if (song['performances']
                                case final List<Object?> artists)
                              'artists': [
                                for (final artist in artists)
                                  {'name': artistName(artist)},
                              ],
                            'resources': nodes(song['resources']),
                          },
                        if (theme['animethemeentries']
                            case final List<Object?> entries)
                          'animethemeentries': [
                            for (final entry in entries)
                              if (entry is Map)
                                {...entry, 'videos': nodes(entry['videos'])}
                              else
                                null,
                          ],
                      }
                    else
                      null,
                ],
            }
          else
            null,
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
    // Older versions also wrote filtered and malformed sets as negatives.
    if (rawThemes.isEmpty && data['confirmedEmpty'] != true) return null;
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

  /// Pick the first allowed version with trusted audio. Keep the first safe
  /// metadata-only version if none are playable in the detail player.
  static List<AnimeTheme> parseResponse(
    Object? payload, {
    required int aniListId,
    required bool allowNsfw,
  }) =>
      _selectThemes(payload, aniListId: aniListId, allowNsfw: allowNsfw).themes;

  static ({String? audio, String? video}) _media(Object? videos) {
    String? audioUrl, videoUrl;
    if (videos is List) {
      for (final video in videos.whereType<Map<Object?, Object?>>()) {
        final safeVideo = AnimeTheme.trustedMediaUri(
          AnimeTheme.text(video['link']),
        )?.toString();
        videoUrl ??= safeVideo;
        final audio = video['audio'];
        final safeAudio = audio is Map
            ? AnimeTheme.trustedMediaUri(AnimeTheme.text(audio['link']))
            : null;
        if (safeAudio != null &&
            (audioUrl == null ||
                !Uri.parse(audioUrl).path.endsWith('.ogg') &&
                    safeAudio.path.endsWith('.ogg'))) {
          audioUrl = safeAudio.toString();
          videoUrl = safeVideo ?? videoUrl;
        }
      }
    }
    return (audio: audioUrl, video: videoUrl);
  }

  /// Public catalog rows are already scoped to an AnimeThemes resource.
  /// A missing AniList ID is valid only when there is an exact entry ID.
  static List<AnimeTheme> parseCatalogAnime(
    Map<Object?, Object?> anime, {
    required bool allowNsfw,
  }) {
    final payload = _graphqlPayload({
      'data': {
        'findAnimeByExternalSite': [anime],
      },
    });
    return _selectThemes(payload, aniListId: null, allowNsfw: allowNsfw).themes;
  }

  static _Selection _selectThemes(
    Object? payload, {
    required int? aniListId,
    required bool allowNsfw,
  }) {
    if (payload is! Map<Object?, Object?> || payload['anime'] is! List) {
      throw const FormatException('Invalid AnimeThemes response');
    }
    final animeRows = payload['anime'] as List;
    if (animeRows.length > 100) {
      throw const FormatException('Unbounded AnimeThemes response');
    }
    final errors = payload['errors'];
    var incomplete =
        payload['error'] != null ||
        payload['message'] != null ||
        (errors != null && (errors is! List || errors.isNotEmpty));
    var matched = false, filtered = false;
    final selected = <String, AnimeTheme>{};
    for (final anime in animeRows) {
      if (anime is! Map || (aniListId != null && anime['resources'] is! List)) {
        incomplete = true;
        continue;
      }
      final resources = anime['resources'] as List? ?? const [];
      final externalIds = <int>{
        for (final resource in resources.whereType<Map<Object?, Object?>>())
          if (AnimeTheme.text(resource['site'])?.toLowerCase() == 'anilist')
            if (AnimeTheme.integer(resource['external_id']) case final int id
                when id > 0)
              id,
      };
      if (aniListId != null && !externalIds.contains(aniListId)) continue;
      final externalId =
          aniListId ?? (externalIds.length == 1 ? externalIds.single : null);
      matched = true;
      final animeSlug = _slug(anime['slug']);
      final artwork = AnimeTheme.selectArtwork(anime['images']);
      final themes = anime['animethemes'];
      if (themes is! List || themes.length > 200) {
        incomplete = true;
        continue;
      }
      for (final theme in themes) {
        if (theme is! Map) {
          incomplete = true;
          continue;
        }
        final slug = _slug(theme['slug']);
        final id = AnimeTheme.integer(theme['id']);
        final entries = theme['animethemeentries'];
        if (slug == null ||
            id == null ||
            id <= 0 ||
            entries is! List ||
            entries.isEmpty) {
          incomplete = true;
          continue;
        }
        Map<Object?, Object?>? entry;
        String? audioUrl, videoUrl;
        for (final candidate in entries) {
          if (candidate is! Map ||
              candidate['spoiler'] is! bool ||
              candidate['nsfw'] is! bool) {
            incomplete = true;
            continue;
          }
          if (candidate['spoiler'] == true ||
              !allowNsfw && candidate['nsfw'] == true) {
            filtered = true;
            continue;
          }
          final media = _media(candidate['videos']);
          if (entry == null || media.audio != null) {
            entry = candidate;
            audioUrl = media.audio;
            videoUrl = media.video;
          }
          if (audioUrl != null) break;
        }
        if (entry == null) continue;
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
          aniListId: externalId,
          songId: AnimeTheme.integer(song['id']),
          season: AnimeTheme.readSeason(anime['season']),
          artistLinks: MusicEntity.list(
            MusicEntityType.artist,
            song['artistLinks'],
          ),
          studios: MusicEntity.list(MusicEntityType.studio, anime['studios']),
          series: MusicEntity.list(MusicEntityType.series, anime['series']),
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
          animeTitle: AnimeTheme.readAnimeTitle(
            anime['title'] ?? anime['name'],
          ),
          animeYear: AnimeTheme.readAnimeYear(anime['year']),
          pageUrl: animeSlug == null
              ? null
              : 'https://animethemes.moe/anime/$animeSlug/$slug',
          episodes: AnimeTheme.text(entry['episodes']),
          nsfw: entry['nsfw'] == true,
          youtubeResourceUrl: youtube,
          spotifyResourceUrl: spotify,
        );
        if (aniListId == null && (value.entryId == null || animeSlug == null)) {
          continue;
        }
        selected[value.key] = value;
      }
    }
    if (!matched && animeRows.isNotEmpty || selected.isEmpty && incomplete) {
      throw const FormatException(
        'Incomplete or mismatched AnimeThemes response',
      );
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
    return (
      themes: List<AnimeTheme>.unmodifiable(result),
      filtered: filtered && result.isEmpty,
    );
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
    final saved = await cache.put(key, value, retention, allowed: allowed);
    if (!saved && allowed()) throw StateError('Music cache write declined');
  }

  static Future<void> _clearDisk() async {
    // A separate lazy box lets this consent purge only AnimeThemes metadata.
    await (await _openDisk()).clearScope(false);
  }
}
