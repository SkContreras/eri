import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'anime_themes_browser.dart';

export 'anime_themes_browser.dart' show AnimeThemesBrowser, ThemesFailure;

typedef ThemesAccount = ({int id, String name});

class AnimeThemesFavorites {
  const AnimeThemesFavorites(this.account, this.ids, this.themes);

  final ThemesAccount account;
  final Set<int> ids;
  final List<AnimeTheme> themes;
}

class AnimeThemesSessionExpired implements Exception {
  const AnimeThemesSessionExpired();
}

class AnimeThemesAccountClient {
  AnimeThemesAccountClient({Dio? dio, AnimeThemesBrowser? browser})
    : _browser = browser ?? ThemesWindowsBrowser(),
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 8),
            ),
          );

  static const endpoint = AnimeThemesProvider.graphqlEndpoint;
  static final _cookiePattern = RegExp(r'^[0-9A-Za-z%_+=/-]{1,1024}$');
  final Dio _dio;
  final AnimeThemesBrowser _browser;

  // Keep a single browser for the snapshot and all pending changes. This
  // account window never receives or returns an email, password or cookie.
  Future<T> inBrowser<T>(
    CancelToken request,
    Future<T> Function() run, {
    bool interactive = false,
    bool forget = false,
  }) async {
    try {
      await _browser.open(interactive: interactive, cancel: request);
      if (request.isCancelled) throw ThemesFailure.cancelled;
      if (interactive) {
        final elapsed = Stopwatch()..start();
        while (true) {
          final (data, _) = await _request(
            'query SameeriAccount { me { id } }',
            session: AnimeThemesBrowser.marker,
            cancelToken: request,
          );
          final me = data['me'];
          if (me is Map && (AnimeTheme.integer(me['id']) ?? 0) > 0) break;
          if (!data.containsKey('me') || me != null) {
            throw ThemesFailure.session;
          }
          if (elapsed.elapsed > const Duration(minutes: 5)) {
            throw ThemesFailure.timeout;
          }
          await Future.any<void>([
            request.whenCancel.then<void>((_) {}),
            Future<void>.delayed(const Duration(seconds: 4)),
          ]);
          if (request.isCancelled) throw ThemesFailure.cancelled;
        }
      }
      return await run();
    } on TimeoutException {
      throw ThemesFailure.timeout;
    } finally {
      await _browser.close(forget: forget);
    }
  }

  Future<void> forgetBrowser() => _browser.close(forget: true);

  Future<String> signIn(
    String email,
    String password,
    CancelToken cancelToken,
  ) async {
    final (data, headers) = await _request(
      r'mutation Login($input: LoginInput!) { login(input: $input) { id } }',
      variables: {
        'input': {'email': email.trim(), 'password': password},
      },
      cancelToken: cancelToken,
    );
    final account = data['login'];
    if (account is! Map<Object?, Object?> ||
        AnimeTheme.integer(account['id']) == null) {
      throw const FormatException('Missing account');
    }
    for (final header
        in headers[HttpHeaders.setCookieHeader] ?? const <String>[]) {
      final cookie = Cookie.fromSetCookieValue(header);
      if (cookie.name == 'id' && _cookiePattern.hasMatch(cookie.value)) {
        return cookie.value;
      }
    }
    throw const FormatException('Missing AnimeThemes session');
  }

  Future<void> signOut(String session, CancelToken cancelToken) async {
    await _request(
      'mutation LogOut { logout }',
      session: session,
      cancelToken: cancelToken,
    );
  }

  static const _favorites = r'''
    query SameeriFavorites {
      me {
        id name
        favorites {
          entry {
            id nsfw spoiler episodes
            videos { nodes { link audio { link } } }
            theme {
              id slug type
              anime {
                slug
                title { romaji english native }
                year
                imagesV2 { facet link }
                resourcesV2 { ... on ExternalResource { site externalId } }
              }
              song {
                title { romaji native }
                staff { artist { name { main native } } }
                resourcesV2 { ... on ExternalResource { link } }
              }
            }
          }
        }
      }
    }
  ''';

  Future<AnimeThemesFavorites> favorites(
    String session,
    CancelToken cancelToken,
  ) async {
    final (data, _) = await _request(
      _favorites,
      session: session,
      cancelToken: cancelToken,
    );
    if (!data.containsKey('me')) {
      throw const FormatException('Missing AnimeThemes account');
    }
    final me = data['me'];
    if (me == null) throw const AnimeThemesSessionExpired();
    if (me is! Map<Object?, Object?> || me['favorites'] is! List<Object?>) {
      throw const FormatException('Invalid AnimeThemes favorites');
    }
    final id = AnimeTheme.integer(me['id']);
    final name = AnimeTheme.text(me['name']);
    if (id == null || id <= 0 || name == null) {
      throw const FormatException('Invalid AnimeThemes account');
    }
    final ids = <int>{};
    final themes = <AnimeTheme>[];
    for (final favorite in me['favorites'] as List<Object?>) {
      if (favorite is! Map<Object?, Object?> ||
          !favorite.containsKey('entry')) {
        throw const FormatException('Incomplete AnimeThemes favorites');
      }
      final entry = favorite['entry'];
      if (entry == null) continue;
      if (entry is! Map<Object?, Object?>) {
        throw const FormatException('Invalid AnimeThemes entry');
      }
      final entryId = AnimeTheme.integer(entry['id']);
      if (entryId == null || entryId <= 0) {
        throw const FormatException('Invalid AnimeThemes entry ID');
      }
      if (!ids.add(entryId)) continue;
      final theme = _parseEntry(entry, entryId);
      if (theme != null) themes.add(theme);
    }
    return AnimeThemesFavorites((id: id, name: name), ids, themes);
  }

  Future<bool> toggle(String session, int id, CancelToken cancelToken) async {
    final (data, _) = await _request(
      r'mutation SameeriFavorite($id: Int!) { toggleFavorite(favorite: {entry: $id}) { id } }',
      variables: {'id': id},
      session: session,
      cancelToken: cancelToken,
    );
    if (!data.containsKey('toggleFavorite')) {
      throw const FormatException('Missing AnimeThemes favorite result');
    }
    return data['toggleFavorite'] != null;
  }

  // A short quota pause must not close the login window. Never replay a
  // mutation (in particular toggleFavorite) or wait past a long cooldown.
  Future<Map<Object?, Object?>> _browserRequest(
    String query,
    Map<String, Object?> variables,
    CancelToken cancel,
  ) async {
    const delays = [Duration(seconds: 4), Duration(seconds: 8)];
    for (var attempt = 0; ; attempt++) {
      if (cancel.isCancelled) throw ThemesFailure.cancelled;
      try {
        return await _browser.request(query, variables);
      } on ThemesBrowserRateLimit catch (limit) {
        if (!query.trimLeft().startsWith('query ') ||
            attempt >= delays.length) {
          throw ThemesFailure.rateLimit;
        }
        final delay = delays[attempt];
        if (limit.retryAfter != null &&
            TrailerProviderBackoff.retryDelay(
                  limit.retryAfter,
                  DateTime.now(),
                ) >
                delay) {
          throw ThemesFailure.rateLimit;
        }
        await Future.any<void>([
          cancel.whenCancel.then<void>((_) {}),
          Future<void>.delayed(delay),
        ]);
      }
    }
  }

  Future<(Map<Object?, Object?>, Headers)> _request(
    String query, {
    Map<String, Object?> variables = const {},
    String? session,
    required CancelToken cancelToken,
  }) async {
    if (session == AnimeThemesBrowser.marker) {
      final body = await _browserRequest(query, variables, cancelToken);
      if (cancelToken.isCancelled) throw ThemesFailure.cancelled;
      final errors = body['errors'];
      if (errors is List && errors.isNotEmpty) {
        final first = errors.first;
        final details = first is Map ? first['extensions'] : null;
        final code = details is Map ? details['code'] : null;
        if (code == 429) throw ThemesFailure.rateLimit;
        if (code == 401) throw const AnimeThemesSessionExpired();
        throw ThemesFailure.service;
      }
      final data = body['data'];
      if (data is! Map<Object?, Object?> ||
          (errors != null && errors is! List)) {
        throw ThemesFailure.service;
      }
      return (data, Headers());
    }
    if (session != null && !_cookiePattern.hasMatch(session)) {
      throw const AnimeThemesSessionExpired();
    }
    final response = await _dio.post<Object?>(
      endpoint,
      data: {'query': query, 'variables': variables},
      options: Options(
        followRedirects: false,
        maxRedirects: 0,
        validateStatus: (status) =>
            status == 200 || status == 429 || (status != null && status >= 500),
        contentType: Headers.jsonContentType,
        headers: {
          HttpHeaders.acceptHeader: 'application/json',
          HttpHeaders.userAgentHeader: 'Sameeri',
          if (session != null) HttpHeaders.cookieHeader: 'id=$session',
        },
      ),
      cancelToken: cancelToken,
    );
    if (response.statusCode == 429) throw ThemesFailure.rateLimit;
    if (response.statusCode != 200) throw ThemesFailure.service;
    final body = response.data;
    if (body is! Map<Object?, Object?> ||
        body['errors'] != null ||
        body['data'] is! Map<Object?, Object?>) {
      throw const FormatException('AnimeThemes request failed');
    }
    return (body['data'] as Map<Object?, Object?>, response.headers);
  }

  static AnimeTheme? _parseEntry(Map<Object?, Object?> entry, int id) {
    final theme = entry['theme'];
    if (theme is! Map<Object?, Object?>) return null;
    final themeId = AnimeTheme.integer(theme['id']);
    final slug = AnimeTheme.text(theme['slug']);
    if (themeId == null || slug == null) return null;
    final anime = theme['anime'];
    final song = theme['song'];
    final title = song is Map<Object?, Object?> ? song['title'] : null;
    final artists = <String>{};
    final staff = song is Map<Object?, Object?> ? song['staff'] : null;
    for (final person in _records(staff)) {
      final artist = person['artist'];
      final name = artist is Map<Object?, Object?> ? artist['name'] : null;
      final text = _name(name, 'main');
      if (text != null) artists.add(text);
    }
    int? aniListId;
    final animeResources = anime is Map<Object?, Object?>
        ? anime['resourcesV2']
        : null;
    for (final item in _records(animeResources)) {
      if (item['site'] == 'ANILIST') {
        aniListId = AnimeTheme.integer(item['externalId']);
        if (aniListId != null && aniListId > 0) break;
      }
    }
    final animeSlug = anime is Map<Object?, Object?>
        ? AnimeTheme.text(anime['slug'])
        : null;
    final videos = entry['videos'];
    String? videoUrl, audioUrl, youtube, spotify;
    for (final video in _records(
      videos is Map<Object?, Object?> ? videos['nodes'] : null,
    )) {
      final link = AnimeTheme.trustedMediaUri(AnimeTheme.text(video['link']));
      final audio = video['audio'];
      final stream = audio is Map<Object?, Object?>
          ? AnimeTheme.trustedMediaUri(AnimeTheme.text(audio['link']))
          : null;
      videoUrl ??= link?.toString();
      if (stream != null) {
        audioUrl = stream.toString();
        videoUrl = link?.toString() ?? videoUrl;
        break;
      }
    }
    for (final resource in _records(
      song is Map<Object?, Object?> ? song['resourcesV2'] : null,
    )) {
      final link = AnimeTheme.text(resource['link']);
      youtube ??= AnimeTheme.youtubeUri(link)?.toString();
      spotify ??= AnimeTheme.spotifyUri(link)?.toString();
    }
    return AnimeTheme.fromJson({
      'id': '$themeId',
      'aniListId': aniListId,
      'entryId': id,
      'slug': slug,
      'type': theme['type'],
      'title': _name(title, 'romaji') ?? slug,
      'artists': artists.toList(),
      'pageUrl': animeSlug == null
          ? null
          : Uri(
              scheme: 'https',
              host: 'animethemes.moe',
              pathSegments: ['anime', animeSlug, slug],
            ).toString(),
      'videoUrl': videoUrl,
      'artworkUrl': AnimeTheme.selectArtwork(
        anime is Map<Object?, Object?> ? anime['imagesV2'] : null,
      ),
      if (anime is Map<Object?, Object?>) ...{
        'animeTitle': AnimeTheme.readAnimeTitle(anime['title']),
        'animeYear': AnimeTheme.readAnimeYear(anime['year']),
      },
      'audioUrl': audioUrl,
      'youtubeResourceUrl': youtube,
      'spotifyResourceUrl': spotify,
      'episodes': entry['episodes'],
      'nsfw': entry['nsfw'],
      'spoiler': entry['spoiler'],
    }, allowNsfw: true);
  }

  static Iterable<Map<Object?, Object?>> _records(Object? value) =>
      value is List<Object?>
      ? value.whereType<Map<Object?, Object?>>()
      : const [];

  static String? _name(Object? value, String romanized) =>
      value is Map<Object?, Object?>
      ? AnimeTheme.text(value[romanized]) ?? AnimeTheme.text(value['native'])
      : null;
}
