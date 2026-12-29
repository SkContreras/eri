import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/extension_setting.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final isar = File('app/lib/libisar.so');
  final quickjs = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  test(
    'one runtime dispatches catalog, filters, detail, playback and updates',
    () async {
      final dir = await Directory.systemTemp.createTemp('extension-dispatch-');
      addTearDown(() => dir.delete(recursive: true));
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: dir,
        cacheDirectory: dir,
      );
      Hive.init(dir.path);
      addTearDown(Hive.close);
      JiruHubStorage.settings = await Hive.openBox<dynamic>('settings');
      await JiruHubStorage.setUASetting('EriTest/1');
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: isar.absolute.path},
      );
      final db = JiruHubStorage.database = await Isar.open([
        ExtensionSettingSchema,
      ], directory: dir.path);
      addTearDown(() => db.close(deleteFromDisk: true));

      final source = ExtensionService.deferred(
        Extension(
          package: 'dispatch.fixture',
          name: 'Fixture',
          author: 'Test',
          version: '1',
          lang: 'es',
          license: '',
          type: ExtensionType.bangumi,
          webSite: 'https://example.invalid',
        ),
        script: r'''
          export default class extends Extension {
            async latest(page) { return [{title: 'Page ' + page, url:'/a'}]; }
            async search(query, page, filter) {
              return [{title:query, url:'/'+page+'/'+(filter?.tag[0] ?? 'none')}];
            }
            createFilter(options) {
              if (!arguments.length) return {};
              return {tag:{title:options.tag[0], min:0, max:1, default:'a', options:{a:'A'}}};
            }
            detail(url) { return {title:url, headers:{}}; }
            watch(url) { return {type:'mp4', url:url, headers:{}}; }
            downloadEpisode() { return false; }
            checkUpdate(url) {
              if (url === 'fail') throw Error('failed to check');
              return 'update:' + url;
            }
          }
        ''',
      );
      addTearDown(source.retire);
      const query = 'Luna "II"\n雪';
      const filter = {
        'tag': ['A'],
      };
      expect((await source.latest(1)).single.title, 'Page 1');
      final hit = (await source.search(query, 2, filter: filter)).single;
      expect(hit.title, query);
      expect(hit.url, '/2/A');
      expect((await source.search('a', 1)).single.url, '/1/none');
      expect(await source.createFilter(), isEmpty);
      expect((await source.createFilter(filter: filter))['tag']!.title, 'A');
      expect((await source.detail(query)).title, query);
      const mp4 = 'https://example.invalid/episode.mp4';
      final episode = await source.watch(mp4) as ExtensionBangumiWatch;
      expect(episode.url, mp4);
      expect(await source.watchForDownload(mp4), isNull);
      await expectLater(
        source.checkUpdate('fail'),
        throwsA(
          predicate<Object>((e) => e.toString().contains('failed to check')),
        ),
      );
      expect(await source.checkUpdate('/a'), 'update:/a');
    },
    skip:
        !Platform.isLinux ||
            !isar.existsSync() ||
            quickjs == null ||
            !File(quickjs).existsSync()
        ? 'Requires the Linux Isar and QuickJS test libraries'
        : false,
  );
}
