import 'dart:async';
import 'package:jiruhub/data/services/detail_metadata_identity.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/detail_cover_hash.dart';
import 'package:jiruhub/data/services/detail_crosswalk.dart';
import 'package:jiruhub/data/services/detail_ranking.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/views/dialogs/episode_equivalences.dart';
import 'package:jiruhub/views/widgets/detail/detail_matches.dart';

OfficialInstallment release(
  int id,
  String title, {
  int count = 4,
  String date = '2020-01-01',
  Set<int> pre = const {},
  Set<int> next = const {},
}) => OfficialInstallment(
  id: id,
  malId: id,
  title: title,
  aliases: [title],
  format: 'TV',
  count: count,
  date: date,
  finished: true,
  prequels: pre,
  sequels: next,
  related: const {},
);
TMDBDetail metadata(String date) => TMDBDetail(
  id: 140,
  mediaType: 'tv',
  title: 'Series',
  originalTitle: 'Series',
  cover: '',
  genres: [],
  languages: [],
  images: [],
  status: 'Ended',
  casts: [],
  releaseDate: date,
  runtime: 24,
  seasonNumbers: [1],
  seasonEpisodeCounts: {1: 4},
  seasonAirDates: {1: date},
);
ExtensionEpisodeGroup episodes(String label, List<String> numbers) =>
    ExtensionEpisodeGroup(
      title: label,
      urls: [
        for (final n in numbers) ExtensionEpisode(name: n, url: '/$label/$n'),
      ],
    );
void main() {
  final first = release(1, 'Series', count: 2, next: {2});
  final part = release(
    2,
    'Series Part 2',
    count: 2,
    pre: {1},
    date: '2020-07-02',
  );
  final graph = OfficialAnimeStructure.build(first, [part]);
  test(
    'TMDB search waits for official evidence, stored bindings run immediately and superseded lookups stop',
    () async {
      for (final saved in [true, false]) {
        for (final current in [true, false]) {
          final ready = Completer<void>();
          final calls = <String>[];
          final done = DetailMetadataIdentity.enrich(
            saved: saved,
            official: () async {
              await ready.future;
              calls.add('root');
            },
            stored: () async {
              calls.add('stored');
            },
            search: () async {
              calls.add('search');
            },
            current: () => current,
          );
          expect(calls, saved ? ['stored'] : <String>[]);
          ready.complete();
          await done;
          expect(calls, [
            if (saved) 'stored',
            'root',
            if (!saved && current) 'search',
          ]);
        }
      }
      expect(DetailMetadataIdentity.usesUnifiedCatalog(android: true), isTrue);
      expect(DetailMetadataIdentity.usesUnifiedCatalog(android: true, tv: true), isFalse);
      expect(DetailMetadataIdentity.usesUnifiedCatalog(android: false), isTrue);
    },
  );
  test(
    'extension detail round-trips optional evidence and accepts legacy data',
    () {
      final detail = ExtensionDetail.fromJson({
        'title': 'Title',
        'releaseDate': '2021-02-29',
        'year': 2021,
        'altTitles': [' Title 2 ', 'Title 2', null],
        'format': 'TV',
        'status': 'FINISHED',
        'anilistId': 20,
        'malId': 20,
        'episodeCount': 12,
      });
      final copy = ExtensionDetail.fromJson(
        jsonDecode(jsonEncode(detail)) as Map<String, dynamic>,
      );
      expect(copy.premiere, '2021');
      expect(copy.altTitles, ['Title 2']);
      expect(
        (
          copy.status,
          copy.format,
          copy.anilistId,
          copy.malId,
          copy.episodeCount,
        ),
        ('FINISHED', 'TV', 20, 20, 12),
      );
      expect(ExtensionDetail.fromJson({'title': 'Old'}).altTitles, isEmpty);
    },
  );
  test('clean fansub tags, keep years, format, emphasis, season and part', () {
    final row = release(
      1,
      'Hunter x Hunter Season 2 Part 2',
      date: '2024-01-01',
    );
    for (final name in ['II', '2nd Season', 'Temporada 2', 'Season 2']) {
      expect(
        row.exactTitle(
          '[Latino] Hunter × Hunter $name Parte 2 (2024) [HD] (TV) (Sub Español) [BD] [1080p] (Dual Audio)',
        ),
        isTrue,
        reason: name,
      );
    }
    expect(row.exactTitle('Hunter × Hunter II Part 1'), isFalse);
    expect(row.exactTitle('Hunter × Hunter II Part 2 Movie'), isFalse);
    expect(release(1, 'Series!').exactTitle('Series!! [HD]'), isFalse);
    expect(
      AnimeTitleEvidence.variant('Series XII'),
      AnimeTitleEvidence.variant('Series Season 12'),
    );
    expect(AnimeTitleEvidence.variant('Series [OVA]'), contains('ova'));
  });
  test(
    'homonyms require a winning margin, trusted artwork wins but source ID alone cannot',
    () {
      final rows = [
        release(1, 'Series'),
        release(2, 'Series', count: 6, date: '2021-01-01'),
      ];
      OfficialInstallment? pick(ExtensionDetail d, {int? artwork}) =>
          DetailRanking.decide(DetailRanking.rank(rows, d, artworkId: artwork));
      expect(pick(ExtensionDetail(title: 'Series')), isNull);
      expect(pick(ExtensionDetail(title: 'Series', anilistId: 2)), isNull);
      expect(pick(ExtensionDetail(title: 'Series', year: 2021))?.id, 2);
      expect(pick(ExtensionDetail(title: 'Series'), artwork: 1)?.id, 1);
      expect(
        pick(
          ExtensionDetail(title: 'Alias', altTitles: ['Series'], year: 2021),
        )?.id,
        2,
      );
      expect(pick(ExtensionDetail(title: 'Series', format: 'MOVIE')), isNull);
      expect(
        pick(ExtensionDetail(title: 'Series', anilistId: 2), artwork: 1),
        isNull,
      );
    },
  );
  test('decode AniList-only metadata', () {
    final row = OfficialInstallment.decode({
      'id': 21,
      'title': {'romaji': 'Series'},
      'format': 'TV',
      'isAdult': false,
      'averageScore': 92,
      'genres': ['Drama', 'Drama'],
      'studios': {
        'nodes': [
          {'name': 'Studio X'},
        ],
      },
    });
    expect(row?.averageScore, 92);
    expect(row?.genres, ['Drama']);
    expect(row?.studios, ['Studio X']);
  });
  test('TMDB ignores incompatible media, live action and wrong years', () {
    Map<String, Object> item(int id, String type, int genre, String date) => {
      'id': id,
      'media_type': type,
      'name': 'Series',
      'genre_ids': [genre],
      'first_air_date': date,
      'release_date': date,
    };
    final rows = [
      item(1, 'tv', 16, '2001-04-01'),
      item(2, 'tv', 16, '2019-04-02'),
      item(3, 'movie', 16, '2019-04-02'),
      item(4, 'tv', 18, '2019-04-02'),
    ];
    expect(
      TmdbApi.rankAnime(
        rows,
        ['Series'],
        format: 'TV',
        date: '2019-04-03',
      ).single.id,
      2,
    );
    expect(TmdbApi.rankAnime(rows, ['Series'], format: 'MOVIE').single.id, 3);
    expect(TmdbApi.rankAnime(rows, ['Series'], format: 'TV'), hasLength(2));
  });
  test(
    'dates allow two days including new year but never three or an invalid date',
    () {
      for (final date in ['2019-12-30', '2020-01-03']) {
        expect(graph.placements(metadata(date))[2]?.firstEpisode, 3);
      }
      expect(graph.placements(metadata('2020-01-04')), isEmpty);
      expect(
        AnimeTitleEvidence.samePremiere('2020-02-31', '2020-03-02'),
        isFalse,
      );
    },
  );
  test(
    'walk past 12 installments, including a reciprocal title change',
    () async {
      final rows = {
        for (var i = 1; i <= 18; i++)
          i: release(
            i,
            i == 1 ? 'Original' : 'New name Season $i',
            date: '${2000 + i}-02-01',
            pre: ifSet(i > 1, i - 1),
            next: ifSet(i < 18, i + 1),
          ),
      };
      final result = await OfficialSeriesLoader.load(
        rows[12]!,
        (id) async => rows[id],
        current: () => true,
      );
      expect(result.releases, hasLength(18));
      expect(result.complete, isTrue);
      expect(result.root.id, 1);
      final other = release(2, 'New name', date: '2021-01-01', pre: {1});
      expect(OfficialAnimeStructure.build(first, [other]).absoluteSeasonEnds, [
        2,
        6,
      ]);
    },
  );
  test('mixed zero, recaps and absolute lists preserve the source index', () {
    final rows = [
      release(1, 'Series', count: 2, next: {2}),
      release(2, 'Series Season 2', count: 2, date: '2021-01-01', pre: {1}),
    ];
    final detail = ExtensionDetail(
      title: 'Series',
      episodes: [
        episodes('Sub', ['0', '1', '2', '2.5 (Recap)', '3', '4']),
      ],
    );
    final catalog = UnifiedEpisodeCatalog.build(
      OfficialAnimeStructure.build(rows.first, rows),
      null,
      [
        CatalogSourceDetail(
          package: 'a',
          version: '1',
          name: 'a',
          url: '/s',
          detail: detail,
        ),
      ],
    );
    expect(
      catalog.episodeFor((releaseId: 2, number: 1))!.destinations.single.index,
      4,
    );
    expect(
      SeasonResolver.resolve(
        detail,
        metadata('2020-01-01'),
      ).where((s) => s.season == 1).single.indices,
      [1, 2, 4, 5],
    );
  });
  test(
    'split source parts restart at 1, preserve indices and reject overlaps',
    () {
      final detail = ExtensionDetail(
        title: 'Series',
        episodes: [
          episodes('Part 1', ['1', '2']),
          episodes('Part 2', ['1', '2']),
        ],
      );
      final series = OfficialAnimeStructure.build(release(1, 'Series'), []);
      final catalog = UnifiedEpisodeCatalog.build(series, null, [
        CatalogSourceDetail(
          package: 'a',
          version: '1',
          name: 'a',
          url: '/s',
          detail: detail,
        ),
      ]);
      final ep = catalog
          .episodeFor((releaseId: 1, number: 3))!
          .destinations
          .single;
      expect((ep.group, ep.index), (1, 0));
      expect(SeasonResolver.courOffsets(detail, 5), isEmpty);
      expect(
        SeasonResolver.courOffsets(
          ExtensionDetail(
            title: 'Series',
            episodes: [
              episodes('Part 1', ['1', '2']),
              episodes('Part 1', ['1', '2']),
            ],
          ),
          4,
        ),
        isEmpty,
      );
    },
  );
  test('dHash requires distinctive images and a wide lead', () {
    final hash = DetailCoverHash.hash([
      for (var i = 0; i < 72; i++) (i % 2) * 255,
    ]);
    expect(hash, isNotNull);
    expect(DetailCoverHash.hash(List.filled(72, 12)), isNull);
    expect(DetailCoverHash.closest(hash, [hash! ^ 3, ~hash]), 0);
    expect(DetailCoverHash.closest(hash, [hash, hash ^ 1]), isNull);
    expect(DetailCoverHash.closest(hash, [null, hash]), isNull);
  });
  test(
    'crosswalk handles movie/tv namespaces, ambiguity and exact links',
    () async {
      Map<String, Object> ids(int t) => {
        'type': 'MOVIE',
        'anilist_id': 1,
        'mal_id': 2,
        'anidb_id': 3,
        'themoviedb_id': {
          'movie': [t],
        },
      };
      expect(DetailCrosswalk.parse([ids(4)])[1]?.tmdb, -4);
      expect(
        () => DetailCrosswalk.parse([ids(4), ids(8)]),
        throwsFormatException,
      );
      expect(
        (await DetailCrosswalk.lookup(release(20, 'Naruto')))?.tmdb,
        46260,
      );
    },
  );
  test('extension upgrades must still match the release title', () {
    final row = {'sourceTitle': 'Series II [Latino]', 'title': 'Series'};
    expect(
      UnifiedCatalogStore.matchesFreshTitle(row, 'Series Season 2 [HD]'),
      isTrue,
    );
    expect(UnifiedCatalogStore.matchesFreshTitle(row, 'Series'), isFalse);
    expect(UnifiedCatalogStore.matchesFreshTitle(row, null), isFalse);
  });
  testWidgets('narrow conflict cards select the intended ID in one tap', (
    tester,
  ) async {
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: DetailMatches(
              anime: [first, part],
              tmdb: const [],
              selectAnime: (id) => selected = id,
              selectTmdb: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('choose-AniList-2')));
    expect(selected, 2);
    expect(tester.takeException(), isNull);
  });
  testWidgets('visual editor rejects overlaps and can reset to automatic', (
    tester,
  ) async {
    List<OfficialEpisodeEquivalence>? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodeEquivalences(
            graph: graph,
            tmdb: metadata('2020-01-01'),
            initial: [
              for (final i in [1, 2])
                OfficialEpisodeEquivalence(
                  anilistId: i,
                  tmdbId: 140,
                  season: 1,
                  firstEpisode: 1,
                  count: 2,
                ),
            ],
            save: (rows) async {
              saved = rows;
              return true;
            },
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Reset'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(saved, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

Set<int> ifSet(bool test, int n) => test ? {n} : {};
