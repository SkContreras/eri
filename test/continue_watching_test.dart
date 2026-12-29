import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:jiruhub/views/widgets/home/watching_history.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

class _Settings extends Fake implements Box<dynamic> {
  final events = StreamController<BoxEvent>.broadcast(sync: true);
  bool allowed = true;

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      key == SettingKey.enableNSFW ? allowed : defaultValue;

  @override
  Stream<BoxEvent> watch({dynamic key}) => events.stream.where((e) => e.key == key);

  @override
  Future<void> put(dynamic key, dynamic value) async {
    expect(key, SettingKey.enableNSFW);
    allowed = value as bool;
    events.add(BoxEvent(key, value, false));
  }
}

class _Home extends HomePageController {
  _Home(this.rows);
  final List<History> rows;
  late Future<void> initial;
  Completer<List<History>>? pending;

  @override
  Future<void> onRefresh() => initial = refreshHistory();

  @override
  Future<List<History>> loadHistory(Future<void>? favoritesReady) =>
      pending?.future ?? Future.value(rows);
}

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

  testWidgets('adult permission filters the mounted rail and full history without losing progress',
      (tester) async {
    final settings = _Settings();
    JiruHubStorage.settings = settings;
    Get.testMode = true;
    Get.put(PaletteController());
    addTearDown(() async {
      Get.reset();
      Get.testMode = false;
      for (final package in ['regular.fixture', 'custom.fixture', 'tiohentai', 'hentaila.com']) {
        ExtensionUtils.installedExtensions.remove(package);
      }
      await settings.events.close();
    });
    History episode(String package, {bool restored = false}) =>
        (restored ? RestoredPlaybackHistory(episodeUrl: '/episode') : History())
          ..package = package
          ..url = '/$package'
          ..title = package
          ..type = ExtensionType.bangumi
          ..episodeGroupId = 0
          ..episodeId = 1
          ..episodeTitle = 'Episode 2'
          ..progress = '300'
          ..totalProgress = '1200';
    final regular = episode('regular.fixture');
    final rows = [regular, episode('tiohentai'), episode('hentaila.com', restored: true),
      episode('custom.fixture')];
    // Simulate classified sources with no running extension. The bundled index
    // must override stale non-adult flags for both the package and its host.
    for (final row in rows) {
      ExtensionUtils.installedExtensions[row.package] = Extension(
        package: row.package, author: 'test', version: '1', lang: 'es',
        license: '', type: ExtensionType.bangumi, webSite: 'https://custom.test/',
        name: 'Test', nsfw: false,
      );
    }
    final home = _Home(rows);
    await tester.pumpWidget(const SizedBox.shrink());
    // Use the real bundled index while keeping both history loads and the
    // settings subscription in the widget test's fake-async zone.
    final messenger = tester.binding.defaultBinaryMessenger;
    final index = ByteData.sublistView(File('index.json').readAsBytesSync());
    messenger.setMockMessageHandler('flutter/assets', (_) async => index);
    try {
      Get.put<HomePageController>(home);
      await tester.pump();
      await home.initial;
    } finally {
      messenger.setMockMessageHandler('flutter/assets', null);
    }
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Obx(() =>
        ContinueWatching(histories: home.resents.toList())))));
    int count() => tester.widget<HomePosterRail>(
        find.byKey(const ValueKey('continue-watching-rail'))).itemCount;
    expect(count(), 4);

    home.pending = Completer<List<History>>();
    final reload = home.refreshHistory();
    await JiruHubStorage.setSetting(SettingKey.enableNSFW, false);
    await tester.pumpAndSettle();
    expect(count(), 2);
    // Newly installed but disabled sources do not have a live runtime.
    ExtensionUtils.installedExtensions['custom.fixture'] = Extension(
      package: 'custom.fixture', author: 'test', version: '1', lang: 'es',
      license: '', type: ExtensionType.bangumi, webSite: 'https://custom.test/',
      name: 'Test', nsfw: true,
    );
    ExtensionUtils.runtimeChanges.value++;
    home.pending!.complete(rows);
    await reload;
    await tester.pumpAndSettle();
    expect(home.resents.toList(), [regular]);
    expect(count(), 1);
    expect(tester.widget<MediaPoster>(find.byType(MediaPoster)).title, regular.title);

    await tester.tap(find.text('home.view-all'));
    await tester.pumpAndSettle();
    List<History> visible() => tester.widget<WatchingHistory>(find.byType(WatchingHistory)).histories;
    expect(visible(), [regular]);
    await JiruHubStorage.setSetting(SettingKey.enableNSFW, true);
    await tester.pumpAndSettle();
    expect(visible(), rows);
    expect(visible()[2].progress, '300');
    await JiruHubStorage.setSetting(SettingKey.enableNSFW, false);
    await tester.pumpAndSettle();
    expect(visible(), [regular]);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(count(), 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await Get.delete<HomePageController>(force: true);
  }, timeout: const Timeout(Duration(seconds: 45)));
}
