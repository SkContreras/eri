import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/services/accounts/account_library.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_sync.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/search/discover_grid_layout.dart';
import 'account_automatic_test.dart' show Client, Request, Reply;

final seed = ProfileKey.generate().substring(7);
int revision = 0;
String? sealed;
final style = <String, dynamic>{'columns': 8};
final requests = <Json>[];

class LibraryRequest extends Request {
  @override
  Future<HttpClientResponse> close() async {
    if (headers.values['authorization'] != 'Bearer fake')
      throw StateError('auth');
    final patch = jsonDecode(utf8.decode(bytes)) as Json;
    requests.add(patch);
    if (patch['style'] != null) style.addAll(patch['style'] as Json);
    if (patch['payload'] != null) {
      if (patch['known'] != revision) return Reply({'status': 'conflict'});
      revision++;
      sealed = patch['payload'] as String;
    }
    return Reply({
      'status': 'ok',
      'revision': revision,
      'appearance': style,
      if (patch['unlock'] == true) 'seed': seed,
      if (patch['known'] != revision && patch['payload'] == null)
        'sealed': sealed,
    });
  }
}

class LibraryClient extends Client {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (method != 'POST' || url.path != '/rest/v1/rpc/eri_library_state')
      throw StateError('unexpected');
    return LibraryRequest();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Safe column caps and validated theme fields', () {
    for (final n in [4, 6, 8]) {
      expect(DiscoverGridLayout.resolve(1536, preferredColumns: n).columns, n);
      expect(DiscoverGridLayout.resolve(320, preferredColumns: n).columns, 2);
    }
    expect(
      Appearance.valid({
        'columns': 99,
        'palette': 'unknown',
        'accent': 'url(x)',
        'path': 'local',
      }),
      isEmpty,
    );
  });
  final native = File('app/lib/libisar.so');
  test(
    'Sign-in alone restores and merges an encrypted library, never local media',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri-auth-library');
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: dir,
        cacheDirectory: dir,
      );
      Hive.init(JiruHubDirectory.getDirectory);
      final box = JiruHubStorage.settings = await Hive.openBox<dynamic>(
        'settings',
      );
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: native.absolute.path},
      );
      final db = JiruHubStorage.database = await Isar.open(
        [FavoriteSchema, HistorySchema],
        directory: dir.path,
        name: 'account',
      );
      final library = AccountLibrary.shared, community = Community.shared;
      addTearDown(() async {
        library.stop();
        ProfileSync.shared.stop();
        community.stop();
        await db.close(deleteFromDisk: true);
        await Hive.close();
        await dir.delete(recursive: true);
      });
      await box.putAll({
        'eri-oauth-enabled': true,
        'downloadPath': 'sensitive',
      });
      FlutterSecureStorage.setMockInitialValues({
        'eri-social-v1-local': jsonEncode({
          'uid': 'subject',
          'provider': 'google',
          'access': 'fake',
          'refresh': 'fake',
          'until': DateTime.now().millisecondsSinceEpoch + 300000,
        }),
      });
      await db.writeTxn(() async {
        for (final url in [
          '/title',
          '/home/user/sensitive.mp4',
          'file:///sensitive',
        ]) {
          await db.favorites.put(
            Favorite()
              ..package = 'demo'
              ..url = url
              ..type = ExtensionType.bangumi
              ..title = 'Local',
          );
        }
        await db.historys.put(
          History()
            ..package = 'demo'
            ..url = '/title'
            ..type = ExtensionType.bangumi
            ..title = 'Local'
            ..episodeGroupId = 0
            ..episodeId = 0
            ..episodeTitle = 'E1'
            ..progress = '17'
            ..totalProgress = '30',
        );
      });
      await EpisodeProgressStore.record(
        package: 'demo',
        url: '/title',
        group: 0,
        episodeName: 'E1',
        episodeUrl: '/1',
        position: 17,
        duration: 30,
      );
      final key = await ProfileKey.parse('ERI-P1.$seed');
      final remote = {
        'profile': [
          0,
          ['Eri', 0],
        ],
        '["f","eri.anilist","https://anilist.co/anime/7"]': [
          12,
          ['bangumi', 'Remote', null],
        ],
      };
      sealed = await key.seal(remote, ++revision);
      Future<void> settle() async {
        final wait = Completer<void>();
        void listener() {
          if (!library.busy &&
              (library.problem != null || !library.pending) &&
              !wait.isCompleted)
            wait.complete();
        }

        library.addListener(listener);
        try {
          await wait.future.timeout(const Duration(seconds: 10));
          expect(library.problem, isNull);
        } finally {
          library.removeListener(listener);
        }
      }

      await HttpOverrides.runZoned(() async {
        await community.start();
        library.start();
        await ProfileSync.shared.start();
        await settle();
        expect(library.active, true);
        expect(AccountLibrary.shared.bound, true);
        expect(box.get(AccountLibrary.ownerKey), 'subject');
        expect(Appearance.shared.values.value['columns'], 8);
        expect(await db.favorites.count(), 4);
        final rows = await key.open(sealed!, revision);
        expect(rows.keys.where((k) => k.startsWith('["f"')), hasLength(2));
        expect(rows.keys.any((k) => k.startsWith('["p"')), true);
        expect(rows.keys.any((k) => k.startsWith('["h"')), true);
        expect(jsonEncode(rows), isNot(contains('sensitive')));
        expect(jsonEncode(requests), isNot(contains('Local')));
        expect(jsonEncode(requests), isNot(contains(seed)));
        await Appearance.shared.update({
          'palette': 'amber',
          'accent': '#ffcc00',
        });
        library.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await settle();
        expect(style['palette'], 'amber');
        expect(style['accent'], '#ffcc00');
        expect(Appearance.shared.pending, isEmpty);
        expect(ProfileSync.shared.enabled, false);
      }, createHttpClient: (_) => LibraryClient());
    },
    skip: !Platform.isLinux || !native.existsSync(),
  );
}
