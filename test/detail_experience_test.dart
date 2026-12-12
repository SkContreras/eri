import 'dart:async';
import 'dart:ui' as ui;
import 'package:jiruhub/theme/artwork_colors.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/widgets/detail/detail_trailer_preview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart';

void main() {
  test('opening a detail reuses only the matching public poster colors', () async {
    final key = DiscoverArtworkColors.key('https://example.org/show-poster.png', null)!;
    const light = (accent: Colors.pink, alternate: Colors.cyan);
    final catalog = DiscoverPaletteCache(
      shareArtwork: true, extractor: (_) async => light,
    );
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(Colors.pink, ui.BlendMode.src);
    final picture = recorder.endRecording();
    final frame = await picture.toImage(4, 4);
    picture.dispose();
    await catalog.request(key, frame);
    frame.dispose();
    catalog.dispose();
    final detail = DiscoverPaletteCache(shareArtwork: true);
    addTearDown(detail.dispose);
    expect(detail.lookup(key), light);
    expect(detail.lookup(DiscoverArtworkColors.key(
        'https://example.org/show-poster.png', {'Accept-Language': 'es'})!), isNull);
    detail.configure(capacity: 0, maxPending: 0);
    expect(detail.lookup(key), isNull);
  });

  test('Provider details survive cache round trips and reject invalid logos', () {
    final data = <String, dynamic>{
      'id': 17,
      'images': {'logos': [
        {'file_path': '//bad.example/image.png'},
        {'file_path': '/x.svg'},
        {'file_path': '/real.png'},
      ]},
      'credits': {'crew': [
        {'name': 'A', 'job': 'Writer'},
        {'name': 'B', 'job': 'Director'},
        {'name': 'B', 'job': 'Director'},
      ]},
      'production_companies': [
        {'id': 18, 'name': 'Studio'},
        {'id': -1, 'name': 'Invalid'},
      ],
    };
    final tmdb = TmdbApi.detailFromResponse(17, 'tv', data);
    final serialized = tmdb.toJson();
    final credits = TMDBDetail.fromJson(serialized).credits;
    expect(credits.logo, '/real.png');
    expect(credits.directors, ['B']);
    expect(credits.companies, {18: 'Studio'});
    serialized.remove('credits');
    expect(TMDBDetail.fromJson(serialized).credits.logo, isNull);
  });

  test('Episode synopses match a unique numbered row only', () {
    final episodes = TmdbEpisodeArtwork.decodeRows([
      {'episode_number': 1, 'overview': ' first '},
      {'episode_number': 2, 'overview': 'ambiguous'},
      {'episode_number': 2, 'overview': 'duplicate'},
    ]);
    expect(episodes[1]?.overview, 'first');
    expect(episodes.containsKey(2), isFalse);
  });

  test('Chronology is stable for releases from the same year or without dates', () {
    final works = DetailWork.chronological(const [
      DetailWork(title: 'A'),
      DetailWork(title: 'B', year: 2008),
      DetailWork(title: 'C', year: 2004),
      DetailWork(title: 'D', year: 2008),
      DetailWork(title: 'E'),
    ]);
    expect(works.map((e) => e.title), ['C', 'B', 'D', 'A', 'E']);
  });

  testWidgets('Autoplay waits for visibility and cancels a pending lookup when closed', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    CancelToken? started;
    final pending = Completer<void>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: Center(child: SizedBox(width: 420, child: DetailTrailerPreview(
        scroll: scroll, profile: HomePerformanceProfile.balanced, allowed: () => true,
        resolve: (token, current) async {
          started = token;
          await pending.future;
          return null;
        },
      ))),
    )));
    await tester.pump(const Duration(seconds: 2));
    expect(started, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(started, isNotNull);
    await tester.pumpWidget(const SizedBox());
    expect(started?.isCancelled, isTrue);
    pending.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  final source = ExtensionDetail(
    title: 'Example',
    desc: List.filled(65, 'A long synopsis').join(' '),
    episodes: [
      for (var season = 1; season <= 2; season++)
        ExtensionEpisodeGroup(title: 'Season $season', seasonNumber: season, urls: [
          for (var n = 20; n > 0; n--)
            ExtensionEpisode(name: 'Episode $n', episodeNumber: n, title: 'Reveal $n', url: '/$season/$n'),
        ]),
    ],
  );

  Widget fixture(ScrollController scroll, {DetailPlay? play, bool hidden = false,
      String? url, bool restore = true, Map<String, EpisodeProgress> progress = const {}}) {
    var group = 0;
    return MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, refresh) => AnimeDetailView(
        detail: source, scrollController: scroll, sourceName: 'Test',
        originPackage: 'source', originUrl: url, restoreVisit: restore,
        group: group, onGroup: (value) => refresh(() => group = value),
        onPlay: play ?? (_, _) {}, favorite: false, onFavorite: () {},
        hideSpoilers: hidden, onHideSpoilers: (value) => refresh(() => hidden = value),
        progress: progress,
      ),
    )));
  }

  void wide(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1050);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }

  testWidgets('Next skips watched episodes and retains the original reversed index', (tester) async {
    wide(tester);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final actions = <(int, int)>[];
    await tester.pumpWidget(fixture(scroll,
      play: (g, i) => actions.add((g, i)),
      progress: {
        for (final n in [1, 2])
          EpisodeProgressStore.episodeKey(0, 'Episode $n', '/1/$n'):
              EpisodeProgress(60, 60, completed: true, savedAt: 4 - n),
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-resume')));
    expect(actions, [(0, 17)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Mask hides unwatched titles only and synopsis expands and collapses', (tester) async {
    wide(tester);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(fixture(scroll, hidden: true, progress: {
      EpisodeProgressStore.episodeKey(0, 'Episode 1', '/1/1'):
          const EpisodeProgress(60, 60, completed: true),
    }));
    await tester.pumpAndSettle();
    expect(find.text('Reveal 1'), findsOneWidget);
    expect(find.text('Reveal 2'), findsNothing);
    expect(find.byKey(const ValueKey('detail-spoiler-mask')), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('detail-spoilers')));
    await tester.pumpAndSettle();
    expect(find.text('Reveal 2'), findsOneWidget);
    final toggle = find.byKey(const ValueKey('detail-expand'));
    final synopsis = find.text(source.desc!);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(synopsis).maxLines, isNull);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(synopsis).maxLines, 4);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Restore only the same source and title on normal opens', (tester) async {
    wide(tester);
    Future<ScrollController> show(String url, {bool restore = true}) async {
      await tester.pumpWidget(const SizedBox());
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(fixture(scroll, url: url, restore: restore));
      await tester.pumpAndSettle();
      return scroll;
    }
    final first = await show('/example');
    final menu = find.byKey(const ValueKey('detail-group'));
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Season 2 (20)').last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<int>>(menu).value, 1);
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -290));
    await tester.pumpAndSettle();
    final offset = first.offset;
    expect(offset, greaterThan(0));
    await show('/other');
    expect(tester.widget<DropdownButton<int>>(menu).value, 0);
    await show('/example', restore: false);
    expect(tester.widget<DropdownButton<int>>(menu).value, 0);
    final restored = await show('/example');
    expect(tester.widget<DropdownButton<int>>(menu).value, 1);
    expect(restored.offset, closeTo(offset, 1));
    await tester.pumpWidget(const SizedBox());
  });
}
