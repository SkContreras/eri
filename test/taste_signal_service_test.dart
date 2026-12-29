import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/taste_signal_service.dart';

void main() {
  test('continuous playback extends one range, seeking back can bridge earlier ranges', () {
    final ranges = <List<int>>[];
    TasteSignalService.recordRange(ranges, 0, 2);
    final first = ranges.single;
    for (var i = 2; i < 600; i += 2) {
      TasteSignalService.recordRange(ranges, i, i + 2);
    }
    expect(ranges.single, same(first));
    expect(ranges, [[0, 600]]);
    TasteSignalService.recordRange(ranges, 810, 900);
    TasteSignalService.recordRange(ranges, 720, 750);
    TasteSignalService.recordRange(ranges, 580, 850);
    TasteSignalService.recordRange(ranges, 40, 45);
    expect(ranges, [[0, 900]]);
  });

  test('fragmented samples stay bounded and match a full merge after each seek', () {
    final recorded = <List<int>>[];
    var expected = <List<int>>[];
    void check(int start, int end) {
      TasteSignalService.recordRange(recorded, start, end);
      expected = TasteSignalService.mergeRanges([...expected, [start, end]])
          .take(256).toList();
      expect(recorded, expected);
    }

    for (var i = 0; i < 300; i++) {
      check(i * 5, i * 5 + 2);
    }
    expect(recorded, hasLength(256));
    check(13, 1300);
    check(3, 14);
    check(0, 4);
    check(5000, 5000);
    check(-1, 10000);
    expect(recorded, [[0, 1300]]);
  });

  test('coverage clips unordered input without changing cached rows or trusting malformed pairs', () {
    final ranges = [[70, 110], [35, 45], [-1, 30], [30, 60], [20, 10]];
    final original = [for (final pair in ranges) List<int>.of(pair)];
    expect(TasteSignalService.coveredSeconds(ranges, duration: 100), 90);
    expect(TasteSignalService.episodeComplete(ranges, 100), isTrue);
    expect(TasteSignalService.episodeComplete(ranges, 0), isFalse);
    expect(ranges, original);
    expect(TasteSignalService.readRanges([null, [1], ['10', 22], [1, 2, 3], [7, 10]]), [[7, 10]]);
  });

  final now = DateTime.utc(2026,12,6);
  test('recent signals weigh more than older ones', () {
    expect(TasteSignalService.recency(4, now, now), 12);
    expect(TasteSignalService.recency(4, now.subtract(const Duration(days:90)), now), 8);
    expect(TasteSignalService.recency(4, now.subtract(const Duration(days:365)), now), 4);
    expect(TasteSignalService.recency(-5, now, now), -15);
  });
  test('activity distinguishes brief, recent and frequent viewing', () {
    expect(TasteSignalService.activityWeight(watchedSeconds:20, activeDays:1,last:now,now:now),1);
    expect(TasteSignalService.activityWeight(watchedSeconds:600, activeDays:1,last:now,now:now),2);
    expect(TasteSignalService.activityWeight(watchedSeconds:1800, activeDays:3,last:now,now:now),3);
    expect(TasteSignalService.activityWeight(watchedSeconds:1800, activeDays:1,last:now,now:now),2);
  });
  test('overlapping coverage is not counted twice; seeking near the end is insufficient', () {
    expect(TasteSignalService.coveredSeconds([[0,500],[300,700]]),700);
    expect(TasteSignalService.episodeComplete([[950,1000]],1000),isFalse);
    expect(TasteSignalService.episodeComplete([[0,450],[450,910]],1000),isTrue);
  });
  test('a series requires all episodes and matching finished catalog metadata', () {
    final episode = {'duration':1000,'ranges':[[0,910]]};
    final group = {'count':2,'episodes':{'1':episode}};
    final media = {'status':'FINISHED','episodes':2};
    expect(TasteSignalService.seriesComplete(media,[group]),isFalse);
    final complete = {'count':2,'episodes':{'0':episode,'1':episode}};
    expect(TasteSignalService.seriesComplete(media,[complete]),isTrue);
    expect(TasteSignalService.seriesComplete({'status':'RELEASING','episodes':2},[complete]),isFalse);
    expect(TasteSignalService.seriesComplete({'status':'FINISHED','episodes':3},[complete]),isFalse);
  });
  test('same day across duplicate sources is counted conservatively', () {
    final groups = [
      {'at':now.millisecondsSinceEpoch,'days':{'2026-12-06':600,'2026-12-05':600}},
      {'at':now.millisecondsSinceEpoch,'days':{'2026-12-06':600,'2026-12-04':600,'2026-01-01':1000}}
    ];
    final result = TasteSignalService.activity(groups,now);
    expect(result.days,3);
    expect(result.seconds,1800);
  });

  test('coverage uses clipped, merged ranges and does not sum duplicate servers', () {
    final episode = {'duration': 1000, 'ranges': [[0, 700], [500, 1200]]};
    final groups = [
      {'count': 2, 'episodes': {'0': episode, '1': episode, '2': episode}},
      {'count': 2, 'episodes': {'0': episode}},
    ];
    expect(TasteSignalService.coverageSeconds(groups), 2000);
    expect(TasteSignalService.coverageSeconds([]), 0);
  });

  test('progress buckets change at useful intervals, not every playback write', () {
    expect(TasteSignalService.activityBucket(0), 0);
    expect(TasteSignalService.activityBucket(59), 0);
    expect(TasteSignalService.activityBucket(60), 1);
    expect(TasteSignalService.activityBucket(899), 1);
    expect(TasteSignalService.activityBucket(900), 2);
  });
}
