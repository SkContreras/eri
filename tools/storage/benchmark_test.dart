import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

DateTime _date(int i) => DateTime.utc(2026).add(Duration(minutes: i));
History _row(int i) => History()
  ..id = i
  ..package = 'source-${i % 11}'
  ..url = '/title/$i'
  ..type = ExtensionType.values[i % 3]
  ..episodeGroupId = 0
  ..episodeId = 1
  ..title = 'Title $i'
  ..episodeTitle = 'Episode 1'
  ..progress = '25'
  ..totalProgress = '100'
  ..date = _date(i);

Future<void> _measure(String name, Future<void> Function(int i) query) async {
  final runs = <int>[];
  for (var i = 0; i < 55; i++) {
    final clock = Stopwatch()..start();
    await query(i);
    if (i >= 5) runs.add(clock.elapsedMicroseconds);
  }
  runs.sort();
  stdout.writeln('BENCH $name p50=${runs[24]}us p95=${runs[47]}us');
}

void main() {
  test('synthetic local storage workload', () async {
    final dir = await Directory.systemTemp.createTemp('eri-local-bench-');
    await Isar.initializeIsarCore(
      libraries: {Abi.linuxX64: File('app/lib/libisar.so').absolute.path},
    );
    final db = JiruHubStorage.database = await Isar.open([
      FavoriteSchema,
      HistorySchema,
      ExtensionSettingSchema,
      MangaSettingSchema,
      JiruHubDetailSchema,
      TMDBSchema,
    ], directory: dir.path);
    Hive.init(dir.path);
    final box = await Hive.openLazyBox<dynamic>('test');
    // Disable compaction only for the byte counter so the file length delta
    // measures appended frames rather than compaction scheduling.
    final settings = JiruHubStorage.settings = await Hive.openBox<dynamic>(
      'settings',
      compactionStrategy: (_, __) => false,
    );
    try {
      const n = 12000;
      final favs = [
        for (var i = 1; i <= n; i++)
          Favorite()
            ..id = i
            ..package = 'source-${i % 11}'
            ..url = '/title/$i'
            ..title = 'Title $i'
            ..type = ExtensionType.values[i % 3]
            ..date = _date(i),
      ];
      final history = [for (var i = 1; i <= n; i++) _row(i)];
      final body = '{"name":"${"x" * 2048}"}';
      final details = [
        for (var i = 1; i <= 3000; i++)
          JiruHubDetail()
            ..id = i
            ..package = 'source-${i % 11}'
            ..url = '/title/$i'
            ..data = body
            ..updateTime = _date(i),
      ];
      final timer = Stopwatch()..start();
      await db.writeTxn(() async {
        await db.favorites.putAll(favs);
        await db.historys.putAll(history);
        await db.jiruHubDetails.putAll(details);
      });
      stdout.writeln(
        'BENCH seed=${timer.elapsedMilliseconds}ms data=${await db.getSize()} indexIncluded=${await db.getSize(includeIndexes: true)}',
      );
      await _measure('library20', (i) async {
        final page = await DatabaseService.getFavoritesByType(
          type: ExtensionType.bangumi,
          limit: 20,
        );
        expect(page.first.id, 11998);
        expect(page.length, 20);
      });
      await _measure('details60', (i) async {
        final page = await DatabaseService.getRecentCatalogDetails();
        expect(page.first.id, 3000);
        expect(page.length, 60);
      });
      await _measure('history4000', (i) async {
        final page = await DatabaseService.getHistorysByType(
          type: ExtensionType.bangumi,
        );
        expect(page.length, 4000);
        expect(page.first.id, 11998);
      });
      await _measure('history12000', (i) async {
        final page = await DatabaseService.getHistorysByType();
        expect(page.length, 12000);
        expect(page.first.id, 12000);
      });
      await _measure('isFavorite', (i) async {
        expect(
          await DatabaseService.isFavorite(
            package: 'source-${(i + 1) % 11}',
            url: '/title/${i + 1}',
          ),
          true,
        );
      });
      await _measure('historyWrite', (i) async {
        await DatabaseService.putHistory(
          _row(i + 1)
            ..id = Isar.autoIncrement
            ..progress = '50',
        );
      });
      stdout.writeln('BENCH historyRows=${await db.historys.count()}');
      final cache = DiscoveryResponseCache(box);
      final saved = {
        'data': {'title': 'abc' * 300},
        'at': DateTime.now().millisecondsSinceEpoch,
      };
      for (var i = 0; i < 500; i++) {
        await cache.put('key$i', {
          ...saved,
          'at': (saved['at'] as int) - 500 + i,
        }, const Duration(days: 1));
      }
      await cache.read('key0', DateTime.now());
      await _measure('cacheAtCapacity', (i) async {
        await cache.put('next$i', saved, const Duration(days: 1));
      });
      stdout.writeln(
        'BENCH recentHitRetained=${await cache.read("key0", DateTime.now()) != null} cacheKeys=${box.length}',
      );
      final snapshot = {
        for (var i = 0; i < 120; i++)
          EpisodeProgressStore.titleKey('demo', '/title/$i'): {
            for (var j = 0; j < 24; j++)
              EpisodeProgressStore.episodeKey(0, 'ep$j', '/episode/$j'):
                  const EpisodeProgress(100, 1200, savedAt: 1).toMap(),
          },
      };
      await settings.put(SettingKey.episodeProgress, snapshot);
      Future<void> checkpoint(int i) => EpisodeProgressStore.record(
        package: 'demo',
        url: '/title/3',
        group: 0,
        episodeName: 'ep1',
        episodeUrl: '/episode/1',
        position: i + 200,
        duration: 1200,
      );
      await checkpoint(0);
      await settings.flush();
      final file = File(settings.path!);
      final before = await file.length();
      await _measure('progress', checkpoint);
      await settings.flush();
      stdout.writeln('BENCH appended55=${(await file.length()) - before}');
      expect(
        EpisodeProgressStore.read(
          'demo',
          '/title/3',
        )[EpisodeProgressStore.episodeKey(0, 'ep1', '/episode/1')]?.position,
        254,
      );
      expect(EpisodeProgressStore.read('demo', '/title/4').length, 24);
    } finally {
      await settings.close();
      await box.close();
      await db.close();
      await dir.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
