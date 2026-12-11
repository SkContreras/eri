import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

void main() {
  test('reads persisted seconds and clock formats', () {
    expect(parseVideoProgress('125'), const Duration(seconds: 125));
    expect(parseVideoProgress('02:05'), const Duration(seconds: 125));
    expect(parseVideoProgress('01:02:05'), const Duration(seconds: 3725));
    expect(parseVideoProgress('0'), Duration.zero);
  });

  test('rejects invalid and negative progress', () {
    for (final value in ['', '-1', 'abc', '1:60', '1:-2', '1:2:3:4']) {
      expect(parseVideoProgress(value), isNull, reason: value);
    }
  });

  testWidgets('an unavailable season keeps its title and shows its availability', (tester) async {
    Get.testMode = true;
    Get.put(PaletteController());
    addTearDown(() {
      Get.reset();
      Get.testMode = false;
    });
    final saved = History()
      ..package = 'removed-source'
      ..url = '/season-2'
      ..title = 'Anime Season 2'
      ..type = ExtensionType.bangumi
      ..episodeTitle = 'Episode 2'
      ..episodeGroupId = 0
      ..episodeId = 1
      ..progress = '300'
      ..totalProgress = '1200';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ContinueWatching(histories: [saved])),
    ));
    await tester.tap(find.byType(MediaPoster));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(find.descendant(of: dialog, matching: find.text(saved.title)), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('home.saved-season-unavailable')),
      findsOneWidget);
    await tester.tap(find.text('common.close'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(find.byType(MediaPoster), findsOneWidget);
  });

  testWidgets(
    'recent rail keeps the newest episode per source and scrolls beyond three anime',
    (tester) async {
      Get.testMode = true;
      Get.put(PaletteController());
      addTearDown(() {
        Get.reset();
        Get.testMode = false;
      });
      tester.view.physicalSize = const Size(700, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      History watched(int anime, int day, {String episode = 'Episode 2'}) =>
          History()
            ..package = 'source'
            ..url = '/anime/$anime'
            ..title = 'Anime $anime'
            ..type = ExtensionType.bangumi
            ..episodeTitle = episode
            ..episodeGroupId = 0
            ..episodeId = 1
            ..date = DateTime(2026, 1, day)
            ..progress = '300'
            ..totalProgress = '1200';
      final entries = [
        watched(0, 1, episode: 'Older episode'),
        for (var i = 8; i >= 0; i--) watched(i, 20 - i),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ContinueWatching(histories: entries),
            ),
          ),
        ),
      );
      final rail = tester.widget<HomePosterRail>(
        find.byKey(const ValueKey('continue-watching-rail')),
      );
      expect(rail.itemCount, 9);
      final initial = tester
          .widgetList<MediaPoster>(find.byType(MediaPoster))
          .toList();
      expect(initial.first.title, 'Anime 0');
      expect(initial.first.subtitle, 'Episode 2');
      expect(initial.first.progress, .25);
      expect(find.byTooltip('Ver más'), findsOneWidget);
      await tester.tap(find.byTooltip('Ver más'));
      await tester.pumpAndSettle();
      expect(rail.controller!.offset, greaterThan(0));
      expect(
        tester
            .widgetList<MediaPoster>(find.byType(MediaPoster))
            .any((poster) => poster.title == 'Anime 4'),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
