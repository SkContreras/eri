import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

enum MusicView {
  season,
  latest,
  shuffle,
  search,
  artists,
  studios,
  franchises,
  playlists,
  anime,
  artist,
  studio,
  series,
  playlist,
  track,
}

typedef MusicSeason = ({int year, String season});

MusicSeason musicSeason(DateTime date) => (
  year: date.year,
  season: const ['WINTER', 'SPRING', 'SUMMER', 'FALL'][(date.month - 1) ~/ 3],
);

MusicSeason shiftSeason(MusicSeason current, int step) {
  final month =
      const ['WINTER', 'SPRING', 'SUMMER', 'FALL'].indexOf(current.season) * 3 +
      1;
  return musicSeason(DateTime(current.year, month + step * 3));
}

String musicSeasonName(String season, bool es) => switch (season) {
  'WINTER' => es ? 'Invierno' : 'Winter',
  'SPRING' => es ? 'Primavera' : 'Spring',
  'SUMMER' => es ? 'Verano' : 'Summer',
  'FALL' => es ? 'Otoño' : 'Fall',
  _ => '',
};

class MusicQuery {
  const MusicQuery(this.view, {this.value, this.season, this.type, this.title});
  final MusicView view;
  final String? value, type, title;
  final MusicSeason? season;

  factory MusicQuery.entity(MusicEntity item) => MusicQuery(
    switch (item.type) {
      MusicEntityType.anime => MusicView.anime,
      MusicEntityType.artist => MusicView.artist,
      MusicEntityType.studio => MusicView.studio,
      MusicEntityType.series => MusicView.series,
      MusicEntityType.playlist => MusicView.playlist,
    },
    value: item.slug,
    title: item.name,
  );

  String get key =>
      jsonEncode([view.name, value, type, season?.year, season?.season]);
}

class MusicPage {
  const MusicPage({
    this.tracks = const [],
    this.links = const [],
    this.more = false,
    this.cursor,
  });
  final List<AnimeTheme> tracks;
  final List<MusicEntity> links;
  final bool more;
  final String? cursor;
  bool get isEmpty => tracks.isEmpty && links.isEmpty;
  MusicPage append(MusicPage next) => MusicPage(
    tracks: List.unmodifiable(
      {
        for (final x in [...tracks, ...next.tracks]) x.key: x,
      }.values,
    ),
    links: List.unmodifiable(
      {
        for (final x in [...links, ...next.links]) x.key: x,
      }.values,
    ),
    more: next.more,
    cursor: next.cursor,
  );
}

typedef _GraphRequest = ({String query, Map<String, Object?> variables});

/// Public, cookie-free AnimeThemes browsing. Account mutations and session
/// cookies stay exclusively in the existing account client.
class MusicCatalog {
  MusicCatalog({
    Dio? dio,
    bool Function()? permitted,
    int Function()? epoch,
    bool Function()? allowNsfw,
    TrailerProviderBackoff? backoff,
    DateTime Function()? now,
  }) : _dio = dio ?? Dio(),
       _permitted = permitted ?? (() => AnimeThemesProvider.enabled),
       _epoch = epoch ?? (() => AnimeThemesProvider.permissionEpoch),
       _nsfw =
           allowNsfw ??
           (() => JiruHubStorage.getSetting(SettingKey.enableNSFW) == true),
       _backoff = backoff ?? TrailerProviderBackoff.shared,
       _now = now ?? DateTime.now;

  final Dio _dio;
  final bool Function() _permitted, _nsfw;
  final int Function() _epoch;
  final TrailerProviderBackoff _backoff;
  final DateTime Function() _now;
  final _cache = <(String, int, String?, bool, int), (DateTime, MusicPage)>{};
  static const _provider = PreviewDiagnosticProvider.animeThemes;
  static const _work = r'''
    fragment Work on Anime {
      slug season year title { romaji english native }
      images(first: 5) {nodes {facet link}}
      resources(site: ANILIST, first: 3) {nodes {site external_id: externalId}}
      series(first: 6) {nodes {slug name}}
      studios(first: 6) {nodes {slug name}}
    }
  ''';
  static const _track = r'''
    fragment Track on AnimeTheme {
      id slug type
      song {id title {romaji native}
        performances(first: 20) {artist {slug name {main native}}}
        resources(first: 8) {nodes {link}}
      }
      animethemeentries(first: 8, spoiler: false) {
        id episodes nsfw spoiler
        videos(first: 6) {nodes {link audio {link}}}
      }
    }
  ''';
  static const _full =
      'fragment Full on AnimeTheme { ...Track anime { ...Work } } $_work $_track';
  static const _artistFields =
      'slug name {main native} images(first: 3) {nodes {facet link}}';
  static const _studioFields =
      'slug name images(first: 3) {nodes {facet link}}';

  static _GraphRequest _build(MusicQuery q, int page, String? cursor) {
    final vars = <String, Object?>{'page': page};
    final value = q.value?.trim();
    if (q.type != null && !const {'OP', 'ED', 'IN'}.contains(q.type)) {
      throw const FormatException('Invalid kind');
    }
    if (page < 1 || page > 50000 || (cursor?.length ?? 0) > 1024) {
      throw const FormatException('Invalid page');
    }
    String doc;
    switch (q.view) {
      case MusicView.season:
        final season = q.season;
        if (season == null ||
            AnimeTheme.readSeason(season.season) == null ||
            season.year < 1900 ||
            season.year > 2100) {
          throw const FormatException('Invalid season');
        }
        vars.addAll({'season': season.season, 'year': season.year});
        doc =
            r'''query Season($page:Int!, $year:Int!, $season:AnimeSeason!) {
          animePagination(season:$season,year:$year,sort:[UPDATED_AT_DESC],first:8,page:$page){
            paginatorInfo {hasMorePages}
            data {...Work animethemes(first:12){...Track}}
          }
        }''' +
            _work +
            _track;
      case MusicView.latest:
      case MusicView.track:
        final entry = q.view == MusicView.track;
        final id = int.tryParse(value ?? '');
        if (entry && (id == null || id <= 0)) {
          throw const FormatException('Invalid theme');
        }
        if (q.type != null) vars['type'] = q.type;
        if (entry) vars['id'] = id;
        doc =
            r'''query Themes($page:Int!, $type:ThemeType, $id:Int) {
          animethemePagination(id:$id,type:$type,first:16,page:$page,sort:[ID_DESC]){
            paginatorInfo {hasMorePages} data {...Full}
          }
        }''' +
            _full;
      case MusicView.shuffle:
        vars['types'] = q.type == null ? ['OP', 'ED', 'IN'] : [q.type];
        doc =
            r'''query Mix($page:Int!,$types:[ThemeType!]) {
          animethemeShuffle(type:$types,spoiler:false,first:16,page:$page){...Full}
        }''' +
            _full;
      case MusicView.search:
        if (value == null || value.isEmpty || value.length > 120) {
          throw const FormatException('Invalid search');
        }
        vars['term'] = value;
        doc =
            r'''query Search($term:String!, $page:Int!) {
          search(search:$term,first:6,page:$page){
            artists {slug name {main native}} studios {slug name} series {slug name}
            anime {...Work animethemes(first:5){...Track}}
            animethemes {...Full} songs {animethemes(first:4){...Full}}
          }
        }''' +
            _full;
      case MusicView.artists:
        doc =
            r'''query Artists($page:Int!){
          artistPagination(first:24,page:$page,sort:[NAME_MAIN]) {
            paginatorInfo{hasMorePages} data {''' +
            _artistFields +
            '}}}';
      case MusicView.studios:
        doc =
            r'''query Studios($page:Int!){
          studioPagination(first:24,page:$page,sort:[NAME]){
            paginatorInfo{hasMorePages} data {''' +
            _studioFields +
            '}}}';
      case MusicView.franchises:
        doc = r'''query SeriesIndex($page:Int!){
          seriesPagination(first:24,page:$page) {
            paginatorInfo{hasMorePages} data {slug name}
          }
        }''';
      case MusicView.playlists:
        doc = r'''query PublicLists($page:Int!){
          playlistPagination(first:18,page:$page,visibility:PUBLIC,sort:[UPDATED_AT_DESC]){
            paginatorInfo{hasMorePages} data {id name visibility tracksCount}
          }
        }''';
      case MusicView.anime:
      case MusicView.artist:
      case MusicView.studio:
      case MusicView.series:
      case MusicView.playlist:
        if (MusicEntity.readSlug(value) == null) {
          throw const FormatException('Invalid public ID');
        }
        vars['slug'] = value;
        if (q.view == MusicView.artist) {
          doc =
              r'''query Artist($slug:String!, $page:Int!) {
            artist(slug:$slug){performances(first:12,page:$page){song{animethemes(first:8){...Full}}}}
          }''' +
              _full;
        } else if (q.view == MusicView.anime) {
          doc =
              r'''query AnimeTracks($slug:String!, $page:Int!) {
            anime(slug:$slug){...Work animethemes(first:32,page:$page){...Track}}
          }''' +
              _work +
              _track;
        } else if (q.view == MusicView.playlist) {
          doc =
              r'''query Playlist($slug:String!, $page:Int!) {
            playlist(id:$slug){visibility tracks(first:16,page:$page,sort:[POSITION]){
              animethemeentry {id nsfw spoiler episodes videos(first:5){nodes{link audio{link}}}
                animetheme {...Full}}
            }}
          }''' +
              _full;
        } else {
          final source = q.view == MusicView.studio ? 'studio' : 'series';
          vars.remove('page');
          vars['after'] = cursor;
          doc =
              r'query Works($slug:String!, $after:String) {' +
              source +
              r'''(slug:$slug){
            anime(first:8,after:$after,sort:[YEAR_DESC]){
              pageInfo{hasNextPage endCursor}
              nodes{...Work animethemes(first:12){...Track}}
            }}
          }''' +
              _work +
              _track;
        }
    }
    return (query: doc, variables: vars);
  }

  void clear() => _cache.clear();
  void dispose() {
    clear();
    _dio.close(force: true);
  }

  Future<MusicPage> fetch(
    MusicQuery query, {
    required CancelToken cancel,
    int page = 1,
    String? cursor,
    bool refresh = false,
  }) async {
    final rev = _epoch(), nsfw = _nsfw();
    bool active() =>
        !cancel.isCancelled &&
        _permitted() &&
        _epoch() == rev &&
        _nsfw() == nsfw;
    if (!active()) throw const MusicCatalogCancelled();
    final request = _build(query, page, cursor);
    final key = (query.key, page, cursor, nsfw, rev);
    final hit = _cache.remove(key);
    final cacheable = query.view != MusicView.shuffle;
    if (cacheable && !refresh && hit != null && hit.$1.isAfter(_now())) {
      _cache[key] = hit;
      return hit.$2;
    }
    if (!active()) throw const MusicCatalogCancelled();
    try {
      final response = await _backoff
          .request(
            _provider,
            () => _dio.post<String>(
              AnimeThemesProvider.graphqlEndpoint,
              data: {'query': request.query, 'variables': request.variables},
              cancelToken: cancel,
              options: Options(
                headers: {
                  'Accept': 'application/json',
                  'User-Agent':
                      'Sameeri/0.1 (+https://github.com/SkContreras/eri)',
                },
                responseType: ResponseType.plain,
                followRedirects: false,
                maxRedirects: 0,
                connectTimeout: const Duration(seconds: 6),
                receiveTimeout: const Duration(seconds: 12),
                sendTimeout: const Duration(seconds: 6),
              ),
              onReceiveProgress: (received, total) {
                if (received > 4 * 1024 * 1024 || total > 4 * 1024 * 1024) {
                  cancel.cancel('Catalog size limit');
                }
              },
            ),
          )
          .timeout(const Duration(seconds: 18));
      if (!active()) throw const MusicCatalogCancelled();
      final text = response.data;
      if (text == null || text.length > 4 * 1024 * 1024) {
        throw const FormatException('Invalid directory');
      }
      final data = parse(query, jsonDecode(text), allowNsfw: nsfw);
      if (!active()) throw const MusicCatalogCancelled();
      if (cacheable) {
        _cache[key] = (_now().add(const Duration(minutes: 12)), data);
        while (_cache.length > 28) {
          _cache.remove(_cache.keys.first);
        }
      }
      return data;
    } on TimeoutException {
      cancel.cancel('Catalog deadline');
      rethrow;
    }
  }

  static MusicPage parse(
    MusicQuery query,
    Object? payload, {
    required bool allowNsfw,
  }) {
    final data = payload is Map ? payload['data'] : null;
    if (data is! Map) throw const FormatException('No public catalog');
    List<Object?> rows(Object? value) {
      if (value is! List || value.length > 200) return const [];
      return value;
    }

    final tracks = <String, AnimeTheme>{};
    final links = <String, MusicEntity>{};
    var more = false;
    String? cursor;
    void entities(MusicEntityType type, Object? items) {
      for (final link in MusicEntity.list(type, items)) {
        links[link.key] = link;
      }
    }

    void anime(Object? item) {
      if (item is! Map) return;
      try {
        for (final track in AnimeThemesProvider.parseCatalogAnime(
          item,
          allowNsfw: allowNsfw,
        )) {
          if (query.view == MusicView.track && track.id != query.value) {
            continue;
          }
          if (query.type != null && track.type != query.type) continue;
          if (query.view == MusicView.season &&
              (track.animeYear != query.season?.year ||
                  track.season != query.season?.season)) {
            continue;
          }
          tracks[track.key] = track;
        }
      } on FormatException {
        // A malformed row or an entry with no safe version does not suppress
        // other works on this page.
      }
    }

    void theme(Object? item) {
      if (item is! Map || item['anime'] is! Map) return;
      anime({
        ...item['anime'] as Map,
        'animethemes': [item],
      });
    }

    void song(Object? item) {
      if (item is Map) {
        for (final track in rows(item['animethemes'])) {
          theme(track);
        }
      }
    }

    Map<Object?, Object?> require(String name) {
      final section = data[name];
      if (section is! Map) {
        throw const FormatException('Missing catalog section');
      }
      return section;
    }

    List<Object?> page(String name) {
      final section = require(name);
      final info = section['paginatorInfo'];
      more = info is Map && info['hasMorePages'] == true;
      if (section['data'] is! List) throw const FormatException('Invalid page');
      return rows(section['data']);
    }

    switch (query.view) {
      case MusicView.season:
        for (final item in page('animePagination')) {
          anime(item);
        }
      case MusicView.latest:
      case MusicView.track:
        for (final item in page('animethemePagination')) {
          theme(item);
        }
      case MusicView.shuffle:
        for (final item in rows(data['animethemeShuffle'])) {
          theme(item);
        }
      case MusicView.artists:
        entities(MusicEntityType.artist, page('artistPagination'));
      case MusicView.studios:
        entities(MusicEntityType.studio, page('studioPagination'));
      case MusicView.franchises:
        entities(MusicEntityType.series, page('seriesPagination'));
      case MusicView.playlists:
        entities(MusicEntityType.playlist, page('playlistPagination'));
      case MusicView.search:
        final search = require('search');
        entities(MusicEntityType.artist, search['artists']);
        entities(MusicEntityType.studio, search['studios']);
        entities(MusicEntityType.series, search['series']);
        entities(MusicEntityType.anime, search['anime']);
        for (final item in rows(search['songs'])) {
          song(item);
        }
        for (final item in rows(search['animethemes'])) {
          theme(item);
        }
        for (final item in rows(search['anime'])) {
          anime(item);
        }
        more = search.values.any((v) => rows(v).length == 6);
      case MusicView.anime:
        final item = require('anime');
        anime(item);
        more = rows(item['animethemes']).length == 32;
      case MusicView.artist:
        final performances = rows(require('artist')['performances']);
        for (final perf in performances.whereType<Map<Object?, Object?>>()) {
          song(perf['song']);
        }
        more = performances.length == 12;
      case MusicView.studio:
      case MusicView.series:
        final section = require(query.view.name)['anime'];
        if (section is! Map) throw const FormatException('Missing anime');
        final info = section['pageInfo'];
        for (final work in rows(section['nodes'])) {
          anime(work);
        }
        if (info is Map && info['hasNextPage'] == true) {
          cursor = AnimeTheme.text(info['endCursor']);
          more = cursor != null;
        }
      case MusicView.playlist:
        final list = require('playlist');
        if (list['visibility'] != 'PUBLIC') {
          throw const FormatException('Playlist not public');
        }
        final entries = rows(list['tracks']);
        for (final row in entries.whereType<Map<Object?, Object?>>()) {
          final e = row['animethemeentry'];
          if (e is! Map || e['animetheme'] is! Map) continue;
          theme({
            ...e['animetheme'] as Map,
            'animethemeentries': [e],
          });
        }
        more = entries.length == 16;
    }
    if (tracks.isEmpty &&
        links.isEmpty &&
        rows(payload is Map ? payload['errors'] : null).isNotEmpty) {
      throw const FormatException('No usable public results');
    }
    return MusicPage(
      tracks: List.unmodifiable(tracks.values),
      links: List.unmodifiable(links.values),
      more: more,
      cursor: cursor,
    );
  }
}

class MusicCatalogCancelled implements Exception {
  const MusicCatalogCancelled();
}
