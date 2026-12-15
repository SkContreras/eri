import 'dart:io';

import 'package:extended_image/extended_image.dart' show cacheImageFolderName;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/data/services/image_disk_cache.dart';
import 'package:jiruhub/data/services/progress_snapshot.dart';
import 'package:jiruhub/utils/image_request_identity.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:path/path.dart' as p;

class _Defaults extends Fake implements Box<dynamic> {
  final saved = <dynamic, dynamic>{
    SettingKey.language: 'es',
    SettingKey.homeAutoplay: true,
    SettingKey.jiruhubRepoUrl: 'https://jephersonrd.github.io/old',
  };
  int batches = 0;
  @override
  bool containsKey(dynamic key) => saved.containsKey(key);
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      saved[key] ?? defaultValue;
  @override
  Future<void> putAll(Map<dynamic, dynamic> data) async {
    batches++;
    saved.addAll(data);
  }
}

void main() {
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('eri-storage-');
    Hive.init(temp.path);
  });
  tearDown(() async {
    await Hive.close();
    await temp.delete(recursive: true);
  });

  test(
    'first startup batches missing defaults and preserves preferences',
    () async {
      final box = _Defaults();
      JiruHubStorage.settings = box;
      await JiruHubStorage.initializeDefaults();
      expect(box.saved[SettingKey.language], 'es');
      expect(box.saved[SettingKey.homeAutoplay], true);
      expect(
        box.saved[SettingKey.jiruhubRepoUrl],
        'https://raw.githubusercontent.com/SkContreras/eri/main',
      );
      expect(box.saved.length, greaterThanOrEqualTo(44));
      expect(box.batches, 1);
      await JiruHubStorage.initializeDefaults();
      expect(box.batches, 1);
      const previous = 'https://raw.githubusercontent.com/jephersonRD/JiruHub/main/';
      box.saved[SettingKey.jiruhubRepoUrl] = previous;
      await JiruHubStorage.initializeDefaults();
      expect(box.saved[SettingKey.jiruhubRepoUrl], JiruHubStorage.extensionRepository);
      const custom = 'https://raw.githubusercontent.com/me/my-sources/main';
      box.saved[SettingKey.jiruhubRepoUrl] = custom;
      await JiruHubStorage.initializeDefaults();
      expect(box.saved[SettingKey.jiruhubRepoUrl], custom);
      expect(box.batches, 2);
    },
  );

  test(
    'progress checkpoints rewrite only edited series and survive reopening',
    () async {
      var box = await Hive.openBox<dynamic>('progress');
      const key = SettingKey.episodeProgress;
      final rows = {
        for (var i = 0; i < 40; i++) 'title$i': {'ep': i},
      };
      await box.put(key, rows);
      var store = ProgressSnapshot(box, key);
      expect(store.read(), rows);
      await store.write(rows);
      final before = box.keys.toSet();
      final edited = Map<Object?, Object?>.of(
        store.read() as Map<Object?, Object?>,
      );
      edited['title4'] = {'ep': 99};
      await store.write(edited);
      expect(box.keys.toSet().difference(before), hasLength(1));
      expect(before.difference(box.keys.toSet()), hasLength(1));
      await box.put('${ProgressSnapshot.prefix}555', [
        'aborted',
        <String, int>{},
      ]);
      await box.put('language', 'es');
      await box.close();
      box = await Hive.openBox<dynamic>('progress');
      store = ProgressSnapshot(box, key);
      await store.sweep();
      expect(store.read(), edited);
      expect(box.length, 42);
      final fewer = Map<Object?, Object?>.of(
        store.read() as Map<Object?, Object?>,
      )..remove('title0');
      await store.write(fewer);
      expect(store.read(), fewer);
      await store.clear();
      expect(box.toMap(), {'language': 'es'});
    },
  );

  test(
    'a damaged progress index cannot silently replace the other titles',
    () async {
      final box = await Hive.openBox<dynamic>('progress');
      final store = ProgressSnapshot(box, 'key');
      await store.write({
        for (var i = 0; i < 20; i++) 'title$i': {'ep': i},
      });
      await box.delete('${ProgressSnapshot.prefix}1');
      final before = box.toMap();
      final reopened = ProgressSnapshot(box, 'key');
      await expectLater(reopened.sweep(), throwsFormatException);
      await expectLater(reopened.write({'item': {}}), throwsFormatException);
      expect(box.toMap(), before);
    },
  );

  test(
    'response hits promote, replacements update bytes and stale keys expire',
    () async {
      final box = await Hive.openLazyBox<dynamic>('disk');
      final cache = DiscoveryResponseCache(box);
      final now = DateTime.now();
      const ttl = Duration(hours: 1);
      Future<bool> save(int id, int size) => cache.put('row$id', {
        'at': now.millisecondsSinceEpoch - 1000 + id,
        'data': 'x' * size,
      }, ttl);
      // 24 x 512 KiB, including the two JSON quotes.
      const length = DiscoveryResponseCache.maxEntryBytes - 2;
      for (var i = 0; i < 24; i++) {
        expect(await save(i, length), isTrue);
      }
      expect(await cache.read('row0', now), isNotNull);
      expect(await save(24, length), isTrue);
      expect(await cache.read('row0', now), isNotNull);
      expect(await cache.read('row1', now), isNull);
      expect(await save(0, 5), isTrue);
      expect(await save(25, 10), isTrue);
      expect(box.length, 25);
      expect(await cache.read('row25', now.add(ttl)), isNull);
      expect(box.length, 24);
      final key = box.keys.first;
      await box.put(key, '{');
      await box.put('r|corrupt', 'garbage');
      await box.put('unrelated', 'keep');
      final reopened = DiscoveryResponseCache(box);
      await reopened.prune();
      expect(box.containsKey('r|corrupt'), false);
      expect(await box.get('unrelated'), 'keep');
      await reopened.clearScope(false);
      expect(box.keys, ['unrelated']);
    },
  );

  test(
    'LRU retains the last hit under count pressure across a cold start',
    () async {
      var box = await Hive.openLazyBox<dynamic>('counts');
      final now = DateTime.now();
      const ttl = Duration(hours: 2);
      var cache = DiscoveryResponseCache(box);
      Future<bool> save(int i) => cache.put('k$i', {
        'at': now.millisecondsSinceEpoch - 1000 + i,
        'data': i,
      }, ttl);
      for (var i = 0; i < 500; i++) {
        await save(i);
      }
      await box.close();
      box = await Hive.openLazyBox<dynamic>('counts');
      cache = DiscoveryResponseCache(box);
      expect(await cache.read('k0', now), isNotNull);
      await save(500);
      expect(await cache.read('k1', now), isNull);
      expect(await cache.read('k0', now), isNotNull);
      expect(box.length, 500);
      final victim = box.keys.firstWhere(
        (key) =>
            (key as String).split('|')[2] ==
            '${now.millisecondsSinceEpoch - 998}',
      );
      await box.put(victim, '{');
      expect(await cache.read('k2', now), isNull);
      expect(box.containsKey(victim), false);
    },
  );

  test(
    'image budget honors access, bytes, count, expiry and owned names only',
    () async {
      final dir = await Directory(
        p.join(temp.path, cacheImageFolderName),
      ).create();
      File file(String url) =>
          File(p.join(dir.path, imageRequestCacheKey(url, null)));
      final now = DateTime.now();
      for (var i = 1; i <= 3; i++) {
        final f = await file('art$i').writeAsBytes([1, 2, 3, 4]);
        final past = now.subtract(Duration(days: 4 - i));
        await f.setLastModified(past);
        await f.setLastAccessed(past);
      }
      final user = await File(
        p.join(dir.path, 'episode.mp4'),
      ).writeAsString('keep');
      if (!Platform.isWindows) await Link(file('link').path).create(user.path);
      await ImageDiskCache.prune(
        temp,
        now: now,
        byteLimit: 8,
        recent: {p.basename(file('art1').path): now.millisecondsSinceEpoch},
      );
      expect(file('art1').existsSync(), true);
      expect(file('art2').existsSync(), false);
      expect(file('art3').existsSync(), true);
      await ImageDiskCache.prune(temp, now: now, fileLimit: 1);
      expect(file('art1').existsSync(), false);
      expect(file('art3').existsSync(), true);
      await ImageDiskCache.prune(temp, now: now.add(const Duration(days: 40)));
      expect(file('art3').existsSync(), false);
      expect(await user.readAsString(), 'keep');
      if (!Platform.isWindows)
        expect(Link(file('link').path).existsSync(), true);
    },
  );

  test('a linked image directory is never traversed', () async {
    final user = await Directory(p.join(temp.path, 'other')).create();
    final file = await File(
      p.join(user.path, imageRequestCacheKey('x', null)),
    ).writeAsString('keep');
    await Link(p.join(temp.path, cacheImageFolderName)).create(user.path);
    await ImageDiskCache.prune(temp, fileLimit: 0);
    expect(await file.readAsString(), 'keep');
  }, skip: Platform.isWindows);
}
