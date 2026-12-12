import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';

import 'anime_detail_test.dart' show fixture, ep;
import 'discover_catalog_test.dart' show Source;

void main() {
  testWidgets('sidebar navigation away from a detail releases every retained tab', (tester) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final home = tester.element(find.text('/'));
    final first = DetailPage.open(home, package: 'home', url: '/first');
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    router.go('/search');
    await tester.pumpAndSettle();
    final search = tester.element(find.text('/search'));
    expect(ModalRoute.of(home), same(ModalRoute.of(search)));
    unawaited(DetailPage.open(search, package: 'search', url: '/second'));
    await tester.pumpAndSettle();
    expect(find.text('search'), findsOneWidget);
    router.go('/');
    await tester.pumpAndSettle();
    unawaited(DetailPage.open(home, package: 'home-again', url: '/first'));
    await tester.pumpAndSettle();
    expect(find.text('home-again'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await first;
  });

  testWidgets('popping a nested detail restores the previous toolbar', (tester) async {
    final shell = MainController();
    final first = Object(), second = Object();
    shell.showDetailActions(first, const [Text('first')]);
    shell.showDetailActions(second, const [Text('second')]);
    shell.clearDetailActions(first);
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pump();
    expect((shell.actions.single as Text).data, 'second');
    shell.clearDetailActions(second);
    shell.showDetailActions(first, const [Text('first')]);
    shell.clearDetailActions(second);
    await tester.pump();
    expect((shell.actions.single as Text).data, 'first');
    shell.clearDetailActions(first);
    await tester.pump();
    expect(shell.actions, isEmpty);
  });

  testWidgets('closing a detail after a frame clears its actions while idle', (tester) async {
    final shell = MainController();
    final owner = Object();
    shell.showDetailActions(owner, const [Text('action')]);
    tester.binding.addPostFrameCallback((_) => shell.clearDetailActions(owner));
    await tester.pump();
    expect(shell.actions, hasLength(1));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pump();
    expect(shell.actions, isEmpty);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('only the visible tab opens a detail and nested taps push once', (tester) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final home = tester.element(find.text('/'));
    router.go('/search');
    await tester.pumpAndSettle();
    expect(home.mounted, isTrue);
    unawaited(DetailPage.open(home, package: 'home', url: '/late'));
    await tester.pumpAndSettle();
    expect(router.canPop(), isFalse);

    final search = tester.element(find.text('/search'));
    const url = '/season?a=1&b=2#part';
    final hint = SearchCatalogHint.fromSource(
      source: Source('anime').extension,
      item: ExtensionListItem(title: 'Series', url: url, anilistId: 42),
    );
    for (var i = 0; i < 2; i++) {
      unawaited(DetailPage.open(search, package: 'anime', url: url, hint: hint));
    }
    await tester.pumpAndSettle();
    final first = tester.element(find.text('anime'));
    final state = GoRouterState.of(first);
    expect(state.uri.queryParameters['url'], url);
    expect(state.extra, same(hint));
    for (var i = 0; i < 2; i++) {
      unawaited(DetailPage.open(first, package: 'related', url: url));
    }
    await tester.pumpAndSettle();
    expect(find.text('related'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('anime'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('/search'), findsOneWidget);
    expect(router.canPop(), isFalse);
  });

  testWidgets('reopening the same URL keeps playback requests separate', (tester) async {
    final router = _testRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    const url = '/anime/73';
    const history = HistoryPlaybackIntent(
      package: 'source', url: url, title: 'Series',
      group: 0, index: 2, episodeName: '3',
    );
    final scene = ScenePlaybackIntent(
      package: 'source', url: url, anilistId: 73, aliases: ['Series'],
      episode: '5', episodeUrl: '/episode/5', episodeIsAmbiguous: false,
      runtime: Source('source'), preference: const SourcePreference(),
    );
    final home = tester.element(find.text('/'));
    for (final intent in <Object?>[history, scene, null]) {
      unawaited(DetailPage.open(
        home, package: 'source', url: url,
        history: intent is HistoryPlaybackIntent ? intent : null,
        scene: intent is ScenePlaybackIntent ? intent : null,
      ));
      await tester.pumpAndSettle();
      final detail = tester.element(find.text('source'));
      expect(GoRouterState.of(detail).extra, same(intent));
      router.pop();
      await tester.pumpAndSettle();
      expect(router.canPop(), isFalse);
    }
  });

  testWidgets('watch now starts episode one even when the source is reversed', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final actions = <(int, int)>[];
    final detail = ExtensionDetail(title: 'Test', episodes: [
      ExtensionEpisodeGroup(title: 'T1', urls: [ep(3), ep(2), ep(1)]),
    ]);
    await tester.pumpWidget(fixture(scroll, detail,
        onPlay: (group, index) => actions.add((group, index))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-resume')));
    expect(actions, [(0, 2)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('watch now skips empty groups and preserves the source index', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final actions = <(int, int)>[];
    final detail = ExtensionDetail(title: 'Series', episodes: [
      ExtensionEpisodeGroup(title: 'Empty', urls: []),
      ExtensionEpisodeGroup(title: 'Sub', urls: [ep(3), ep(1), ep(2)]),
    ]);
    await tester.pumpWidget(fixture(scroll, detail,
        onPlay: (group, index) => actions.add((group, index))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-resume')));
    expect(actions, [(1, 1)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('same-title releases stay selectable and a repeated URL appears once', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1250, 1080);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final detail = ExtensionDetail(title: 'Return', related: [
      ExtensionListItem(title: 'Return', url: '/second?token=a&edition=b#ch', anilistId: 20),
      ExtensionListItem(title: 'Alternate', url: '/second?token=a&edition=b#ch'),
    ]);
    final chosen = <Object?>[];
    await tester.pumpWidget(fixture(scroll, detail,
      onRelated: (item) => chosen.add(item.url),
      onWork: (work) async { chosen.add(work.anilistId); },
      loadExtras: () async => const DetailMediaExtras(related: [
        DetailWork(title: 'Return', anilistId: 20),
        DetailWork(title: 'Return', anilistId: 32),
      ]),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-tab-related')));
    await tester.pumpAndSettle();
    expect(find.byType(MediaPoster), findsNWidgets(2));
    await tester.tap(find.byType(MediaPoster).first);
    await tester.tap(find.byType(MediaPoster).last);
    expect(chosen, ['/second?token=a&edition=b#ch', 32]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('related grid builds visible items and can reach beyond item 30', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(920, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final detail = ExtensionDetail(title: 'Origin', related: [
      for (var i = 0; i < 55; i++) ExtensionListItem(title: 'Work $i', url: '/work/$i'),
    ]);
    final selected = <String>[];
    await tester.pumpWidget(fixture(scroll, detail,
        onRelated: (item) => selected.add(item.url)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-tab-related')));
    await tester.pumpAndSettle();
    expect(find.byType(MediaPoster).evaluate().length, lessThan(30));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MediaPoster).last);
    expect(selected, ['/work/54']);
    await tester.pumpWidget(const SizedBox());
  });
}

// Use the real tab-retention and navigation code without starting a database
// or fetching the destination's episodes.
GoRouter _testRouter() => GoRouter(routes: [
  for (final path in ['/', '/search'])
    GoRoute(
      path: path,
      pageBuilder: (_, state) => desktopTabPage(state, Text(path)),
    ),
  GoRoute(
    path: '/detail',
    builder: (_, state) => Text(state.uri.queryParameters['package']!),
  ),
]);
