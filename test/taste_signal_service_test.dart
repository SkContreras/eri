import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/taste_signal_service.dart';

void main() {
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
