import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_artwork_request.dart';
import 'package:jiruhub/data/services/streaming_episode_artwork.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart';
import 'package:jiruhub/views/widgets/detail/detail_episode_toolbar.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

// These tests use public widgets and injected artwork requests; no live
// metadata services are needed to verify identity, demand and fallback behavior.

OfficialInstallment _release({
  int id = 41,
  String title = 'Thumbnail Test Story',
  int? malId = 101,
  int count = 1,
  String date = '2023-04-01',
  Set<int> prequels = const {},
  Set<int> sequels = const {},
}) => OfficialInstallment(
  id: id,
  malId: malId,
  title: title,
  aliases: [title],
  format: 'TV',
  count: count,
  date: date,
  finished: true,
  prequels: prequels,
  sequels: sequels,
  related: const {},
);

ExtensionDetail _detail(
  OfficialInstallment release, {
  String? thumbnail,
  Map<String, String>? headers,
  String source = 'primary',
}) => ExtensionDetail(
  title: release.title,
  headers: headers,
  episodes: [
    ExtensionEpisodeGroup(
      title: 'Episodes',
      urls: [
        for (var number = 1; number <= (release.count ?? 1); number++)
          ExtensionEpisode(
            name: 'Episode $number',
            url: '/$source/${release.id}/$number',
            thumbnail: thumbnail,
          ),
      ],
    ),
  ],
);

CatalogSourceDetail _source(
  OfficialInstallment release,
  ExtensionDetail detail, {
  String package = 'primary',
}) => CatalogSourceDetail(
  package: package,
  version: '1',
  name: package,
  url: '/series/${release.id}',
  detail: detail,
  releaseHint: release.id,
  verifiedRelease: true,
);

Widget _view({
  required ScrollController scroll,
  required ExtensionDetail detail,
  required OfficialAnimeStructure structure,
  required UnifiedEpisodeCatalog catalog,
  Future<Map<int, String>> Function(int malId, int count)? load,
  DetailReleaseArtworkLoader? request,
  DetailArtworkFallback? fallback,
  TMDBDetail? metadata,
}) => MaterialApp(
  home: Scaffold(
    body: AnimeDetailView(
      detail: detail,
      sourceName: 'Test source',
      scrollController: scroll,
      group: 0,
      onGroup: (_) {},
      onPlay: (_, __) {},
      favorite: false,
      onFavorite: () {},
      structure: structure,
      catalog: catalog,
      tmdb: metadata,
      onUnifiedPlay: (_, __) async {},
      artworkFallback: fallback,
      loadReleaseArtwork:
          request ??
          (load == null
              ? null
              : (malId, count, first, last) =>
                    EpisodeArtworkRequest(images: load(malId, count))),
      animations: false,
    ),
  ),
);

ScrollController _desktop(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1500, 1100);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  return scroll;
}

Finder _thumbnail(String url) => find.byWidgetPredicate(
  (widget) => widget is DiscoverThumbnail && widget.url == url,
);

Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Future<void> _selectRelease(WidgetTester tester, int releaseId) async {
  final finder = find.byKey(const ValueKey('detail-unified-season'));
  expect(finder, findsOneWidget);
  final dropdown = tester.widget<DropdownButton<String>>(finder);
  final option = dropdown.items!.singleWhere(
    (item) => item.value!.endsWith('/release:$releaseId'),
  );
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  final row = find.byWidget(option.child).last;
  expect(find.descendant(of: row, matching: find.byType(Text)), findsOneWidget);
  await tester.tap(row);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  test('streaming art requires the same release and explicit unambiguous numbers', () {
    const one = 'https://img1.ak.crunchyroll.com/i/1.jpg';
    const two = 'https://img1.ak.crunchyroll.com/i/2.jpg';
    final media = {
      'id': 41, 'idMal': 101, 'isAdult': false,
      'streamingEpisodes': [
        {'title': 'Episode 2 - Second', 'thumbnail': two},
        {'title': 'Episode 1 - First', 'thumbnail': one},
        {'title': 'Episode 1.5 - Recap', 'thumbnail': two},
        {'title': 'Episode 3', 'thumbnail': one},
        {'title': 'Episode 3', 'thumbnail': two},
        {'title': 'Episode 4', 'thumbnail': 'https://example.org/four.jpg'},
      ],
    };
    expect(StreamingEpisodeArtwork.decode(media, 41, 101), {1: one, 2: two});
    expect(StreamingEpisodeArtwork.decode(media, 42, 101), isEmpty);
    expect(StreamingEpisodeArtwork.decode(media, 41, 102), isEmpty);
  });

  testWidgets('blocked artwork falls back by release and ignores a late season', (tester) async {
    final scroll = _desktop(tester);
    final first = _release(sequels: {42});
    final second = _release(id: 42, malId: null, prequels: {41},
        title: 'Thumbnail Test Story Season 2', date: '2024-04-01');
    final detail = _detail(first);
    final structure = OfficialAnimeStructure.build(first, [first, second]);
    final catalog = UnifiedEpisodeCatalog.build(structure, null, [
      _source(first, detail), _source(second, _detail(second)),
    ]);
    final pending = Completer<Map<int, String>>();
    final calls = <(int, int?)>[];
    const oldImage = 'https://images.example.org/previous.jpg';
    const newImage = 'https://images.example.org/current.jpg';
    await tester.pumpWidget(_view(
      scroll: scroll, detail: detail, structure: structure, catalog: catalog,
      request: (_, _, _, _) => EpisodeArtworkRequest(
        images: Future.value(const {}), shouldRetry: () => true,
      ),
      fallback: (id, mal) {
        calls.add((id, mal));
        return id == 41 ? pending.future : Future.value({1: newImage});
      },
    ));
    await _flush(tester);
    await _selectRelease(tester, second.id);
    pending.complete({1: oldImage});
    await _flush(tester);
    expect(calls, [(41, 101), (42, null)]);
    expect(_thumbnail(oldImage), findsNothing);
    expect(_thumbnail(newImage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('source thumbnail renders when no Kitsu lookup exists', (
    tester,
  ) async {
    final scroll = _desktop(tester);
    final release = _release(malId: null);
    const image = 'https://images.example.org/source-1.jpg';
    final detail = _detail(release, thumbnail: image);
    final structure = OfficialAnimeStructure.build(release, [release]);
    final catalog = UnifiedEpisodeCatalog.build(structure, null, [
      _source(release, detail),
    ]);
    var calls = 0;
    await tester.pumpWidget(
      _view(
        scroll: scroll,
        detail: detail,
        structure: structure,
        catalog: catalog,
        load: (_, __) async {
          calls++;
          return const {};
        },
      ),
    );
    await _flush(tester);
    final visible = _thumbnail(image).evaluate().length;
    await tester.pumpWidget(const SizedBox());
    expect(calls, 0);
    expect(visible, 1);
  });

  testWidgets('completed Kitsu lookup renders its episode thumbnail', (
    tester,
  ) async {
    final scroll = _desktop(tester);
    final release = _release();
    const image = 'https://images.example.org/kitsu-1.jpg';
    final detail = _detail(release);
    final structure = OfficialAnimeStructure.build(release, [release]);
    final catalog = UnifiedEpisodeCatalog.build(structure, null, [
      _source(release, detail),
    ]);
    final calls = <(int, int)>[];
    await tester.pumpWidget(
      _view(
        scroll: scroll,
        detail: detail,
        structure: structure,
        catalog: catalog,
        load: (malId, count) async {
          calls.add((malId, count));
          return {1: image};
        },
      ),
    );
    await _flush(tester);
    final visible = _thumbnail(image).evaluate().length;
    await tester.pumpWidget(const SizedBox());
    expect(calls, [(101, 1)]);
    expect(visible, 1);
  });

  testWidgets('changing to a release without MAL clears prior Kitsu images', (
    tester,
  ) async {
    final scroll = _desktop(tester);
    final first = _release(sequels: {42});
    final second = _release(
      id: 42,
      title: 'Thumbnail Test Story Season 2',
      date: '2024-04-01',
      malId: null,
      prequels: {41},
    );
    const firstImage = 'https://images.example.org/season-1-episode-1.jpg';
    const secondImage = 'https://images.example.org/season-2-episode-1.jpg';
    final firstDetail = _detail(first);
    final secondDetail = _detail(second, thumbnail: secondImage);
    final structure = OfficialAnimeStructure.build(first, [first, second]);
    final metadata = TMDBDetail(
      id: 123,
      mediaType: 'tv',
      title: first.title,
      originalTitle: first.title,
      cover: '',
      genres: const [],
      languages: const [],
      images: const [],
      status: 'Ended',
      casts: const [],
      releaseDate: first.date!,
      runtime: 24,
      seasonNumbers: const [1, 2],
      seasonEpisodeCounts: const {1: 1, 2: 1},
      seasonAirDates: const {1: '2023-04-01', 2: '2024-04-01'},
    );
    final catalog = UnifiedEpisodeCatalog.build(structure, metadata, [
      _source(first, firstDetail),
      _source(second, secondDetail),
    ]);
    final calls = <int>[];
    await tester.pumpWidget(
      _view(
        scroll: scroll,
        detail: firstDetail,
        structure: structure,
        catalog: catalog,
        metadata: metadata,
        load: (malId, _) async {
          calls.add(malId);
          return {1: firstImage};
        },
      ),
    );
    await _flush(tester);
    expect(_thumbnail(firstImage), findsOneWidget);
    await _selectRelease(tester, second.id);
    final selected = tester
        .widget<DropdownButton<String>>(
          find.byKey(const ValueKey('detail-unified-season')),
        )
        .value;
    final stale = _thumbnail(firstImage).evaluate().length;
    await tester.pumpWidget(const SizedBox());
    expect(selected, endsWith('/release:42'));
    expect(calls, [101], reason: 'Season 2 has no MAL identifier to query.');
    expect(
      stale,
      0,
      reason:
          'A completed Future must not leak season 1 imagery after the '
          'selected release changes to one whose artwork Future is null.',
    );
  });

  testWidgets('existing source thumbnail remains visible while Kitsu waits', (
    tester,
  ) async {
    final scroll = _desktop(tester);
    final release = _release();
    const sourceImage = 'https://images.example.org/already-known-source.jpg';
    final detail = _detail(release, thumbnail: sourceImage);
    final structure = OfficialAnimeStructure.build(release, [release]);
    final catalog = UnifiedEpisodeCatalog.build(structure, null, [
      _source(release, detail),
    ]);
    final pending = Completer<Map<int, String>>();
    var calls = 0;
    await tester.pumpWidget(
      _view(
        scroll: scroll,
        detail: detail,
        structure: structure,
        catalog: catalog,
        load: (_, __) {
          calls++;
          return pending.future;
        },
      ),
    );
    await _flush(tester);
    final visibleWhilePending = _thumbnail(sourceImage).evaluate().length;
    // Resolve the request before asserting so an intentional failure does not
    // leave the production eight-second timeout pending in the test binding.
    pending.complete(const {});
    await _flush(tester);
    final visibleAfterCompletion = _thumbnail(sourceImage).evaluate().length;
    await tester.pumpWidget(const SizedBox());
    expect(calls, 1);
    expect(visibleAfterCompletion, 1);
    expect(
      visibleWhilePending,
      1,
      reason: 'Optional Kitsu lookup must not suppress an already known image.',
    );
  });

  testWidgets(
    'switching release cancels its request and ignores a late response',
    (tester) async {
      final scroll = _desktop(tester);
      final first = _release(sequels: {42});
      final second = _release(
        id: 42,
        malId: 102,
        title: 'Thumbnail Test Story Season 2',
        date: '2024-04-01',
        prequels: {41},
      );
      final detail = _detail(first);
      final structure = OfficialAnimeStructure.build(first, [first, second]);
      final catalog = UnifiedEpisodeCatalog.build(structure, null, [
        _source(first, detail),
        _source(second, _detail(second)),
      ]);
      final pending = Completer<Map<int, String>>();
      var cancelled = 0;
      const oldImage = 'https://images.example.org/late-season-1.jpg';
      const newImage = 'https://images.example.org/current-season-2.jpg';
      await tester.pumpWidget(
        _view(
          scroll: scroll,
          detail: detail,
          structure: structure,
          catalog: catalog,
          request: (malId, count, first, last) => malId == 101
              ? EpisodeArtworkRequest(
                  images: pending.future,
                  onCancel: () => cancelled++,
                )
              : EpisodeArtworkRequest(images: Future.value({1: newImage})),
        ),
      );
      await _flush(tester);
      await _selectRelease(tester, second.id);
      expect(cancelled, 1);
      pending.complete({1: oldImage});
      await _flush(tester);
      expect(_thumbnail(oldImage), findsNothing);
      expect(_thumbnail(newImage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final retryable in [false, true]) {
    testWidgets(
      retryable
          ? 'revisiting a release preserves cached images on a retryable failure'
          : 'revisiting a release clears cached images after an authoritative empty page',
      (tester) async {
        final scroll = _desktop(tester);
        final first = _release(sequels: {42});
        final second = _release(
          id: 42,
          malId: 102,
          title: 'Thumbnail Test Story Season 2',
          date: '2024-04-01',
          prequels: {41},
        );
        const oldImage = 'https://images.example.org/previously-cached.jpg';
        const fallback = 'https://images.example.org/source-fallback.jpg';
        final detail = _detail(first, thumbnail: fallback);
        final structure = OfficialAnimeStructure.build(first, [first, second]);
        final catalog = UnifiedEpisodeCatalog.build(structure, null, [
          _source(first, detail),
          _source(second, _detail(second)),
        ]);
        var firstCalls = 0;
        await tester.pumpWidget(
          _view(
            scroll: scroll,
            detail: detail,
            structure: structure,
            catalog: catalog,
            request: (malId, count, first, last) {
              if (malId != 101) {
                return EpisodeArtworkRequest(images: Future.value(const {}));
              }
              final initial = ++firstCalls == 1;
              return EpisodeArtworkRequest(
                images: Future.value(
                  initial ? {1: oldImage} : const <int, String>{},
                ),
                shouldRetry: () => !initial && retryable,
              );
            },
          ),
        );
        await _flush(tester);
        expect(_thumbnail(oldImage), findsOneWidget);
        await _selectRelease(tester, second.id);
        await _selectRelease(tester, first.id);
        await _flush(tester);
        expect(firstCalls, 2);
        expect(_thumbnail(oldImage), retryable ? findsOneWidget : findsNothing);
        if (!retryable) expect(_thumbnail(fallback), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('disposing the view cancels its in-flight artwork request', (
    tester,
  ) async {
    final scroll = _desktop(tester);
    final release = _release();
    final detail = _detail(release);
    final structure = OfficialAnimeStructure.build(release, [release]);
    final catalog = UnifiedEpisodeCatalog.build(structure, null, [
      _source(release, detail),
    ]);
    final pending = Completer<Map<int, String>>();
    var cancelled = 0;
    await tester.pumpWidget(
      _view(
        scroll: scroll,
        detail: detail,
        structure: structure,
        catalog: catalog,
        request: (_, __, ___, ____) => EpisodeArtworkRequest(
          images: pending.future,
          onCancel: () => cancelled++,
        ),
      ),
    );
    await _flush(tester);
    await tester.pumpWidget(const SizedBox());
    expect(cancelled, 1);
    pending.complete({1: 'https://images.example.org/disposed.jpg'});
    await _flush(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lazy scrolling requests bounded windows past episode 200', (
    tester,
  ) async {
    final scroll = _desktop(tester);
    final release = _release(count: 260);
    final detail = _detail(release);
    final structure = OfficialAnimeStructure.build(release, [release]);
    final catalog = UnifiedEpisodeCatalog.build(structure, null, [
      _source(release, detail),
    ]);
    final windows = <(int, int)>[];
    await tester.pumpWidget(
      _view(
        scroll: scroll,
        detail: detail,
        structure: structure,
        catalog: catalog,
        request: (malId, count, first, last) {
          windows.add((first, last));
          return EpisodeArtworkRequest(
            images: Future.value({
              for (var number = first; number <= last; number++)
                number: 'https://images.example.org/episode-$number.jpg',
            }),
          );
        },
      ),
    );
    await _flush(tester);
    expect(windows, isNotEmpty);
    expect(
      windows.every((window) => window.$2 <= 40),
      isTrue,
      reason: 'Opening the view must not download the whole release.',
    );
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await _flush(tester);
    expect(windows.any((window) => window.$1 > 200), isTrue);
    expect(
      windows.every((window) => window.$2 - window.$1 < episodeArtworkPageSize),
      isTrue,
    );
    expect(
      windows.length,
      lessThan(13),
      reason: 'Jumping ahead must skip pages that were never visible.',
    );
    expect(
      _thumbnail('https://images.example.org/episode-260.jpg'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a failed later window preserves images and does not retry on rebuild',
    (tester) async {
      final scroll = _desktop(tester);
      final release = _release(count: 80);
      final detail = _detail(release);
      final structure = OfficialAnimeStructure.build(release, [release]);
      final catalog = UnifiedEpisodeCatalog.build(structure, null, [
        _source(release, detail),
      ]);
      final windows = <(int, int)>[];
      const firstImage = 'https://images.example.org/retained-episode-1.jpg';
      await tester.pumpWidget(
        _view(
          scroll: scroll,
          detail: detail,
          structure: structure,
          catalog: catalog,
          request: (malId, count, first, last) {
            windows.add((first, last));
            return EpisodeArtworkRequest(
              images: Future.value(
                first == 1 ? {1: firstImage} : const <int, String>{},
              ),
              shouldRetry: () => first != 1,
            );
          },
        ),
      );
      await _flush(tester);
      expect(_thumbnail(firstImage), findsOneWidget);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await _flush(tester);
      final requested = windows.length;
      expect(windows.any((window) => window.$1 > 20), isTrue);
      await _flush(tester);
      expect(windows.length, requested);
      scroll.jumpTo(0);
      await _flush(tester);
      expect(_thumbnail(firstImage), findsOneWidget);
      expect(windows.where((window) => window.$1 == 1), hasLength(1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the episode toolbar retries a recoverable Kitsu page in place', (
    tester,
  ) async {
    final scroll = _desktop(tester);
    final release = _release();
    const fallback = 'https://images.example.org/source.jpg';
    const recovered = 'https://images.example.org/retried.jpg';
    final detail = _detail(release, thumbnail: fallback);
    final structure = OfficialAnimeStructure.build(release, [release]);
    final catalog = UnifiedEpisodeCatalog.build(structure, null, [
      _source(release, detail),
    ]);
    var attempts = 0;
    await tester.pumpWidget(_view(
      scroll: scroll,
      detail: detail,
      structure: structure,
      catalog: catalog,
      request: (_, _, _, _) {
        final failed = ++attempts == 1;
        return EpisodeArtworkRequest(
          images: Future.value(failed ? const {} : {1: recovered}),
          shouldRetry: () => failed,
        );
      },
    ));
    await _flush(tester);
    expect(attempts, 1);
    expect(_thumbnail(fallback), findsOneWidget);
    final toolbar = find.byType(DetailEpisodeToolbar);
    expect(tester.widget<DetailEpisodeToolbar>(toolbar).onRetry, isNotNull);
    await tester.tap(find.descendant(of: toolbar, matching: find.text('search.retry')));
    await _flush(tester);
    expect(attempts, 2);
    expect(_thumbnail(recovered), findsOneWidget);
    expect(tester.widget<DetailEpisodeToolbar>(toolbar).onRetry, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('distinct public headers produce distinct thumbnail providers', () {
    const url = 'https://cdn.example.org/shared.jpg';
    const size = Size(320, 180);
    final first = DiscoverThumbnail.provider(
      url,
      {'Referer': 'https://source-a.example.org'},
      size,
      1,
    );
    final second = DiscoverThumbnail.provider(
      url,
      {'Referer': 'https://source-b.example.org'},
      size,
      1,
    );
    expect(
      first,
      isNot(equals(second)),
      reason:
          'Changing the public request context must invalidate a failed '
          'provider and prevent sharing the wrong pending request.',
    );
  });

  testWidgets('fallback preserves same URL with an alternative Referer', (
    tester,
  ) async {
    final scroll = _desktop(tester);
    final release = _release(malId: null);
    const image = 'https://cdn.example.org/shared-episode.jpg';
    final firstDetail = _detail(
      release,
      thumbnail: image,
      headers: {'Referer': 'https://source-a.example.org/'},
    );
    final secondDetail = _detail(
      release,
      thumbnail: image,
      headers: {'Referer': 'https://source-b.example.org/'},
      source: 'secondary',
    );
    final structure = OfficialAnimeStructure.build(release, [release]);
    final catalog = UnifiedEpisodeCatalog.build(structure, null, [
      _source(release, firstDetail, package: 'a'),
      _source(release, secondDetail, package: 'b'),
    ]);
    expect(catalog.episodes.single.destinations.length, 2);
    await tester.pumpWidget(
      _view(
        scroll: scroll,
        detail: firstDetail,
        structure: structure,
        catalog: catalog,
      ),
    );
    await _flush(tester);
    final first = tester.widget<DiscoverThumbnail>(_thumbnail(image).first);
    final referers = <String?>[];
    Widget? current = first;
    while (current is DiscoverThumbnail) {
      if (current.url == image) referers.add(current.headers?['Referer']);
      current = current.errorFallback;
    }
    await tester.pumpWidget(const SizedBox());
    expect(
      referers,
      unorderedEquals([
        'https://source-a.example.org',
        'https://source-b.example.org',
      ]),
      reason:
          'A shared CDN URL can need a different public Referer; '
          'deduplication must preserve both request candidates.',
    );
  });
}
