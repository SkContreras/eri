import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ffi';

import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/extension_setting.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final isar = File('app/lib/libisar.so');
  final library = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  test(
    'Compare 3, 5 and 6 slots on the same ten QuickJS sources',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dir = await Directory.systemTemp.createTemp('network-bench-');
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: dir,
        cacheDirectory: dir,
      );
      Hive.init(dir.path);
      JiruHubStorage.settings = await Hive.openBox<dynamic>('settings');
      await JiruHubStorage.setUASetting('LocalFixture/1');
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: isar.absolute.path},
      );
      JiruHubStorage.database = await Isar.open([
        ExtensionSettingSchema,
      ], directory: dir.path);
      await MiruRequest.ensureInitialized();
      final sources = <ExtensionService>[];
      var busy = 0, cap = 10, errors = 0;
      server.listen((request) async {
        final index = int.parse(request.uri.pathSegments.single);
        if (++busy > cap) {
          errors++;
          request.response.statusCode = HttpStatus.tooManyRequests;
        }
        await Future<void>.delayed(
          Duration(milliseconds: 40 + (index * 13) % 40),
        );
        busy--;
        request.response.write(
          jsonEncode([
            {'title': 'A', 'url': '/series/$index'},
          ]),
        );
        await request.response.close();
      });
      addTearDown(() async {
        for (final js in sources) {
          await js.retire();
        }
        dio.close(force: true);
        await server.close(force: true);
        await MiruRequest.flushCookies();
        await JiruHubStorage.database.close(deleteFromDisk: true);
        await Hive.close();
        await dir.delete(recursive: true);
      });
      for (var i = 0; i < 10; i++) {
        final source = ExtensionService.deferred(
          Extension(
            package: 'fixture.$i',
            name: 'fixture $i',
            author: '',
            version: '1',
            lang: 'es',
            license: '',
            type: ExtensionType.bangumi,
            webSite: 'http://127.0.0.1:${server.port}',
          ),
          script:
              '''export default class extends Extension {
            async search(query) {
              try { return await this.request("/$i?q="+encodeURIComponent(query)); }
              catch (_) { return []; }
            }
          }''',
        );
        sources.add(source);
        await source.ensureReady();
      }
      Future<void> batch(int limit, {bool report = true}) async {
        errors = 0;
        final scheduler = DiscoverRequestScheduler(concurrency: limit);
        final generation = DiscoverCancellation();
        final watch = Stopwatch()..start();
        var peak = ProcessInfo.currentRss;
        final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
          final rss = ProcessInfo.currentRss;
          if (rss > peak) peak = rss;
        });
        try {
          final results = await Future.wait(
            sources.map(
              (vm) => scheduler.schedule(vm, generation, () async {
                final items = await vm.search('sample', 1);
                return items.firstOrNull?.url;
              }),
            ),
          );
          watch.stop();
          expect(results.where((row) => row == null).length, errors);
          for (var i = 0; i < results.length; i++) {
            if (results[i] != null) expect(results[i], '/series/$i');
          }
          expect(scheduler.activeCount, 0);
          if (limit <= cap) {
            expect(errors, 0);
          } else {
            expect(errors, greaterThan(0));
          }
          if (report) {
            // ignore: avoid_print
            print(
              'DISCOVER slots=$limit cap=$cap totalUs=${watch.elapsedMicroseconds} peakRSS=$peak http429=$errors',
            );
          }
        } finally {
          timer.cancel();
        }
      }

      await batch(6, report: false);
      for (final limit in [3, 5, 6, 6, 3, 5, 5, 6, 3]) {
        await batch(limit);
      }
      cap = 5;
      for (final limit in [3, 5, 6]) {
        await batch(limit);
      }
    },
    skip:
        library == null ||
            !File(library).existsSync() ||
            Abi.current() != Abi.linuxX64 ||
            !isar.existsSync()
        ? 'Requires the Linux x64 Isar and QuickJS test libraries'
        : false,
  );
}
