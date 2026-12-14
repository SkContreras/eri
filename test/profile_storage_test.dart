import 'dart:io';
import 'dart:ffi' show Abi;
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/services/profiles/merge.dart';
import 'package:jiruhub/services/profiles/profile_book.dart';
import 'package:jiruhub/services/profiles/profile_sync.dart';
import 'package:jiruhub/services/profiles/replica.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/views/pages/settings/profile_settings.dart';
import 'profile_sync_test.dart' show MemoryVault;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final native = File('app/lib/libisar.so');
  test(
    'Eri connects only on request, restores the encrypted checkpoint and protects playback edits',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri-storage-');
      addTearDown(() async {
        await JiruHubStorage.database.close(deleteFromDisk: true);
        await Hive.close();
        await dir.delete(recursive: true);
      });
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: dir,
        cacheDirectory: dir,
      );
      final book = JiruHubDirectory.profiles!;
      Hive.init(JiruHubDirectory.getDirectory);
      JiruHubStorage.settings = await Hive.openBox<dynamic>('settings');
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: native.absolute.path},
      );
      final db = JiruHubStorage.database = await Isar.open(
        [FavoriteSchema, HistorySchema],
        directory: dir.path,
        name: 'eri-sync',
      );
      await JiruHubStorage.settings.put('private-setting', 'do-not-upload');
      final fav = Favorite()
        ..package = 'demo'
        ..url = '/series'
        ..title = 'T'
        ..type = ExtensionType.bangumi
        ..cover = 'file:///do-not-upload';
      await db.writeTxn(() async {
        await db.favorites.put(fav);
        await db.historys.put(
          History()
            ..package = 'demo'
            ..url = '/series'
            ..title = 'T'
            ..type = ExtensionType.bangumi
            ..episodeGroupId = 0
            ..episodeId = 0
            ..episodeTitle = 'E1'
            ..progress = '3'
            ..totalProgress = '20',
        );
      });
      Future<void> record(int position) => EpisodeProgressStore.record(
        package: 'demo',
        url: '/series',
        group: 0,
        episodeName: 'E1',
        episodeUrl: '/ep-1',
        position: position,
        duration: 20,
        canonicalKey: (releaseId: 1, number: 1),
      );
      await record(3);
      final rep = EriReplica(book);
      final rows = await rep.snapshot();
      rep.validate(rows);
      expect(rows, hasLength(5));
      expect(
        jsonEncode(rows.map((k, v) => MapEntry(k, v.encode()))),
        isNot(contains('do-not-upload')),
      );
      final progress = rows.keys.firstWhere(
        (k) => k.startsWith('["p"') && !k.contains('canonical-release'),
      );
      final patch = {
        progress: LibraryRow(rows[progress]!.time + 100, [
          5,
          20,
          false,
          null,
          null,
        ]),
      };
      await record(8);
      expect(await rep.apply(rows, patch), isFalse);
      expect(
        EpisodeProgressStore.read('demo', '/series').values.single.position,
        8,
      );
      expect(await rep.apply(await rep.snapshot(), patch), isTrue);
      expect(
        EpisodeProgressStore.read('demo', '/series').values.single.position,
        5,
      );
      expect(
        () => rep.validate({'bad': const LibraryRow(0, [])}),
        throwsA(isA<SyncFailure>()),
      );
      final cloud = MemoryVault();
      FlutterSecureStorage.setMockInitialValues({});
      final sync = ProfileSync(remote: cloud);
      addTearDown(sync.stop);
      await sync.start();
      expect(sync.problem, isNull);
      expect(sync.enabled, isFalse);
      expect(cloud.calls, 0);
      await sync.connect();
      expect(sync.problem, isNull);
      expect(sync.enabled, isTrue);
      final code = sync.code!;
      final box = Hive.box<dynamic>('eri_profile_sync_v1');
      expect(box.get('vault').toString(), isNot(contains(code)));
      final key = await ProfileKey.parse(code);
      final saved = await Checkpoint.load(
        key,
        1,
        cloud.data[key.access]!.sealed!,
      );
      expect(saved.rows.length, 5);
      sync.stop();
      cloud.offline = true;
      await db.writeTxn(() => db.favorites.clear());
      final next = ProfileSync(remote: cloud);
      addTearDown(next.stop);
      await next.start();
      expect(next.problem, 'offline');
      expect(next.code, code);
      cloud.offline = false;
      await next.syncNow();
      expect(next.problem, isNull);
      final uploaded = await Checkpoint.load(
        key,
        2,
        cloud.data[key.access]!.sealed!,
      );
      expect(uploaded.rows['["f","demo","/series"]']!.removed, isTrue);
      await next.disconnect();
      expect(next.enabled, isFalse);
      expect(next.code, isNull);
      expect(cloud.data, isNotEmpty);
      await db.writeTxn(() => db.historys.clear());
      await EpisodeProgressStore.clear();
      await next.connect(existing: code);
      expect(next.problem, isNull);
      expect((await db.historys.where().findAll()).single.episodeTitle, 'E1');
      expect(
        EpisodeProgressStore.read('demo', '/series').values.single.position,
        5,
      );
      await next.disconnect(erase: true);
      expect(cloud.data, isEmpty);
      expect(await db.historys.count(), 1);
    },
    skip:
        !Platform.isLinux ||
        Abi.current() != Abi.linuxX64 ||
        !native.existsSync(),
  );

  testWidgets('Picker on a narrow screen selects the requested profile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: ProfilePicker(
          es: true,
          choices: const [
            LocalProfile('local', 'Eri', 0, 0),
            LocalProfile('other', 'Luna', 1, 0),
          ],
          onSelect: (id) => chosen = id,
        ),
      ),
    );
    await tester.tap(find.text('Luna'));
    expect(chosen, 'other');
    expect(tester.takeException(), isNull);
  });
}
