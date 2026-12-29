import 'dart:async';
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
    book = MedalBook(clock: () => now)..start(raw, save, now: now);
    player = MedalPlayback(book, milliseconds: () => ms, now: () => now);
  }

  void play(
    int n, {
    int from = 0,
    int? to,
    int duration = 100,
    int series = 1,
    bool local = false,
    bool room = false,
  }) {
    final id = stamp(n);
    final key = seriesStamp(package: 'online', detail: 'private/$series');
    for (int s = from; s <= (to ?? (duration * 4 / 5).ceil()); s++) {
      ms += 1000;
      player.sample(
        id,
        s,
        duration,
        offline: local,
        sharedRoom: room,
        series: key,
      );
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
  test('coalesces a burst of changes into one complete snapshot', () async {
    await book.flush();
    expect(writes, 1); // First visit from setUp has already been persisted.
    writes = 0;
    for (var day = 1; day <= 30; day++) {
      book.visit(now.add(Duration(days: day)));
    }
    await book.flush();
    expect(writes, 1);
    expect(disk['days'], hasLength(31));
    load(disk);
    expect(book.count(Milestone.days), 31);
  });

  test(
    'a slow save keeps one pending snapshot, including later edits',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final snapshots = <Map<String, Object>>[];
      final slow = MedalBook(clock: () => now)
        ..start(null, (snapshot) async {
          snapshots.add(snapshot);
          if (snapshots.length == 1) {
            started.complete();
            await release.future;
          }
        });
      await started.future;
      for (var day = 1; day <= 30; day++) {
        slow.visit(now.add(Duration(days: day)));
      }
      slow.markSeen();
      expect(snapshots, hasLength(1));
      final pending = slow.flush();
      release.complete();
      await pending;
      expect(snapshots.map((e) => (e['days'] as List<Object?>).length), [1, 31]);
      load(snapshots.last);
      expect(book.count(Milestone.days), 31);
      expect(book.hasNew, isFalse);
    },
  );

  test('unchanged XP is reused until progression changes', () {
    final before = book.experience!;
    expect(book.experience, same(before));
    play(1);
    expect(book.experience!.episodes, 1);
    expect(book.experience!.total, greaterThan(before.total));
    expect(book.experience, same(book.experience));
  });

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
  test('50 distinct illustrations, names and conditions in both languages', () {
    expect(Prize.values, hasLength(50));
    expect(Prize.values.map((p) => p.symbol).toSet(), hasLength(50));
    for (final es in [true, false]) {
      expect(Prize.values.map((p) => p.label(es)).toSet(), hasLength(50));
      expect(Prize.values.map((p) => p.hint(es)).toSet(), hasLength(50));
    }
    expect(Prize.values.map((p) => (p.metric, p.goal)).toSet(), hasLength(50));
    expect(Prize.values.last, Prize.legend);
    expect(Prize.legend.goal, Prize.values.length - 1);
  });
  test(
    'migration grants new thresholds on the same day without moving old pins',
    () async {
      load({
        'counts': {'episodes': 7, 'together': 5},
        'days': [20261226],
        'dates': {'premiere': 20261220, 'pilot': 20261221, 'trio': 20261222},
        'pins': ['trio', 'premiere', 'pilot'],
        'seen': ['trio', 'pilot', 'premiere'],
        'backdrop': 'bloom',
      });
      expect(book.earnedOn(Prize.pilot), DateTime(2026, 12, 21));
      expect(book.earnedOn(Prize.river), DateTime(2026, 12, 26));
      expect(
        book.newPieces,
        containsAll([Prize.river, Prize.duet, Prize.triptych]),
      );
      expect(book.newPieces, isNot(contains(Prize.trio)));
      await book.flush();
      load(disk);
      expect(book.pins, [Prize.trio, Prize.premiere, Prize.pilot]);
      expect(book.backdrop, Scenery.bloom);
      expect(book.progress(Prize.harmony), 2);
      expect(book.progress(Prize.beacon), 0);
    },
  );
  test(
    'distinct days, weeks, months and Saturday pairs survive restarts',
    () async {
      for (var i = 1; i <= 5; i++) {
        play(i, local: true);
      }
      expect(book.progress(Prize.brunch), 1);
      expect(book.progress(Prize.commute), 1);
      expect(book.progress(Prize.rainbow), 1);
      expect(book.progress(Prize.lunar), 1);
      expect(book.progress(Prize.almanac), 1);
      await book.flush();
      load(disk);
      now = DateTime(2027, 1, 3, 9);
      play(6);
      expect(book.owns(Prize.shrine), false);
      expect(book.progress(Prize.almanac), 2);
      now = DateTime(2027, 1, 9, 11);
      play(7);
      await book.flush();
      load(disk);
      now = DateTime(2027, 1, 10, 15);
      play(8);
      expect(book.owns(Prize.shrine), true);
      expect(book.progress(Prize.almanac), 3);
      expect(book.progress(Prize.brunch), 2);
      expect(book.progress(Prize.lunar), 2);
      expect(book.progress(Prize.sunbird), 3);
      expect(book.missingParts(Prize.sunbird), [4]);
      expect(book.missingParts(Prize.leaves), [2, 3]);
      expect(book.missingParts(Prize.rainbow), [1, 2, 3, 4, 5]);
      expect(book.missingParts(Prize.lunar), List.generate(10, (i) => i + 2));
    },
  );
  test(
    'stories are grouped across downloads and streaming and daily mix resets',
    () async {
      expect(
        seriesStamp(package: 'a', detail: 'url', root: 98),
        EpisodeDownloadRequest.hashIdentity(['canonical-series', 98]),
      );
      expect(
        seriesStamp(package: 'a', detail: 'url'),
        EpisodeDownloadRequest.hashIdentity(['source-series', 'a', 'url']),
      );
      play(1, series: 1);
      play(1, series: 2);
      play(2, series: 1, local: true);
      play(3, series: 2);
      await book.flush();
      load(disk);
      play(4, series: 1);
      expect(book.progress(Prize.helmet), 1);
      expect(book.progress(Prize.regular), 3);
      expect(book.progress(Prize.soda), 2);
      now = now.add(const Duration(days: 1));
      play(5, series: 3);
      expect(book.progress(Prize.soda), 2);
      play(6, series: 4);
      await book.flush();
      load(disk);
      play(7, series: 5);
      expect(book.owns(Prize.soda), true);
      expect(book.owns(Prize.garden), true);
      expect(disk.toString(), isNot(contains('private/')));
    },
  );
  test(
    'mixed playback, lengths, time slots and civil days use exact boundaries',
    () async {
      play(1, to: 19);
      play(1, from: 19, local: true);
      expect(book.owns(Prize.airmail), false);
      play(2, to: 20);
      play(3, to: 20);
      await book.flush();
      load(disk);
      now = DateTime(2027, 1, 1, 22);
      play(2, from: 20, local: true);
      expect(book.owns(Prize.airmail), true);
      expect(book.owns(Prize.postcard), false);
      expect(book.progress(Prize.sunbird), 1);
      now = DateTime(2027, 1, 2, 6);
      play(3, from: 20);
      expect(book.owns(Prize.postcard), true);
      play(4, duration: 600);
      play(5, duration: 3599);
      expect(book.progress(Prize.festivalPass), 2);
      expect(book.owns(Prize.cinema), false);
      play(6, duration: 3600);
      expect(book.owns(Prize.festivalPass), true);
      expect(book.owns(Prize.cinema), true);
    },
  );
  test('all 50 attainable, final trophy requires every other piece', () async {
    play(1, room: true);
    for (int i = 2; i <= 6; i++) {
      play(i, to: 20);
    }
    now = DateTime(2026, 12, 27, 19);
    play(7, duration: 1440);
    play(8, duration: 4000);
    now = DateTime(2027, 1, 2, 8);
    for (int i = 2; i <= 6; i++) {
      play(i, from: 20, local: true, series: i);
    }
    for (int i = 9; i < 1000; i++) {
      final day = i - 9;
      now = DateTime(2027, 1, 9 + day, [8, 12, 15, 19][day % 4]);
      play(i, local: day >= 10, room: day < 10, series: 1 + i % 30);
      if (i == 55) {
        book
          ..pin(Prize.pilot)
          ..pin(Prize.reel)
          ..decorate(Scenery.bloom)
          ..decorate(Scenery.ridge)
          ..unpin(Prize.reel);
      }
      if (i % 10 == 0) await book.flush();
    }
    expect(Prize.values.where((p) => !book.owns(p)), [
      Prize.thousand,
      Prize.legend,
    ]);
    expect(book.progress(Prize.legend), 48);
    play(1000);
    expect(book.earnedCount, Prize.values.length);
    await book.flush();
    load(disk);
    expect(book.earnedCount, Prize.values.length);
    expect(book.count(Milestone.collection), Prize.values.length - 2);
    expect(book.progress(Prize.legend), 49);
    expect(book.owns(Prize.harmony), true);
    expect(book.progress(Prize.curator), 12);
  });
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
