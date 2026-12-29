import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/history_tile.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:jiruhub/views/widgets/home/watching_history.dart';

Extension _source(String package, {bool adult = false}) => Extension(
  package: package,
  name: package,
  author: '',
  lang: 'es',
  license: '',
  type: ExtensionType.bangumi,
  webSite: '',
  version: '1',
  nsfw: adult,
);

History _row(String package) => History()
  ..type = ExtensionType.bangumi
  ..package = package
  ..url = '/show'
  ..title = package
  ..episodeTitle = 'Episode 1'
  ..episodeGroupId = 0
  ..episodeId = 0
  ..progress = '123'
  ..totalProgress = '600';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final native = File('app/lib/libisar.so');
  group(
    'Saved history visibility',
    () {
      late Directory dir;
      late Isar db;
      late Box<dynamic> box;
      Future<void> toggle(bool value) async {
        await JiruHubStorage.setSetting(SettingKey.enableNSFW, value);
        await Future<void>.delayed(Duration.zero);
      }

      setUpAll(() async {
        dir = await Directory.systemTemp.createTemp('eri-home-history-');
        Hive.init(dir.path);
        box = JiruHubStorage.settings = await Hive.openBox<dynamic>('settings');
        await Isar.initializeIsarCore(
          libraries: {Abi.linuxX64: native.absolute.path},
        );
        db = JiruHubStorage.database = await Isar.open(
          JiruHubStorage.schemas,
          directory: dir.path,
          name: 'history-visibility',
        );

        await JiruHubDirectory.ensureInitialized(
          documentsDirectory: dir,
          cacheDirectory: dir,
        );
      });

      tearDownAll(() async {
        await db.close();
        await Hive.close();
        await dir.delete(recursive: true);
      });

      setUp(() async {
        await db.writeTxn(() => db.clear());
        await box.clear();
        ExtensionUtils.runtimes.clear();
        ExtensionUtils.installedExtensions.clear();
        ExtensionUtils.runtimes['ordinary'] = ExtensionService()
          ..extension = _source('ordinary');
        ExtensionUtils.runtimes['adult'] = ExtensionService()
          ..extension = _source('adult', adult: true);
        ExtensionUtils.installedExtensions['inactive'] = _source(
          'inactive',
          adult: true,
        );
      });

      test(
        'keeps saved and reconstructed progress across toggles and late refreshes',
        () async {
          final detail = ExtensionDetail(
            title: 'Restored',
            episodes: [
              ExtensionEpisodeGroup(
                title: 'Group',
                urls: [ExtensionEpisode(name: 'Episode 1', url: '/play')],
              ),
            ],
          );
          await db.writeTxn(() async {
            await db.historys.putAll([_row('ordinary'), _row('adult')]);
            await db.jiruHubDetails.put(
              JiruHubDetail()
                ..package = 'inactive'
                ..url = '/saved'
                ..data = jsonEncode(detail.toJson())
                ..updateTime = DateTime.now(),
            );
          });
          final snapshot = {
            EpisodeProgressStore.titleKey('inactive', '/saved'): {
              EpisodeProgressStore.episodeKey(0, 'Episode 1', '/play'):
                  const EpisodeProgress(80, 600, savedAt: 12345).toMap(),
            },
          };
          await box.put(SettingKey.episodeProgress, snapshot);
          await toggle(true);
          final home = HomePageController()..onInit();
          addTearDown(home.onClose);
          await home.onRefresh();
          Iterable<String> sources() => home.resents.map((h) => h.package);
          expect(sources(), unorderedEquals(['ordinary', 'adult', 'inactive']));
          expect(
            home.resents.whereType<RestoredPlaybackHistory>().single.progress,
            '80',
          );

          final barrier = Completer<void>();
          final pending = home.refreshHistory(favoritesReady: barrier.future);
          await toggle(false);
          expect(sources(), ['ordinary']);
          barrier.complete();
          await pending;
          expect(sources(), ['ordinary']);
          await toggle(true);
          expect(sources(), unorderedEquals(['ordinary', 'adult', 'inactive']));
          expect(
            home.resents.whereType<RestoredPlaybackHistory>().single.progress,
            '80',
          );
          expect(await db.historys.count(), 2);
          expect(box.get(SettingKey.episodeProgress), snapshot);
        },
      );

      test(
        'withholds unclassified sources at startup and checks the bundled index for restored rows',
        () async {
          final catalog = await ExtensionRepository.fromAssets();
          final restricted =
              catalog.entries.firstWhere(
                    (row) => row['nsfw'].toString() == 'true',
                  )['package']
                  as String;
          await db.writeTxn(() async {
            await db.historys.putAll([
              _row(restricted),
              _row('missing'),
              _row('ordinary'),
            ]);
          });
          final home = HomePageController()..onInit();
          addTearDown(home.onClose);
          await home.onRefresh();
          Iterable<String> sources() => home.resents.map((h) => h.package);
          expect(sources(), ['ordinary']);
          await ExtensionUtils.ensureInitialized();
          expect(sources(), unorderedEquals(['ordinary', 'missing']));
          ExtensionUtils.installedExtensions['missing'] = _source(
            'missing',
            adult: true,
          );
          ExtensionUtils.runtimeChanges.value++;
          expect(sources(), ['ordinary']);
          await toggle(true);
          expect(
            sources(),
            unorderedEquals(['ordinary', 'missing', restricted]),
          );
        },
      );

      testWidgets(
        'rail, open history and stale resume respect live permission changes',
        (tester) async {
          Get.testMode = true;
          addTearDown(() {
            Get.reset();
            Get.testMode = false;
          });
          Get.put(PaletteController());
          late HomePageController home;
          await tester.runAsync(() async {
            await db.writeTxn(() async {
              await db.historys.putAll([_row('ordinary'), _row('adult')]);
            });
            await toggle(true);
            home = Get.put(HomePageController());
            await home.onRefresh();
          });
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Obx(
                  () => ContinueWatching(histories: home.resents.toList()),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(HomeMediaPoster), findsNWidgets(2));
          final saved = home.resents.firstWhere(
            (row) => row.package == 'adult',
          );
          await tester.tap(find.text('home.view-all'));
          await tester.pumpAndSettle();
          expect(find.byType(HistoryTile), findsNWidgets(2));
          await tester.runAsync(() => toggle(false));
          await tester.pumpAndSettle();
          expect(find.byType(HistoryTile), findsOneWidget);
          expect(find.text('adult', skipOffstage: false), findsNothing);
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(find.byType(HomeMediaPoster), findsOneWidget);
          expect(
            tester.widget<HomeMediaPoster>(find.byType(HomeMediaPoster)).title,
            'ordinary',
          );
          final resume = resumeHistory(
            tester.element(find.byType(ContinueWatching)),
            saved,
          );
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          await resume;
          // The entire rail, including the View all action, must also go
          // away when the last visible provider becomes restricted.
          ExtensionUtils.installedExtensions['ordinary'] = _source(
            'ordinary',
            adult: true,
          );
          ExtensionUtils.runtimeChanges.value++;
          await tester.pumpAndSettle();
          expect(find.byType(HomeMediaPoster), findsNothing);
          expect(find.text('home.view-all'), findsNothing);
          await tester.runAsync(() => toggle(true));
          await tester.pumpAndSettle();
          expect(find.byType(HomeMediaPoster), findsNWidgets(2));
          await tester.pumpWidget(const SizedBox());
          expect(tester.takeException(), isNull);
        },
      );
    },
    skip:
        !Platform.isLinux ||
        Abi.current() != Abi.linuxX64 ||
        !native.existsSync(),
  );
}
