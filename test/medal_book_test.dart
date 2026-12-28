import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';

String stamp(int n) => episodeStamp(
  package: 'package',
  detail: 'private',
  group: 0,
  locator: 'watch/$n',
);

void main() {
  late MedalBook book;
  late MedalPlayback player;
  late Map<String, Object> disk;
  late int ms;
  late DateTime now;
  late int writes;
  Future<void> save(Map<String, Object> data) async {
    writes++;
    disk = data;
  }

  void load(Object? raw) {
    book = MedalBook()..start(raw, save, now: now);
    player = MedalPlayback(book, milliseconds: () => ms, now: () => now);
  }

  void play(
    int n, {
    int from = 0,
    int to = 80,
    bool local = false,
    bool room = false,
  }) {
    final id = stamp(n);
    for (int s = from; s <= to; s++) {
      ms += 1000;
      player.sample(id, s, 100, offline: local, sharedRoom: room);
    }
  }

  setUp(() {
    ms = 0;
    writes = 0;
    disk = {};
    now = DateTime(2026, 12, 26, 8);
    load(null);
  });
  test(
    'visits are unique across restarts and do not require streaks',
    () async {
      expect(book.pins, [Prize.premiere]);
      book.visit(now);
      await book.flush();
      expect(writes, 1);
      load(disk);
      for (final d in [2, 9, 9]) {
        book.visit(now.add(Duration(days: d)));
      }
      expect(book.owns(Prize.seed), true);
      expect(book.count(Milestone.days), 3);
      expect(book.earnedOn(Prize.seed), DateTime(2027, 1, 4));
    },
  );
  test('seeks, pauses and loops cannot complete an episode', () async {
    play(1, to: 40);
    play(1, from: 90, to: 99);
    play(1, to: 40);
    for (var i = 41; i <= 90; i++) {
      player.sample(stamp(1), i, 100);
    }
    expect(book.owns(Prize.pilot), false);
    await Future<void>.delayed(Duration.zero);
    expect(writes, 1);
    play(1, from: 40, to: 71);
    expect(book.owns(Prize.pilot), true);
    play(1, local: true);
    expect(book.count(Milestone.episodes), 1);
    expect(book.count(Milestone.offline), 0);
  });
  test(
    'real Hive round trip, shared offline coverage, pin order and isolation',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri-medals-');
      var box = await Hive.openBox<dynamic>('medals', path: dir.path);
      try {
        play(1, to: 30);
        await book.flush();
        await box.put('a', disk);
        await box.close();
        box = await Hive.openBox<dynamic>('medals', path: dir.path);
        now = now.add(const Duration(days: 1));
        load(box.get('a'));
        play(1, from: 30, local: true);
        expect(book.owns(Prize.journey), true);
        expect(book.owns(Prize.bookmark), true);
        expect(book.owns(Prize.matinee), true);
        expect(book.pin(Prize.pilot), true);
        book.feature(Prize.pilot);
        book.decorate(Scenery.bloom);
        book.markSeen();
        await book.flush();
        expect(disk.toString(), isNot(contains('private')));
        expect(disk.toString(), isNot(contains('watch/')));
        await box.put('a', disk);
        await box.close();
        box = await Hive.openBox<dynamic>('medals', path: dir.path);
        load(box.get('b'));
        expect(book.earnedCount, 1);
        load(box.get('a'));
        expect(book.hasNew, false);
        expect(book.pins, [Prize.pilot, Prize.premiere]);
        expect(book.backdrop, Scenery.bloom);
        play(1);
        expect(book.count(Milestone.episodes), 1);
      } finally {
        await box.deleteFromDisk();
        await dir.delete(recursive: true);
      }
    },
  );
  test(
    'only unlocked pieces and themes, replace and remove, no duplicates',
    () {
      expect(book.pin(Prize.thousand), false);
      book.decorate(Scenery.cosmos);
      expect(book.backdrop, Scenery.tide);
      play(1, room: true);
      play(2);
      expect(book.owns(Prize.room), true);
      expect(book.owns(Prize.doubleBill), true);
      expect(book.pin(Prize.room), true);
      expect(book.pin(Prize.room), false);
      expect(book.pin(Prize.pilot), true);
      expect(book.pin(Prize.matinee), false);
      expect(book.pin(Prize.matinee, replace: 1), true);
      expect(book.pins, [Prize.premiere, Prize.matinee, Prize.pilot]);
      book.unpin(Prize.matinee);
      expect(book.pins, [Prize.premiere, Prize.pilot]);
    },
  );
  test(
    'catalog is attainable and the collector trophy cannot count itself',
    () async {
      play(1, room: true);
      now = DateTime(2026, 12, 27, 19);
      play(1, from: 80, to: 90);
      for (int i = 2; i <= 1000; i++) {
        if (i == 2) {
          play(i, to: 20, local: true);
          now = DateTime(2027, 1, 2, 19);
        }
        play(i, local: true);
        if (i <= 100) book.visit(now.add(Duration(days: i)));
        if (i % 10 == 0) await book.flush();
      }
      expect(book.earnedCount, Prize.values.length);
      await book.flush();
      load(disk);
      expect(book.earnedCount, Prize.values.length);
      expect(book.count(Milestone.collection), Prize.values.length - 1);
      expect(book.progress(Prize.curator), 12);
    },
  );
  test('malformed local entries do not grant locked pieces', () {
    load({
      'dates': {'thousand': 20261226},
      'pins': ['thousand', 'invalid', false],
      'partial': {
        stamp(4): {'bits': 'invalid'},
      },
      'backdrop': 'cosmos',
    });
    expect(book.pins, [Prize.premiere]);
    expect(book.earnedCount, 1);
    expect(book.backdrop, Scenery.tide);
  });
  test('I/O errors are isolated from playback and retryable', () async {
    var fail = true;
    final other = MedalBook()
      ..start(null, (data) async {
        if (fail) throw const FileSystemException();
      }, now: now);
    await other.flush();
    expect(other.failed, true);
    fail = false;
    await other.flush();
    expect(other.failed, false);
  });
  test('canonical stamps and downloaded entries use the same opaque key', () {
    String key(String locator, int n) => episodeStamp(
      package: 'test',
      detail: 'private',
      group: 1,
      locator: locator,
      canonical: (releaseId: 234, number: n),
    );
    expect(key('a', 1), key('b', 1));
    expect(key('a', 1), isNot(key('a', 2)));
    final entry = DownloadEntry(
      id: stamp(3),
      title: 'X',
      group: 'S1',
      episode: '1',
      medalId: key('a', 1),
    );
    expect(
      DownloadEntry.fromJson(entry.toJson(), entry.id).medalId,
      key('b', 1),
    );
    expect(
      DownloadEntry.fromJson(
        entry.toJson()..remove('medalId'),
        entry.id,
      ).medalId,
      isNull,
    );
  });
}
