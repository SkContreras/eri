import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart';

class _Series {
  _Series({bool splitCour = false}) : tmdb = _metadata(splitCour) {
    first = _release(41, 'Test Story', '2023-04-01', next: {42});
    second = _release(
      42,
      splitCour ? 'Test Story Part 2' : 'Test Story Season 2',
      splitCour ? '2023-07-01' : '2024-04-01',
      pre: {41},
    );
    structure = OfficialAnimeStructure.build(first, [first, second]);
    detail = _detail(first);
    catalog = UnifiedEpisodeCatalog.build(structure, tmdb, [
      for (final release in [first, second])
        CatalogSourceDetail(
          package: 'test-source',
          version: '1',
          name: 'Test source',
          url: '/series/${release.id}',
          detail: _detail(release),
          releaseHint: release.id,
          verifiedRelease: true,
        ),
    ]);
  }

  late final OfficialInstallment first, second;
  late final OfficialAnimeStructure structure;
  late final ExtensionDetail detail;
  late final UnifiedEpisodeCatalog catalog;
  final TMDBDetail tmdb;
  static TMDBDetail _metadata(bool splitCour) => TMDBDetail(
    id: 123,
    mediaType: 'tv',
    title: 'Test Story',
    originalTitle: 'Test Story',
    cover: '',
    genres: const [],
    languages: const [],
    images: const [],
    status: 'Ended',
    casts: const [],
    releaseDate: '2023-04-01',
    runtime: 24,
    seasonNumbers: splitCour ? const [1] : const [1, 2],
    seasonEpisodeCounts: splitCour ? const {1: 4} : const {1: 2, 2: 2},
    seasonAirDates: splitCour
        ? const {1: '2023-04-01'}
        : const {1: '2023-04-01', 2: '2024-04-01'},
  );

  static OfficialInstallment _release(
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
    count: 2,
    date: date,
    finished: true,
    prequels: pre,
    sequels: next,
    related: const {},
    cover: 'https://images.example.org/$id-poster.jpg',
    backdrop: 'https://images.example.org/$id-banner.jpg',
    description: 'Story for release $id',
    durationSeconds: 1440,
  );

  static ExtensionDetail _detail(OfficialInstallment release) =>
      ExtensionDetail(
        title: release.title,
        cover: release.cover,
        episodes: [
          ExtensionEpisodeGroup(
            title: 'Episodes',
            urls: [
              for (var n = 1; n <= 2; n++)
                ExtensionEpisode(name: 'Episode $n', url: '/${release.id}/$n'),
            ],
          ),
        ],
      );
}

Widget _view(
  _Series series,
  ScrollController scroll, {
  Map<CanonicalEpisodeKey, EpisodeProgress> progress = const {},
  ValueChanged<int?>? releaseChanged,
  VoidCallback? musicSelected,
  Future<void> Function(CanonicalEpisode, SourcePreference)? play,
  DetailSeasonLoader? loadSeason,
  int dismissMusic = 0,
  UnifiedEpisodeCatalog? catalog,
  History? history,
  DetailPlay? playOriginal,
  Future<void> Function(int)? findSources,
  bool loading = false,
  CanonicalEpisodeKey? resumeEpisode,
}) => MaterialApp(
  home: Scaffold(
    body: AnimeDetailView(
      detail: series.detail,
      sourceName: 'Test source',
      scrollController: scroll,
      group: 0,
      onGroup: (_) {},
      onPlay: playOriginal ?? (_, __) {},
      favorite: false,
      onFavorite: () {},
      tmdb: series.tmdb,
      structure: series.structure,
      catalog: catalog ?? series.catalog,
      history: history,
      catalogLoading: loading,
      onFindSeasonSources: findSources,
      canonicalProgress: progress,
      resumeEpisode: resumeEpisode,
      onUnifiedPlay: play ?? (_, __) async {},
      loadSeason: loadSeason,
      animations: false,
      aniListId: series.first.id,
      onReleaseChanged: releaseChanged,
      onMusicSelected: musicSelected,
      musicSection: const Text('AUDIO QUEUE', key: ValueKey('test-music')),
      musicDismissEpoch: dismissMusic,
      loadExtras: () async => const DetailMediaExtras(),
    ),
  ),
);

void _desktop(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1500, 1100);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

String? _networkImageUrl(Image widget) {
  final provider = widget.image;
  final base = provider is ResizeImage ? provider.imageProvider : provider;
  return base is NetworkImage ? base.url : null;
}

Future<void> _selectSeason(
  WidgetTester tester,
  int season, {
  bool settle = true,
  int? release,
}) async {
  final dropdown = find.byKey(const ValueKey('detail-unified-season'));
  expect(dropdown, findsOneWidget);
  final options = tester
      .widget<DropdownButton<String>>(dropdown)
      .items!
      .where(
        (item) =>
            item.value?.startsWith('season:$season/release:') == true &&
            (release == null || item.value!.endsWith('release:$release')),
      )
      .toList();
  expect(options.length, 1);
  await tester.ensureVisible(dropdown);
  await tester.tap(dropdown);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  final row = find.byWidget(options.single.child).last;
  expect(find.descendant(of: row, matching: find.byType(Text)), findsOneWidget);
  await tester.tap(row);
  await tester.pump();
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 350));
  }
}

void main() {
  testWidgets('unified filters keep the watched control and the original episode key', (tester) async {
    _desktop(tester);
    final series = _Series();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final played = <CanonicalEpisodeKey>[];
    final watched = series.catalog.episodes.elementAt(1).key;
    await tester.pumpWidget(_view(series, scroll,
      progress: {watched: const EpisodeProgress(10, 10, completed: true)},
      play: (episode, _) async => played.add(episode.key),
    ));
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey('detail-banner')), findsOneWidget);
    await tap('detail-episode-options');
    await tap('filter-started');
    expect(find.text('detail.no-filter-results'), findsOneWidget);
    await tester.tap(find.text('detail.clear-episode-filter'));
    await tester.pumpAndSettle();
    await tap('filter-watched');
    await tap('detail-episode-options');
    expect(find.byKey(const ValueKey('episode-toggle-watched')), findsOneWidget);
    expect(find.byTooltip('Mark as unwatched'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey(watched)));
    expect(played, [watched]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Without a TV mapping long titles distinguish verified seasons and parts', (tester) async {
    _desktop(tester);
    for (final split in [false, true]) {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final series = _Series(splitCour: split);
      final catalog = UnifiedEpisodeCatalog.build(series.structure, null, [
        ...series.catalog.episodes.expand((ep) => ep.destinations.map((d) => d.source)).toSet(),
      ]);
      expect(series.structure.displaySeason(41), split ? isNull : 1);
      expect(series.structure.displaySeason(42), split ? isNull : 2);
      await tester.pumpWidget(_view(series, scroll, catalog: catalog));
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('detail-unified-season'));
      expect(menu, findsOneWidget);
      final text = find.descendant(of: menu, matching: find.byType(Text));
      expect(tester.widgetList<Text>(text).any((t) =>
          t.data?.startsWith(split ? '2023 · ' : 'S1 · ') == true), isTrue);
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.textContaining(split ? 'Part 2 · ' : 'S2 · '), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Closed selector mounts only the current season artwork', (tester) async {
    _desktop(tester);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final series = _Series();
    await tester.pumpWidget(_view(series, scroll));
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('detail-unified-season'));
    final posters = find.descendant(of: menu, matching: find.byType(DiscoverThumbnail,
        skipOffstage: false), skipOffstage: false);
    expect(tester.widgetList<DiscoverThumbnail>(posters).map((image) => image.url),
        [series.first.cover]);
    await _selectSeason(tester, 2);
    expect(tester.widgetList<DiscoverThumbnail>(posters).map((image) => image.url),
        [series.second.cover]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Next is scoped to the chosen release and respects explicit history', (tester) async {
    _desktop(tester);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final series = _Series();
    final played = <CanonicalEpisodeKey>[];
    Future<void> open(CanonicalEpisodeKey? explicit) async {
      await tester.pumpWidget(_view(series, scroll, resumeEpisode: explicit, progress: const {
        (releaseId: 41, number: 1): EpisodeProgress(60, 60, completed: true, savedAt: 2),
        (releaseId: 42, number: 1): EpisodeProgress(24, 60, savedAt: 10),
      }, play: (episode, _) async => played.add(episode.key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('detail-resume')));
    }
    await open(null);
    await open((releaseId: 41, number: 1));
    expect(played, [(releaseId: 41, number: 2), (releaseId: 41, number: 1)]);
    await tester.pumpWidget(const SizedBox());
  });

  for (final splitCour in [false, true]) {
    testWidgets(
      splitCour
          ? 'history from part one cannot replace the requested second part'
          : 'history from season one cannot replace the requested second season',
      (tester) async {
        _desktop(tester);
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        final series = _Series(splitCour: splitCour);
        final structure = OfficialAnimeStructure.build(
          series.second,
          [series.first, series.second],
        );
        final catalog = UnifiedEpisodeCatalog.build(structure, series.tmdb, [
          for (final release in [series.first, series.second])
            CatalogSourceDetail(
              package: 'test-source',
              version: '1',
              name: 'Test source',
              url: '/series/${release.id}',
              detail: _Series._detail(release),
              releaseHint: release.id,
              verifiedRelease: true,
            ),
        ]);
        final active = <int?>[];
        final played = <CanonicalEpisodeKey>[];
        await tester.pumpWidget(_view(
          series,
          scroll,
          catalog: catalog,
          progress: const {
            (releaseId: 41, number: 1): EpisodeProgress(17, 1495, savedAt: 200),
            (releaseId: 42, number: 2): EpisodeProgress(29, 1495, savedAt: 100),
          },
          releaseChanged: active.add,
          play: (episode, _) async { played.add(episode.key); },
        ));
        await tester.pumpAndSettle();
        expect(active, [42]);
        await tester.tap(find.byKey(const ValueKey('detail-resume')));
        expect(played, [(releaseId: 42, number: 2)]);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'changing season from history searches and plays the chosen release',
    (tester) async {
      _desktop(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final series = _Series();
      final initial = UnifiedEpisodeCatalog.build(
        series.structure,
        series.tmdb,
        [series.catalog.episodes.first.destinations.single.source],
      );
      final history = History()
        ..episodeGroupId = 0
        ..episodeId = 0
        ..episodeTitle = 'Episode 1'
        ..progress = '17'
        ..totalProgress = '1495';
      final requests = <int>[];
      final played = <CanonicalEpisodeKey>[];
      var originalPlays = 0;
      Widget view(UnifiedEpisodeCatalog catalog, {bool loading = false}) =>
          _view(
            series,
            scroll,
            catalog: catalog,
            history: history,
            loading: loading,
            progress: const {
              (releaseId: 41, number: 1): EpisodeProgress(
                17,
                1495,
                savedAt: 100,
              ),
            },
            playOriginal: (_, __) => originalPlays++,
            play: (episode, _) async => played.add(episode.key),
            findSources: (id) async => requests.add(id),
          );
      final hero = find.byKey(const ValueKey('detail-resume'));
      await tester.pumpWidget(view(initial));
      await tester.pumpAndSettle();
      await tester.tap(hero);
      expect(played, [(releaseId: 41, number: 1)]);

      await _selectSeason(tester, 2);
      expect(requests, [42]);
      expect(tester.widget<FilledButton>(hero).onPressed, isNull);
      expect(find.textContaining('0:17'), findsNothing);
      expect(find.textContaining('0/2'), findsOneWidget);

      await tester.pumpWidget(view(initial, loading: true));
      await tester.pump();
      expect(tester.widget<FilledButton>(hero).onPressed, isNull);
      await tester.pumpWidget(view(series.catalog));
      await tester.pumpAndSettle();
      await tester.ensureVisible(hero);
      await tester.tap(hero);
      expect(played, [(releaseId: 41, number: 1), (releaseId: 42, number: 1)]);
      expect(originalPlays, 0);
      expect(find.textContaining('0:17'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'chosen canonical season updates hero, music identity and resume target',
    (tester) async {
      _desktop(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final series = _Series();
      expect(series.catalog.sections.map((s) => s.id), [
        'season:1',
        'season:2',
      ]);
      expect(
        series.catalog.episodes.every((e) => e.destinations.isNotEmpty),
        isTrue,
      );
      final releases = <int?>[], musicRequests = <int?>[];
      final opened = <CanonicalEpisodeKey>[];
      final progress = <CanonicalEpisodeKey, EpisodeProgress>{
        (releaseId: 41, number: 2): const EpisodeProgress(
          120,
          1440,
          savedAt: 100,
        ),
        (releaseId: 42, number: 1): const EpisodeProgress(
          300,
          1440,
          savedAt: 200,
        ),
      };
      await tester.pumpWidget(
        _view(
          series,
          scroll,
          resumeEpisode: (releaseId: 42, number: 1),
          progress: progress,
          releaseChanged: releases.add,
          musicSelected: () => musicRequests.add(releases.last),
          play: (episode, _) async => opened.add(episode.key),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-title'))).data,
        series.second.title,
      );
      expect(releases.last, 42);
      expect(musicRequests, isEmpty);

      await _selectSeason(tester, 1);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-title'))).data,
        series.first.title,
      );
      expect(
        tester
            .widgetList<Cover>(find.byType(Cover))
            .any((c) => c.url == series.first.cover),
        isTrue,
      );
      expect(
        tester
            .widgetList<Cover>(find.byType(Cover))
            .any((c) => c.url == series.second.cover),
        isFalse,
      );
      expect(
        tester.widgetList<Image>(find.byType(Image)).map(_networkImageUrl),
        contains(series.first.backdrop),
      );
      expect(releases.last, 41);
      await tester.ensureVisible(find.byKey(const ValueKey('detail-resume')));
      await tester.tap(find.byKey(const ValueKey('detail-resume')));
      expect(opened.last, (releaseId: 41, number: 2));

      await tester.tap(find.byKey(const ValueKey('detail-tab-music')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('test-music')), findsOneWidget);
      expect(musicRequests, [41]);
      await tester.tap(find.byKey(const ValueKey('detail-tab-details')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('detail-tab-episodes')));
      await tester.pumpAndSettle();
      expect(musicRequests, [41]);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-title'))).data,
        series.first.title,
      );
      final selected = tester.widget<DropdownButton<String>>(
        find.byWidgetPredicate(
          (widget) =>
              widget is DropdownButton<String> &&
              widget.value == 'season:1/release:41',
        ),
      );
      expect(selected.value, 'season:1/release:41');

      await _selectSeason(tester, 2);
      expect(releases.last, 42);
      expect(musicRequests, [41]);
      expect(
        tester
            .widgetList<Cover>(find.byType(Cover))
            .any((c) => c.url == series.second.cover),
        isTrue,
      );
      expect(
        tester.widgetList<Image>(find.byType(Image)).map(_networkImageUrl),
        contains(series.second.backdrop),
      );
      await tester.tap(find.byKey(const ValueKey('detail-tab-music')));
      await tester.pumpAndSettle();
      expect(musicRequests, [41, 42]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a late first-season artwork response cannot replace the selected season',
    (tester) async {
      _desktop(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final series = _Series();
      final first = Completer<Map<int, TmdbEpisodeArtwork>>();
      final second = Completer<Map<int, TmdbEpisodeArtwork>>();
      final calls = <int>[], releases = <int?>[];
      await tester.pumpWidget(
        _view(
          series,
          scroll,
          releaseChanged: releases.add,
          loadSeason: (id, season) {
            expect(id, series.tmdb.id);
            calls.add(season);
            return season == 1 ? first.future : second.future;
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(calls, [1]);
      await _selectSeason(tester, 2, settle: false);
      expect(calls, [1, 2]);
      second.complete({
        1: const TmdbEpisodeArtwork(title: 'SELECTED SEASON TITLE'),
      });
      await tester.pumpAndSettle();
      expect(find.text('SELECTED SEASON TITLE'), findsOneWidget);
      first.complete({
        1: const TmdbEpisodeArtwork(title: 'STALE SEASON TITLE'),
      });
      await tester.pumpAndSettle();
      expect(find.text('STALE SEASON TITLE'), findsNothing);
      expect(find.text('SELECTED SEASON TITLE'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-title'))).data,
        series.second.title,
      );
      expect(releases.last, 42);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'resuming the second cour uses its artwork and music within a shared TV season',
    (tester) async {
      _desktop(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final series = _Series(splitCour: true);
      expect(series.catalog.sections.length, 1);
      expect(series.catalog.sections.single.release.id, 41);
      expect(
        series.catalog.episodes.every((e) => e.destinations.isNotEmpty),
        isTrue,
      );
      final releases = <int?>[], musicRequests = <int?>[];
      final opened = <CanonicalEpisodeKey>[];
      final artworkCalls = <int>[];
      await tester.pumpWidget(
        _view(
          series,
          scroll,
          resumeEpisode: (releaseId: 42, number: 1),
          progress: const {
            (releaseId: 42, number: 1): EpisodeProgress(
              120,
              1440,
              savedAt: 200,
            ),
          },
          releaseChanged: releases.add,
          musicSelected: () => musicRequests.add(releases.last),
          play: (episode, _) async => opened.add(episode.key),
          loadSeason: (_, season) async {
            artworkCalls.add(season);
            return {
              for (var n = 1; n <= 4; n++)
                n: TmdbEpisodeArtwork(
                  title: 'COUR ${n <= 2 ? 1 : 2} EP ${n <= 2 ? n : n - 2}',
                ),
            };
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-title'))).data,
        series.second.title,
      );
      expect(releases.last, 42);
      expect(artworkCalls, [1]);
      expect(find.text('COUR 2 EP 1'), findsOneWidget);
      expect(find.text('COUR 1 EP 1'), findsNothing);
      expect(
        tester
            .widgetList<Cover>(find.byType(Cover))
            .any((c) => c.url == series.second.cover),
        isTrue,
      );
      await _selectSeason(tester, 1, release: 41);
      expect(releases.last, 41);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('detail-title'))).data,
        series.first.title,
      );
      expect(find.text('COUR 1 EP 1'), findsOneWidget);
      expect(find.text('COUR 2 EP 1'), findsNothing);
      expect(artworkCalls, [
        1,
      ], reason: 'Cours share the same verified TMDB season artwork.');
      await tester.tap(find.byKey(const ValueKey('detail-resume')));
      expect(opened, [(releaseId: 41, number: 1)]);
      await _selectSeason(tester, 1, release: 42);
      expect(releases.last, 42);
      expect(artworkCalls, [1]);
      await tester.tap(find.byKey(const ValueKey('detail-resume')));
      expect(opened.last, (releaseId: 42, number: 1));
      await tester.tap(find.byKey(const ValueKey('detail-tab-music')));
      await tester.pumpAndSettle();
      expect(musicRequests, [42]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'fresh aliases on the same TMDB ID start previously unresolved episode artwork',
    (tester) async {
      _desktop(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final source = _Series().detail;
      final raw = <String, dynamic>{
        'id': 123,
        'name': 'Historia localizada',
        'original_name': '日本語',
        'first_air_date': '2023-04-01',
        'seasons': [
          {'season_number': 1, 'episode_count': 2, 'air_date': '2023-04-01'},
        ],
      };
      final previous = TmdbApi.detailFromResponse(123, 'tv', raw);
      final refreshed = TmdbApi.detailFromResponse(123, 'tv', {
        ...raw,
        'alternative_titles': {
          'results': [
            {'title': 'Test Story'},
          ],
        },
      });
      final calls = <int>[];
      Widget build(TMDBDetail metadata) => MaterialApp(
        home: Scaffold(
          body: AnimeDetailView(
            detail: source,
            sourceName: 'Source',
            scrollController: scroll,
            tmdb: metadata,
            group: 0,
            onGroup: (_) {},
            onPlay: (_, __) {},
            favorite: false,
            onFavorite: () {},
            animations: false,
            loadSeason: (_, season) async {
              calls.add(season);
              return {
                1: const TmdbEpisodeArtwork(title: 'RESOLVED EPISODE TITLE'),
              };
            },
          ),
        ),
      );
      await tester.pumpWidget(build(previous));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.pumpWidget(build(refreshed));
      await tester.pumpAndSettle();
      expect(calls, [1]);
      expect(find.text('RESOLVED EPISODE TITLE'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'dismissing music preserves season and does not request playback again',
    (tester) async {
      _desktop(tester);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final series = _Series();
      var requested = 0;
      final releases = <int?>[];
      Widget build(int dismiss) => _view(
        series,
        scroll,
        releaseChanged: releases.add,
        musicSelected: () => requested++,
        dismissMusic: dismiss,
      );
      await tester.pumpWidget(build(0));
      await tester.pumpAndSettle();
      await _selectSeason(tester, 2);
      await tester.tap(find.byKey(const ValueKey('detail-tab-music')));
      await tester.pumpAndSettle();
      expect(requested, 1);
      await tester.pumpWidget(build(1));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('test-music')), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is DropdownButton<String> &&
              widget.value == 'season:2/release:42',
        ),
        findsOneWidget,
      );
      expect(requested, 1);
      expect(releases.last, 42);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
