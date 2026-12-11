import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/utils/extension.dart';

History history({String name = 'Episode 2', int index = 1}) => History()
  ..package = 'source'
  ..url = '/anime'
  ..title = 'Anime'
  ..type = ExtensionType.bangumi
  ..episodeGroupId = 0
  ..episodeId = index
  ..episodeTitle = name
  ..progress = '300'
  ..totalProgress = '1200';

ExtensionDetail detail(List<int> numbers, {String title = 'Anime'}) =>
    ExtensionDetail(
      title: title,
      episodes: [
        ExtensionEpisodeGroup(
          title: 'Subtitulado',
          urls: [
            for (final number in numbers)
              ExtensionEpisode(name: 'Episode $number', url: '/$number'),
          ],
        ),
      ],
    );

HistoryPlaybackIntent intent({Map<String, EpisodeProgress>? progress}) =>
    HistoryPlaybackIntent.fromHistory(
      history(),
      progress:
          progress ??
          {
            EpisodeProgressStore.episodeKey(0, 'Episode 2', '/2'):
                const EpisodeProgress(300, 1200, savedAt: 20),
          },
    );

final release = OfficialInstallment(
  id: 1,
  title: 'Anime',
  aliases: ['Anime'],
  format: 'TV',
  count: 2,
  date: '2025-01-01',
  finished: true,
  prequels: {},
  sequels: {},
  related: {},
);

CatalogSourceDetail source(ExtensionDetail data) => CatalogSourceDetail(
  package: 'source',
  version: '1',
  name: 'Source',
  url: '/anime',
  detail: data,
  releaseHint: 1,
  verifiedRelease: true,
);

class Runtime extends ExtensionService {
  Runtime() {
    extension = Extension(
      package: 'source',
      name: 'Source',
      version: '1',
      author: '',
      lang: '',
      license: '',
      type: ExtensionType.bangumi,
      webSite: '',
    );
    isinit = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'stable saved URL follows an episode reordered within its audio group',
    () {
      final selected = intent().episodeFor(
        detail([2, 1]),
        package: 'source',
        url: '/anime',
      );
      expect(selected, (group: 0, index: 0));
      expect(
        intent().episodeFor(detail([1, 3]), package: 'source', url: '/anime'),
        isNull,
      );
    },
  );

  test(
    'never transfers a home resume intent across source, title or detail URL',
    () {
      final request = intent();
      expect(
        request.episodeFor(detail([1, 2]), package: 'other', url: '/anime'),
        isNull,
      );
      expect(
        request.episodeFor(detail([1, 2]), package: 'source', url: '/season-2'),
        isNull,
      );
      expect(
        request.episodeFor(
          detail([1, 2], title: 'Anime Season 2'),
          package: 'source',
          url: '/anime',
        ),
        isNull,
      );
      expect(
        request.episodeFor(
          detail([1, 2], title: ' ANIME '),
          package: 'source',
          url: '/anime',
        ),
        (group: 0, index: 1),
      );
    },
  );

  test(
    'ambiguous URLs and moved audio groups fall back to the detail page',
    () {
      final ambiguous = intent(
        progress: {
          EpisodeProgressStore.episodeKey(0, 'Episode 2', '/2'):
              const EpisodeProgress(300, 1200, savedAt: 20),
          EpisodeProgressStore.episodeKey(0, 'Episode 2', '/different'):
              const EpisodeProgress(300, 1200, savedAt: 20),
        },
      );
      expect(
        ambiguous.episodeFor(detail([1, 2]), package: 'source', url: '/anime'),
        isNull,
      );
      final moved = ExtensionDetail(
        title: 'Anime',
        episodes: [
          ExtensionEpisodeGroup(
            title: 'Latino',
            urls: [ExtensionEpisode(name: 'Episode 2', url: '/dub/2')],
          ),
          detail([1, 2]).episodes!.single,
        ],
      );
      expect(
        intent().episodeFor(moved, package: 'source', url: '/anime'),
        isNull,
      );
      expect(
        intent().episodeFor(detail([2, 2]), package: 'source', url: '/anime'),
        isNull,
      );
    },
  );

  test(
    'legacy history only accepts the unchanged index and unique episode name',
    () {
      final legacy = intent(progress: {});
      expect(
        legacy.episodeFor(detail([1, 2]), package: 'source', url: '/anime'),
        (group: 0, index: 1),
      );
      expect(
        legacy.episodeFor(detail([2, 1]), package: 'source', url: '/anime'),
        isNull,
      );
      expect(
        legacy.episodeFor(detail([2, 2]), package: 'source', url: '/anime'),
        isNull,
      );
    },
  );

  test(
    'a restored history retains its validated URL even without legacy index evidence',
    () {
      final restored = RestoredPlaybackHistory(episodeUrl: '/2')
        ..package = 'source'
        ..url = '/anime'
        ..title = 'Anime'
        ..type = ExtensionType.bangumi
        ..episodeGroupId = 0
        ..episodeId = 1
        ..episodeTitle = 'Episode 2'
        ..progress = '300'
        ..totalProgress = '1200';
      final request = HistoryPlaybackIntent.fromHistory(restored, progress: {});
      expect(
        request.episodeFor(detail([2, 1]), package: 'source', url: '/anime'),
        (group: 0, index: 0),
      );
    },
  );

  test(
    'verified normal episodes keep their canonical key and exact source destination',
    () {
      final data = detail([1, 2]);
      final catalog = UnifiedEpisodeCatalog.build(
        OfficialAnimeStructure.build(release, []),
        null,
        [source(data)],
      );
      final selected = intent().resolve(
        data,
        package: 'source',
        url: '/anime',
        version: '1',
        catalog: catalog,
      )!;
      expect(selected.canonical?.key, (releaseId: 1, number: 2));
      expect(selected.destination?.episode.url, '/2');
      expect(selected.destination?.group, 0);
    },
  );

  test(
    'canonical windows require the same reviewed timeline and never play a whole physical file',
    () {
      final binding = EpisodeTimelineBinding(
        package: 'source',
        version: '1',
        detailUrl: '/anime',
        key: (releaseId: 1, number: 2),
        canonicalDuration: 1200,
        edition: EpisodeEdition.television,
        segments: [
          const EpisodeSegment(
            group: 0,
            index: 0,
            url: '/double',
            mediaDuration: 2400,
            start: 1200,
            end: 2400,
            canonicalStart: 0,
          ),
        ],
      );
      final data = ExtensionDetail(
        title: 'Anime',
        episodes: [
          ExtensionEpisodeGroup(
            title: 'Subtitulado',
            edition: 'TV',
            urls: [
              ExtensionEpisode(
                name: 'Episodes 1-2',
                url: '/double',
                durationSeconds: 2400,
              ),
            ],
          ),
        ],
      );
      final restored =
          RestoredPlaybackHistory(episodeUrl: '/double', timeline: binding)
            ..package = 'source'
            ..url = '/anime'
            ..title = 'Anime'
            ..type = ExtensionType.bangumi
            ..episodeGroupId = 0
            ..episodeId = 0
            ..episodeTitle = 'Episode 2'
            ..progress = '300'
            ..totalProgress = '1200';
      final request = HistoryPlaybackIntent.fromHistory(restored, progress: {});
      final catalog = UnifiedEpisodeCatalog.build(
        OfficialAnimeStructure.build(release, []),
        null,
        [source(data)],
        timelines: [binding],
      );
      final selected = request.resolve(
        data,
        package: 'source',
        url: '/anime',
        version: '1',
        catalog: catalog,
      )!;
      expect(selected.canonical?.key, binding.key);
      expect(selected.destination?.timeline?.scope, binding.scope);
      expect(
        request.resolve(data, package: 'source', url: '/anime', version: '1'),
        isNull,
      );
      expect(
        request.resolve(
          data,
          package: 'source',
          url: '/anime',
          version: '2',
          catalog: catalog,
        ),
        isNull,
      );
      final stale = ExtensionDetail(
        title: 'Anime',
        episodes: [
          ExtensionEpisodeGroup(
            title: '',
            urls: [ExtensionEpisode(name: 'Episodes 1-2', url: '/changed')],
          ),
        ],
      );
      expect(
        request.resolve(
          stale,
          package: 'source',
          url: '/anime',
          version: '1',
          catalog: catalog,
        ),
        isNull,
      );
    },
  );

  test(
    'detail consumes resume once only after loading and rejects an unavailable runtime',
    () {
      final runtime = Runtime();
      final previous = ExtensionUtils.runtimes['source'];
      ExtensionUtils.runtimes['source'] = runtime;
      final controller = DetailPageController(package: 'source', url: '/anime')
        ..runtime.value = runtime
        ..detail = detail([1, 2]);
      try {
        expect(controller.takeHistoryPlayback(intent()), isNull);
        controller.isLoading.value = false;
        controller.aniListID.value = '1';
        controller.structureLoading.value = true;
        controller.catalogLoading.value = true;
        expect(controller.historyPlaybackPending(intent()), isTrue);
        controller.unifiedCatalog.value = UnifiedEpisodeCatalog.build(
          OfficialAnimeStructure.build(release, []), null,
          [source(controller.detail!)],
        );
        // The exact original source is ready; optional metadata/probes must not
        // delay the resume request until their unrelated work finishes.
        expect(controller.historyPlaybackPending(intent()), isFalse);
        expect(controller.takeHistoryPlayback(intent())?.index, 1);
        expect(controller.takeHistoryPlayback(intent()), isNull);
        final missing = DetailPageController(package: 'source', url: '/anime')
          ..runtime.value = runtime
          ..detail = detail([1, 2])
          ..isLoading.value = false;
        ExtensionUtils.runtimes.remove('source');
        expect(missing.takeHistoryPlayback(intent()), isNull);
        missing.scrollController.dispose();
      } finally {
        controller.scrollController.dispose();
        if (previous == null) {
          ExtensionUtils.runtimes.remove('source');
        } else {
          ExtensionUtils.runtimes['source'] = previous;
        }
      }
    },
  );
}
