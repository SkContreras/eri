import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/detail_release_presentation.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';

ExtensionEpisodeGroup episodes(String title, int count, {int? season}) =>
    ExtensionEpisodeGroup(
      title: title,
      seasonNumber: season,
      urls: [
        for (var n = 1; n <= count; n++)
          ExtensionEpisode(name: 'Episodio $n', url: '/$title/$n'),
      ],
    );

OfficialInstallment release(
  int id,
  String title,
  String date, {
  Set<int> pre = const {},
  Set<int> next = const {},
}) => OfficialInstallment(
  id: id,
  title: title,
  aliases: [title],
  format: 'TV',
  count: 12,
  date: date,
  finished: true,
  prequels: pre,
  sequels: next,
  related: const {},
  cover: 'https://images.example.org/$id.jpg',
  backdrop: 'https://images.example.org/$id-banner.jpg',
  description: 'Story $id',
  durationSeconds: 1440,
);

TMDBDetail metadata({Map<int, int> counts = const {1: 12, 2: 12}}) =>
    TMDBDetail(
      id: 9,
      mediaType: 'tv',
      title: 'Localized Anime',
      originalTitle: '日本語',
      alternativeTitles: const ['Anime'],
      cover: '/series.jpg',
      backdrop: '/series-banner.jpg',
      overview: 'Series synopsis',
      genres: const [],
      languages: const [],
      images: const [],
      status: 'Ended',
      casts: const [],
      releaseDate: '2024-01-10',
      runtime: 24,
      seasonNumbers: counts.keys.toList(),
      seasonEpisodeCounts: counts,
      seasonAirDates: const {1: '2024-01-10', 2: '2025-01-10'},
      seasonTitles: const {1: 'Season 1', 2: 'New arc'},
      seasonCovers: const {1: '/first.jpg', 2: '/second.jpg'},
      seasonOverviews: const {2: 'Second-season synopsis'},
    );

void main() {
  test(
    'selected official release changes artwork and identity without changing source',
    () {
      final a = release(1, 'Anime', '2024-01-10', next: {2});
      final b = release(2, 'Anime Season 2', '2025-01-10', pre: {1});
      final graph = OfficialAnimeStructure.build(a, [a, b]);
      final source = ExtensionDetail(
        title: 'Anime',
        cover: 'https://source.example.org/first.jpg',
        headers: const {'Referer': 'https://source.example.org/'},
        episodes: [episodes('Episodes', 12)],
      );
      final value = DetailReleasePresentation.resolve(
        detail: source,
        structure: graph,
        tmdb: metadata(),
        activeReleaseId: 2,
      );
      expect(value.aniListId, 2);
      expect(value.title, 'Anime Season 2');
      expect(value.cover, 'https://images.example.org/2.jpg');
      expect(value.backdrop, 'https://images.example.org/2-banner.jpg');
      expect(value.overview, 'Second-season synopsis');
      expect(
        (value.year, value.episodeCount, value.durationSeconds),
        (2025, 12, 1440),
      );
      expect(value.coverHeaders, isNull);
      expect(value.backdropHeaders, isNull);
      expect(source.title, 'Anime');
    },
  );

  test('a verified original season slice selects its own release', () {
    final a = release(1, 'Anime', '2024-01-10', next: {2});
    final b = release(2, 'Anime Season 2', '2025-01-10', pre: {1});
    final graph = OfficialAnimeStructure.build(a, [a, b]);
    final source = ExtensionDetail(
      title: 'Anime',
      episodes: [episodes('Season 1', 12), episodes('Season 2', 12)],
    );
    final meta = metadata();
    final slice = SeasonResolver.resolve(source, meta)[1];
    expect(slice.artworkOffset, 0);
    final value = DetailReleasePresentation.resolve(
      detail: source,
      tmdb: meta,
      structure: graph,
      slice: slice,
      fallbackAniListId: 1,
    );
    expect(value.aniListId, 2);
    expect(value.title, 'Anime Season 2');
  });

  test('one TMDB season containing two cours does not guess an AniList ID', () {
    final a = release(1, 'Anime', '2024-01-10', next: {2});
    final b = release(2, 'Anime Part 2', '2024-07-10', pre: {1});
    final graph = OfficialAnimeStructure.build(a, [a, b]);
    final source = ExtensionDetail(
      title: 'Anime',
      episodes: [episodes('Episodes', 24)],
    );
    final meta = metadata(counts: const {1: 24});
    expect(graph.placements(meta).length, 2);
    final slice = SeasonResolver.resolve(source, meta).single;
    final value = DetailReleasePresentation.resolve(
      detail: source,
      tmdb: meta,
      structure: graph,
      slice: slice,
      fallbackAniListId: 1,
    );
    expect(value.aniListId, isNull);
    final explicit = DetailReleasePresentation.resolve(
      detail: source,
      tmdb: meta,
      structure: graph,
      activeReleaseId: 2,
    );
    expect(explicit.aniListId, 2);
  });

  test('legacy source season uses its TMDB poster, title and synopsis', () {
    final source = ExtensionDetail(
      title: 'Anime',
      cover: 'https://source.example.org/first.jpg',
      headers: const {'Referer': 'https://source.example.org/'},
      episodes: [episodes('Season 1', 12), episodes('Season 2', 12)],
    );
    final meta = metadata();
    final slice = SeasonResolver.resolve(source, meta)[1];
    final value = DetailReleasePresentation.resolve(
      detail: source,
      tmdb: meta,
      slice: slice,
      fallbackAniListId: 1,
    );
    expect(value.title, 'Anime · New arc');
    expect(value.cover, endsWith('/second.jpg'));
    expect(value.coverHeaders, isNull);
    expect(value.overview, 'Second-season synopsis');
    expect(value.aniListId, isNull);
  });

  test(
    'a known season can update its poster while its cour offset stays unknown',
    () {
      final source = ExtensionDetail(
        title: 'Anime Season 2 Part 2',
        cover: 'https://source.example.org/first.jpg',
        episodes: [episodes('Episodes', 12)],
      );
      final meta = metadata(counts: const {1: 12, 2: 24});
      final slice = SeasonResolver.resolve(source, meta).single;
      expect(slice.artworkOffset, isNull);
      final value = DetailReleasePresentation.resolve(
        detail: source,
        tmdb: meta,
        slice: slice,
      );
      expect(value.cover, endsWith('/second.jpg'));
      expect(value.aniListId, isNull);
    },
  );

  test(
    'a manually linked single release remains usable without online structure',
    () {
      final source = ExtensionDetail(
        title: 'Anime Season 2',
        episodes: [episodes('Episodes', 12)],
      );
      final slice = SeasonSlice(
        group: 0,
        indices: List.generate(12, (i) => i),
        season: 2,
      );
      expect(
        DetailReleasePresentation.resolve(
          detail: source,
          slice: slice,
          fallbackAniListId: 52,
        ).aniListId,
        52,
      );
      final partial = SeasonSlice(group: 0, indices: [0, 1], season: 1);
      expect(
        DetailReleasePresentation.resolve(
          detail: source,
          slice: partial,
          fallbackAniListId: 52,
        ).aniListId,
        isNull,
      );
    },
  );

  test(
    'season and alternative-title data survive API parsing and disk roundtrip',
    () {
      final result = TmdbApi.detailFromResponse(9, 'tv', {
        'id': 9,
        'name': 'Localized Anime',
        'original_name': '日本語',
        'alternative_titles': {
          'results': [
            {'title': 'Anime'},
            {'title': 17},
          ],
        },
        'seasons': [
          {
            'season_number': 1,
            'name': 'First arc',
            'poster_path': '/one.jpg',
            'overview': 'First synopsis',
            'episode_count': 12,
            'air_date': '2024-01-10',
          },
          {
            'season_number': 2,
            'name': 'Second arc',
            'poster_path': '/two.jpg',
            'overview': 'Second synopsis',
            'episode_count': 12,
            'air_date': '2025-01-10',
          },
        ],
      });
      final decoded = TMDBDetail.fromJson(
        jsonDecode(jsonEncode(result)) as Map<String, dynamic>,
      );
      expect(decoded.alternativeTitles, ['Anime']);
      expect(decoded.seasonCovers, {1: '/one.jpg', 2: '/two.jpg'});
      expect(decoded.seasonTitles[2], 'Second arc');
      expect(decoded.seasonOverviews[2], 'Second synopsis');
      final source = ExtensionDetail(
        title: 'Anime',
        episodes: [episodes('Season 2', 12)],
      );
      // Localized/original TMDB names alone cannot match the source's romaji name.
      expect(SeasonResolver.resolve(source, decoded).single.artworkOffset, 0);
      expect(
        () => TmdbApi.detailFromResponse(9, 'tv', {'id': 10}),
        throwsStateError,
      );
    },
  );

  test('release parser keeps per-release art and bounded duration', () {
    final row = OfficialInstallment.decode({
      'id': 52,
      'isAdult': false,
      'format': 'TV',
      'status': 'FINISHED',
      'title': {'romaji': 'Anime Season 2'},
      'episodes': 12,
      'duration': 24,
      'description': 'Second story',
      'coverImage': {
        'large': 'https://example.org/large.jpg',
        'extraLarge': 'https://example.org/extra.jpg',
      },
      'bannerImage': 'https://example.org/banner.jpg',
    })!;
    expect(row.cover, 'https://example.org/extra.jpg');
    expect(row.backdrop, 'https://example.org/banner.jpg');
    expect(row.description, 'Second story');
    expect(row.durationSeconds, 1440);
  });
}
