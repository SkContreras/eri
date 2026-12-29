import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

void main() {
  late Directory temp;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eri-source-progress-');
    JiruHubStorage.settings = await Hive.openBox<dynamic>(
      'progress',
      path: temp.path,
    );
  });
  setUp(() => JiruHubStorage.settings.clear());
  tearDownAll(() async {
    await JiruHubStorage.settings.close();
    await temp.delete(recursive: true);
  });

  const key = (releaseId: 57, number: 1);
  Future<void> record(String source, int seconds, {bool finished = false}) =>
      EpisodeProgressStore.record(
        package: source,
        url: '/show',
        group: 0,
        episodeName: 'Episode 1',
        episodeUrl: '/1',
        position: seconds,
        duration: 1426,
        completed: finished,
        canonicalKey: key,
        scope: source,
      );

  test(
    'a source handoff preserves completion and the latest position',
    () async {
      await record('first', 1426, finished: true);
      await record('mirror', 30);
      final shared = EpisodeProgressStore.canonical(key)!;
      expect(shared.completed, isTrue);
      expect(shared.position, 30);
      expect(shared.scope, 'mirror');
      expect(
        EpisodeProgressStore.canonical((releaseId: 58, number: 1)),
        isNull,
      );
      expect(
        EpisodeProgressStore.canonical((releaseId: 57, number: 0)),
        isNull,
      );

      await EpisodeProgressStore.markWatched(
        package: 'mirror',
        url: '/show',
        group: 0,
        episodeName: 'Episode 1',
        episodeUrl: '/1',
        watched: false,
        canonicalKey: key,
      );
      final stale = EpisodeProgressStore.read('first', '/show').values.single;
      expect(
        EpisodeProgressStore.reconcile(
          EpisodeProgressStore.canonical(key),
          stale,
        )?.completed,
        isFalse,
      );
      await record('first', 41);
      expect(EpisodeProgressStore.canonical(key)?.completed, isFalse);
      await record('first', 1426, finished: true);
      expect(EpisodeProgressStore.canonical(key)?.completed, isTrue);
    },
  );

  test(
    'verified catalog repairs equal-time conflicting flags without inferring unseen episodes',
    () async {
      final release = OfficialInstallment(
        id: 57,
        title: 'Example',
        aliases: ['Example'],
        format: 'TV',
        count: 2,
        date: '2024-01-01',
        finished: true,
        prequels: {},
        sequels: {},
        related: {},
      );
      final catalog = UnifiedEpisodeCatalog.build(
        OfficialAnimeStructure.build(release, [release]),
        null,
        [
          CatalogSourceDetail(
            package: 'first',
            version: '1',
            name: 'First',
            url: '/show',
            releaseHint: 57,
            verifiedRelease: true,
            detail: ExtensionDetail(
              title: 'Example',
              episodes: [
                ExtensionEpisodeGroup(
                  title: 'Sub',
                  urls: [
                    for (var i = 1; i <= 2; i++)
                      ExtensionEpisode(name: 'Episode $i', url: '/$i'),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
      final data = {
        EpisodeProgressStore.titleKey('first', '/show'): {
          EpisodeProgressStore.episodeKey(
            0,
            'Episode 1',
            '/1',
          ): const EpisodeProgress(
            1425,
            1426,
            completed: true,
            savedAt: 20,
          ).toMap(),
          EpisodeProgressStore.episodeKey(0, 'Episode 2', '/2'):
              const EpisodeProgress(1425, 1426, savedAt: 20).toMap(),
        },
        '["canonical-release",57]': {
          '1': const EpisodeProgress(1425, 1426, savedAt: 20).toMap(),
        },
      };
      await JiruHubStorage.setSetting(SettingKey.episodeProgress, data);
      await EpisodeProgressStore.migrate(catalog);
      final fixed = EpisodeProgressStore.canonical(key)!;
      expect(fixed.completed, isTrue);
      expect(fixed.position, 1425);
      expect(fixed.savedAt, 20);
      expect(
        EpisodeProgressStore.canonical((releaseId: 57, number: 2))?.completed,
        isFalse,
      );
      final first = JiruHubStorage.progress.read();
      await EpisodeProgressStore.migrate(catalog);
      expect(JiruHubStorage.progress.read(), same(first));
    },
  );
}
