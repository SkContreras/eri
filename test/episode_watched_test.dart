import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

void main() {
  test(
    'manual watch status works without a duration and survives progress, in both catalogs',
    () async {
      final temp = await Directory.systemTemp.createTemp('eri-watched-');
      final box = JiruHubStorage.settings = await Hive.openBox<dynamic>(
        'marks',
        path: temp.path,
      );
      addTearDown(() async {
        await box.close();
        await temp.delete(recursive: true);
      });
      const key = (releaseId: 44, number: 5);
      Future<void> mark(bool watched) => EpisodeProgressStore.markWatched(
        package: 'a',
        url: '/show',
        group: 0,
        episodeName: '5',
        episodeUrl: 'ep5',
        watched: watched,
        canonicalKey: key,
      );
      EpisodeProgress? local() => EpisodeProgressStore.read(
        'a',
        '/show',
      )[EpisodeProgressStore.episodeKey(0, '5', 'ep5')];
      await mark(true);
      expect(local()?.completed, isTrue);
      expect(local()?.duration, 0);
      expect(local()?.fraction, 1);
      expect(EpisodeProgressStore.canonical(key)?.manual, isTrue);
      expect(
        EpisodeProgressStore.canonical((releaseId: 45, number: 5)),
        isNull,
      );
      await EpisodeProgressStore.record(
        package: 'a',
        url: '/show',
        group: 0,
        episodeName: '5',
        episodeUrl: 'ep5',
        position: 200,
        duration: 1400,
        canonicalKey: key,
      );
      expect(local()?.completed, isTrue);
      expect(EpisodeProgressStore.canonical(key)?.completed, isTrue);
      await mark(false);
      expect(local()?.completed, isFalse);
      expect(EpisodeProgressStore.canonical(key)?.completed, isFalse);
      expect(EpisodeProgressStore.canonical(key)?.position, 0);
      expect(EpisodeProgressStore.canonical(key)?.duration, 1400);
      expect(
        EpisodeProgress.decode({
          'position': 0,
          'duration': 0,
          'completed': true,
        }),
        isNull,
      );
      expect(box.keys, [SettingKey.episodeProgress]);
    },
  );
}
