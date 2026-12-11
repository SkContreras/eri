import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Box<dynamic> settings;
  late LazyBox<dynamic> box;
  late HomeActivityStore store;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('home-activity-store-');
    Hive.init(directory.path);
    settings = await Hive.openBox('settings');
    JiruHubStorage.settings = settings;
  });

  setUp(() async {
    await settings.clear();
    await settings.put(SettingKey.homeOnlineDiscovery, true);
    box = await Hive.openLazyBox('home_activity');
    store = HomeActivityStore(box);
    JiruHubStorage.homeActivity = store;
    await box.clear();
  });

  tearDown(() async {
    JiruHubStorage.homeActivity = null;
    await box.close();
    store.playbackChanges.dispose();
    store.feedbackChanges.dispose();
  });

  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test('legacy maps migrate durably without double-counting or keeping settings blobs', () async {
    final key = PlaybackTasteStore.key('source', '/anime', 0);
    final row = {'package': 'source', 'url': '/anime', 'title': 'Anime',
      'count': 1, 'at': 123, 'days': {'2026-12-10': 60},
      'episodes': {'0': {'duration': 100, 'ranges': [[0, 60]]}}};
    final feedback = {'1': {'action': 'hide', 'at': 123}};
    final exposure = {1: 123};
    await settings.putAll({
      SettingKey.homePlaybackTaste: {key: row},
      SettingKey.homeFeedback: feedback,
      SettingKey.homeRecommendationHistory: exposure,
    });
    await store.migrate(settings);
    await store.migrate(settings);
    expect(settings.containsKey(SettingKey.homePlaybackTaste), isFalse);
    expect(settings.containsKey(SettingKey.homeFeedback), isFalse);
    expect(settings.containsKey(SettingKey.homeRecommendationHistory), isFalse);
    expect(await store.readPlayback(), {key: row});
    expect(await store.readMap(HomeActivityStore.feedbackKey), feedback);
    expect(await store.readMap(HomeActivityStore.exposureKey), exposure);

    await box.close();
    box = await Hive.openLazyBox('home_activity');
    store.playbackChanges.dispose();
    store.feedbackChanges.dispose();
    store = HomeActivityStore(box);
    JiruHubStorage.homeActivity = store;
    expect(await store.readPlayback(), {key: row});
    expect(await store.readMap(HomeActivityStore.feedbackKey), feedback);
  });

  test('concurrent checkpoints merge just one group; long URLs and deletion work', () async {
    final url = '/${List.filled(400, 'x').join()}';
    final now = DateTime.utc(2026, 12, 10);
    Future<void> record(String target, int start, int end) => PlaybackTasteStore.record(
      package: 'source', url: target, title: 'Anime', group: 0,
      count: 1, episode: 0, duration: 100, ranges: [[start, end]],
      watchedSeconds: end - start, now: now);
    await Future.wait([record(url, 0, 30), record(url, 30, 60), record('/other', 0, 20)]);
    final key = PlaybackTasteStore.key('source', url, 0);
    final data = await PlaybackTasteStore.read();
    expect(data.length, 2);
    expect(data[key]['episodes']['0']['ranges'], [[0, 60]]);
    expect(data[key]['days']['2026-12-10'], 60);
    expect(box.length, 2);
    expect(settings.containsKey(SettingKey.homePlaybackTaste), isFalse);
    await PlaybackTasteStore.remove('source', url);
    expect((await PlaybackTasteStore.read()).keys,
      [PlaybackTasteStore.key('source', '/other', 0)]);

    final pending = record('/other', 20, 40);
    await Future.wait([pending, PlaybackTasteStore.clear()]);
    expect(await PlaybackTasteStore.read(), isEmpty);
    await settings.put(SettingKey.homeOnlineDiscovery, false);
    await record('/other', 0, 30);
    expect(await store.readPlayback(), isEmpty);
  });
}
