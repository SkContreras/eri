import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/music_discovery.dart';
import 'package:jiruhub/data/providers/music_catalog.dart';
import 'package:jiruhub/data/services/music_playlists.dart';
import 'package:jiruhub/models/anime_theme.dart';

Map<String, Object?> _work({
  bool nsfw = false,
  bool spoiler = false,
  bool withId = true,
}) => {
  'slug': 'coast',
  'year': 2026,
  'season': 'FALL',
  'title': {'romaji': 'Coast'},
  'resources': {
    'nodes': [
      if (withId) {'site': 'ANILIST', 'external_id': 5},
    ],
  },
  'series': {
    'nodes': [
      {'slug': 'horizon', 'name': 'Horizon'},
    ],
  },
  'studios': {
    'nodes': [
      {'slug': 'light', 'name': 'Light'},
    ],
  },
  'animethemes': [
    {
      'id': 7,
      'slug': 'ED1',
      'type': 'ED',
      'song': {
        'id': 24,
        'title': {'romaji': 'Sunset'},
        'performances': [
          {
            'artist': {
              'name': {'main': 'Duo', 'native': 'デュオ'},
              'slug': 'duo',
            },
          },
        ],
      },
      'animethemeentries': [
        {
          'id': 44,
          'episodes': '2–8',
          'nsfw': nsfw,
          'spoiler': spoiler,
          'videos': {
            'nodes': [
              {
                'link': 'https://v.animethemes.moe/ed.webm',
                'audio': {'link': 'https://a.animethemes.moe/ed.ogg'},
              },
            ],
          },
        },
      ],
    },
  ],
};
const _fall = MusicQuery(
  MusicView.season,
  season: (year: 2026, season: 'FALL'),
);
Map<String, Object?> _page(Object? work) => {
  'data': {
    'animePagination': {
      'paginatorInfo': {'hasMorePages': true},
      'data': [work],
    },
  },
};

class _Adapter implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  final gate = Completer<void>();
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    await gate.future;
    return ResponseBody.fromString(
      jsonEncode(_page(_work())),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Requests extends MusicCatalog {
  final calls =
      <({MusicQuery query, CancelToken token, Completer<MusicPage> next})>[];
  @override
  Future<MusicPage> fetch(
    MusicQuery query, {
    required CancelToken cancel,
    int page = 1,
    String? cursor,
    bool refresh = false,
  }) {
    final next = Completer<MusicPage>();
    calls.add((query: query, token: cancel, next: next));
    return next.future;
  }
}

AnimeTheme _song(
  int i, {
  int? song,
  String? artist,
  String? anime,
  String? studio,
}) => AnimeTheme(
  id: '$i',
  aniListId: null,
  entryId: i,
  slug: 'OP1',
  title: 'Track $i',
  songId: song ?? i,
  type: 'OP',
  audioUrl: 'https://a.animethemes.moe/$i.ogg',
  pageUrl: 'https://animethemes.moe/anime/${anime ?? i}/OP1',
  artistLinks: [
    if (artist != null) MusicEntity(MusicEntityType.artist, artist, 'Artist'),
  ],
  studios: [
    if (studio != null) MusicEntity(MusicEntityType.studio, studio, 'Studio'),
  ],
  season: 'SPRING',
);

void main() {
  test(
    'specific episodes exclude open ranges, multi-episode uses and specials',
    () {
      int? specific(String text) => AnimeTheme(
        id: '1',
        aniListId: 1,
        slug: 'IN',
        title: 'Test',
        episodes: text,
      ).specificEpisode;
      expect(specific('07'), 7);
      expect(specific('8 – 8'), 8);
      for (final value in [
        '1-',
        '1-3',
        '4,5',
        '0',
        '1.5',
        'OVA 4',
        'ED2',
        '',
      ]) {
        expect(specific(value), isNull, reason: value);
      }
    },
  );
  test('supported artwork takes priority over AVIF and untrusted URLs', () {
    const cover = 'https://animethemes.moe/anime/large-cover/1.jpg';
    expect(
      AnimeTheme.selectArtwork([
        {'facet': 'BANNER', 'link': 'https://invalid.example/art.png'},
        {
          'facet': 'SMALL_COVER',
          'link': 'https://animethemes.moe/anime/cover.avif',
        },
        {'facet': 'LARGE_COVER', 'link': cover},
      ]),
      cover,
    );
  });
  test(
    'related performance credit variants do not duplicate the same recording',
    () {
      AnimeTheme song(int id, String title, String artist) => AnimeTheme(
        id: '$id',
        aniListId: 23,
        songId: id,
        type: 'OP',
        slug: 'OP$id',
        title: title,
        audioUrl: 'https://a.animethemes.moe/$id.ogg',
        artists: [artist],
      );
      final result = rankRelated(song(1, 'Ember', 'sumika'), [
        song(2, 'Ember', 'sumika'),
        song(3, 'Fiction', 'sumika'),
        song(4, 'fiction ', 'Sumika'),
        song(5, 'Fiction', 'Different'),
      ]);
      expect(result.map((e) => e.id), ['3', '5']);
    },
  );
  test(
    'a shared theme opens by its public ID and respects content filters',
    () {
      MusicPage lookup(String id, {bool nsfw = false, bool spoiler = false}) {
        final anime = _work(nsfw: nsfw, spoiler: spoiler);
        final theme = (anime.remove('animethemes') as List).single as Map;
        return MusicCatalog.parse(MusicQuery(MusicView.track, value: id), {
          'data': {
            'animethemePagination': {
              'data': [
                {...theme, 'anime': anime},
              ],
            },
          },
        }, allowNsfw: false);
      }

      expect(lookup('7').tracks.single.title, 'Sunset');
      expect(lookup('24').tracks, isEmpty);
      expect(lookup('44').tracks, isEmpty);
      expect(lookup('7', nsfw: true).tracks, isEmpty);
      expect(lookup('7', spoiler: true).tracks, isEmpty);
    },
  );
  test('seasons use the calendar and previous season crosses the year', () {
    expect(musicSeason(DateTime(2026, 12, 31)), _fall.season);
    expect(shiftSeason(_fall.season!, 1), (year: 2027, season: 'WINTER'));
    expect(shiftSeason((year: 2026, season: 'WINTER'), -1), (
      year: 2025,
      season: 'FALL',
    ));
    expect(musicSeason(DateTime(2025, 6, 30)).season, 'SPRING');
    expect(musicSeason(DateTime(2025, 7, 1)).season, 'SUMMER');
  });
  test(
    'only safe catalog entries survive, with artist, studio, series and season intact',
    () {
      final selected = MusicCatalog.parse(
        _fall,
        _page(_work(withId: false)),
        allowNsfw: false,
      );
      final item = selected.tracks.single;
      expect(selected.more, isTrue);
      expect(item.aniListId, isNull);
      expect(item.entryId, 44);
      expect(item.playable, isTrue);
      expect(item.anime?.slug, 'coast');
      expect(item.artists, ['Duo']);
      final restored = AnimeTheme.fromJson(item.toJson(), allowNsfw: false)!;
      expect(restored.artistLinks.single.slug, 'duo');
      expect(restored.artistLinks.single.subtitle, 'デュオ');
      expect(restored.series.single.slug, 'horizon');
      expect(restored.studios.single.slug, 'light');
      expect(restored.season, 'FALL');
      expect(restored.songId, 24);
      expect(
        MusicCatalog.parse(
          _fall,
          _page(_work(nsfw: true)),
          allowNsfw: false,
        ).tracks,
        isEmpty,
      );
      expect(
        MusicCatalog.parse(
          _fall,
          _page(_work(spoiler: true)),
          allowNsfw: true,
        ).tracks,
        isEmpty,
      );
      expect(
        MusicCatalog.parse(
          _fall,
          _page(_work(nsfw: true)),
          allowNsfw: true,
        ).tracks.single.aniListId,
        5,
      );
      expect(
        MusicCatalog.parse(
          _fall,
          _page({..._work(), 'year': 1990}),
          allowNsfw: true,
        ).tracks,
        isEmpty,
      );
      expect(
        MusicEntity.read(MusicEntityType.artist, {
          'slug': 'bad/x',
          'name': 'Artist',
        }),
        isNull,
      );
      expect(
        MusicEntity.read(MusicEntityType.playlist, {
          'id': '1',
          'name': 'Secret',
          'visibility': 'PRIVATE',
        }),
        isNull,
      );
      expect(
        () => MusicCatalog.parse(
          const MusicQuery(MusicView.playlist, value: '1'),
          {
            'data': {
              'playlist': {'visibility': 'UNLISTED', 'tracks': <Object?>[]},
            },
          },
          allowNsfw: false,
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'permission revocation and changes cannot revive responses, cached results or leaked cookies',
    () async {
      final adapter = _Adapter();
      var permitted = false, epoch = 1;
      final catalog = MusicCatalog(
        dio: Dio()..httpClientAdapter = adapter,
        permitted: () => permitted,
        epoch: () => epoch,
        allowNsfw: () => false,
      );
      addTearDown(catalog.dispose);
      Future<MusicPage> fetch() => catalog.fetch(_fall, cancel: CancelToken());
      await expectLater(fetch(), throwsA(isA<MusicCatalogCancelled>()));
      expect(adapter.calls, isEmpty);
      permitted = true;
      final late = fetch();
      for (var i = 0; i < 15 && adapter.calls.isEmpty; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(adapter.calls.single.uri.host, 'graphql.animethemes.moe');
      expect(
        adapter.calls.single.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('cookie')),
      );
      expect(adapter.calls.single.followRedirects, isFalse);
      epoch++;
      adapter.gate.complete();
      await expectLater(late, throwsA(isA<MusicCatalogCancelled>()));
      expect((await fetch()).tracks.single.key, 'entry:44');
      await fetch();
      expect(adapter.calls, hasLength(2));
      await expectLater(
        catalog.fetch(
          const MusicQuery(MusicView.studio, value: 'x{bad'),
          cancel: CancelToken(),
        ),
        throwsFormatException,
      );
      expect(adapter.calls, hasLength(2));
    },
  );
  test(
    'new page cancels previous search, pagination deduplicates and discards stale results',
    () async {
      final requests = _Requests(), store = MusicDiscovery(requests);
      addTearDown(store.dispose);
      final slow = store.open(_fall);
      const term = MusicQuery(MusicView.search, value: 'Duo');
      final fast = store.open(term);
      expect(requests.calls.first.token.isCancelled, isTrue);
      requests.calls[1].next.complete(
        MusicPage(tracks: [_song(2)], more: true),
      );
      await fast;
      requests.calls.first.next.complete(MusicPage(tracks: [_song(1)]));
      await slow;
      expect(store.result.tracks.single.id, '2');
      final extra = store.open(term, more: true);
      requests.calls.last.next.complete(
        MusicPage(tracks: [_song(2), _song(3)]),
      );
      await extra;
      expect(store.result.tracks.map((t) => t.id), ['2', '3']);
      expect(store.result.more, isFalse);
    },
  );
  test(
    'related results prioritize shared artists and works and do not repeat a song',
    () async {
      final seed = _song(1, artist: 'duo', studio: 'light', anime: 'coast');
      final items = [
        _song(2, studio: 'light'),
        _song(3, anime: 'coast'),
        _song(4, artist: 'duo'),
        _song(5, artist: 'duo', song: 1),
        _song(6, artist: 'duo', song: 4),
        seed,
      ];
      expect(rankRelated(seed, items).map((t) => t.id), ['4', '3', '2']);
      final requests = _Requests(), store = MusicDiscovery(requests);
      addTearDown(store.dispose);
      final slow = store.focus(seed, items);
      expect(requests.calls.first.query.value, 'duo');
      final fast = store.focus(_song(8, artist: 'trio'), []);
      expect(requests.calls.first.token.isCancelled, isTrue);
      requests.calls.first.next.complete(MusicPage(tracks: [seed]));
      await slow;
      requests.calls[1].next.complete(
        MusicPage(tracks: [_song(9, artist: 'trio')]),
      );
      await Future<void>.delayed(Duration.zero);
      requests.calls.last.next.complete(const MusicPage());
      await fast;
      expect(store.details?.id, '8');
      expect(store.related.single.id, '9');
      store.clear();
      expect(store.details, isNull);
      expect(store.related, isEmpty);
    },
  );
  test(
    'playlist writes are ordered, reversible and independent of favorites',
    () async {
      final temp = await Directory.systemTemp.createTemp('eri-lists-');
      final box = await Hive.openBox<dynamic>('lists', path: temp.path);
      addTearDown(() async {
        await box.close();
        await temp.delete(recursive: true);
      });
      final playlists = MusicPlaylists(box);
      await playlists.create(
        'Mis  temas',
        tracks: [_song(1), _song(2), _song(2)],
      );
      await Future.wait([
        playlists.add('Mis temas', _song(2)),
        playlists.add('Mis temas', _song(3)),
      ]);
      await playlists.move('Mis temas', 'entry:3', 'entry:2');
      expect(playlists.read(allowNsfw: false)['Mis temas']!.map((t) => t.id), [
        '1',
        '3',
        '2',
      ]);
      await playlists.rename('Mis temas', 'Otra lista');
      await playlists.remove('Otra lista', 'entry:2');
      expect(
        MusicPlaylists(box).read(allowNsfw: false)['Otra lista']!.length,
        2,
      );
      await expectLater(playlists.create('Otra lista'), throwsFormatException);
      await playlists.delete('Otra lista');
      expect(playlists.read(allowNsfw: false), isEmpty);
    },
  );
}
