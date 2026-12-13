import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/episode_ordinal.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'package:jiruhub/data/services/episode_timeline.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

const _package = 'fixture.source';
const _url = 'https://fixture.example/series/river';

class _MemorySettings extends Fake implements Box<dynamic> {
  final entriesByKey = <dynamic, dynamic>{};
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      entriesByKey[key] ?? defaultValue;
  @override
  Future<void> put(dynamic key, dynamic value) async {
    entriesByKey[key] = value;
  }
}

History _history({
  String package = _package,
  String url = _url,
  int at = 50,
  ExtensionType type = ExtensionType.bangumi,
}) => History()
  ..id = 17
  ..package = package
  ..url = url
  ..type = type
  ..title = 'River'
  ..episodeGroupId = 0
  ..episodeId = 0
  ..episodeTitle = 'Episode 1'
  ..progress = '20'
  ..totalProgress = '1200'
  ..date = DateTime.fromMillisecondsSinceEpoch(at);

ExtensionDetail _detail({
  String title = 'River',
  String? cover = 'https://fixture.example/cover.jpg',
  List<ExtensionEpisode>? episodes,
}) => ExtensionDetail(
  title: title,
  cover: cover,
  episodes: [
    ExtensionEpisodeGroup(
      title: 'Subtitles',
      urls:
          episodes ??
          [
            ExtensionEpisode(
              name: 'Episode 1',
              url: 'https://fixture.example/1',
            ),
            ExtensionEpisode(
              name: 'Episode 2',
              url: 'https://fixture.example/2',
            ),
            ExtensionEpisode(
              name: 'Episode 3',
              url: 'https://fixture.example/3',
            ),
          ],
    ),
  ],
);

JiruHubDetail _cached({
  String package = _package,
  String url = _url,
  ExtensionDetail? detail,
  int updated = 50,
}) => JiruHubDetail()
  ..package = package
  ..url = url
  ..data = jsonEncode((detail ?? _detail()).toJson())
  ..updateTime = DateTime.fromMillisecondsSinceEpoch(updated);

Map<String, Object> _progress(
  int at, {
  int position = 600,
  int duration = 1200,
  EpisodeTimelineBinding? timeline,
}) => EpisodeProgress(
  position,
  duration,
  savedAt: at,
  edition: timeline?.edition.name,
  scope: timeline?.scope,
).toMap();

Map<String, Object> _sourceRows(
  Map<String, Object> rows, {
  String package = _package,
  String url = _url,
}) => {EpisodeProgressStore.titleKey(package, url): rows};

String _episode(int number, {int group = 0, String? name}) =>
    EpisodeProgressStore.episodeKey(
      group,
      name ?? 'Episode $number',
      'https://fixture.example/$number',
    );

EpisodeTimelineBinding _timeline() => EpisodeTimelineBinding(
  package: _package,
  version: '1',
  detailUrl: _url,
  key: (releaseId: 123, number: 4),
  canonicalDuration: 1200,
  edition: EpisodeEdition.television,
  segments: const [
    EpisodeSegment(
      group: 0,
      index: 0,
      url: 'https://fixture.example/1',
      mediaDuration: 700,
      start: 100,
      end: 700,
      canonicalStart: 0,
    ),
    EpisodeSegment(
      group: 0,
      index: 1,
      url: 'https://fixture.example/2',
      mediaDuration: 900,
      start: 200,
      end: 800,
      canonicalStart: 600,
    ),
  ],
);

Map<String, Object> _canonicalRows(
  EpisodeTimelineBinding binding,
  Map<String, Object> progress,
) => {
  jsonEncode(['canonical-release', binding.key.releaseId]): {
    binding.key.number.toString(): progress,
  },
};

void main() {
  test('mark a restored interval complete without writing a physical position', () async {
    final settings = _MemorySettings();
    JiruHubStorage.settings = settings;
    final binding = _timeline();
    await EpisodeProgressStore.recordWindow(EpisodePlaybackWindow(binding, 0), 250);
    List<History> restored() => HomePlaybackHistory.restore(
      histories: [], details: [_cached()],
      progressSnapshot: settings.get(SettingKey.episodeProgress),
    );
    final entry = restored().single as RestoredPlaybackHistory;
    await EpisodeProgressStore.completeHistory(
      history: entry, timeline: entry.timeline, episodeUrl: entry.episodeUrl,
      savedAt: entry.date.millisecondsSinceEpoch + 10,
    );
    expect(restored().single.progress, '1200');
    expect(EpisodeProgressStore.canonical(binding.key)?.completed, isTrue);
    expect(EpisodeProgressStore.read(_package, _url), isEmpty);
    await expectLater(EpisodeProgressStore.completeHistory(
      history: entry, timeline: entry.timeline, episodeUrl: entry.episodeUrl,
      savedAt: entry.date.millisecondsSinceEpoch + 20,
    ), throwsStateError);
  });

  test('finish the exact episode, then delete only its source and canonical mirrors', () async {
    final settings = _MemorySettings();
    JiruHubStorage.settings = settings;
    for (final i in [1, 2, 3]) {
      final package = i == 3 ? 'other' : _package;
      final address = 'https://fixture.example/$i';
      await EpisodeProgressStore.record(
        package: package, url: _url, group: 0, episodeName: 'Episode $i',
        episodeUrl: address, position: 371, duration: 1200,
        canonicalKey: (releaseId: 1, number: i),
        scope: jsonEncode([package, '1', _url, 0, address]),
        edition: EpisodeEdition.television,
      );
    }
    final first = EpisodeProgressStore.read(_package, _url)[_episode(1)]!;
    await EpisodeProgressStore.completeHistory(
      history: _history(at: first.savedAt), timeline: null,
      episodeUrl: 'https://fixture.example/1', savedAt: first.savedAt + 50,
    );
    EpisodeProgress? shared(int i) => EpisodeProgressStore.canonical((releaseId: 1, number: i));
    expect(shared(1)?.completed, isTrue);
    expect(shared(2)?.position, 371);
    expect(EpisodeProgressStore.read(_package, _url)[_episode(1)]?.position, 1200);
    expect(HomePlaybackHistory.restore(histories: [], details: [_cached()],
        progressSnapshot: settings.get(SettingKey.episodeProgress)).single.progress, '1200');
    await EpisodeProgressStore.remove(_package, _url);
    expect(shared(1), isNull);
    expect(shared(2), isNull);
    expect(shared(3)?.position, 371);
    expect(EpisodeProgressStore.read(_package, _url), isEmpty);
  });

  test(
    'deleting a source removes its canonical-only history without changing other origins',
    () async {
      final settings = _MemorySettings();
      JiruHubStorage.settings = settings;
      final own = _timeline();
      final anotherPackage = EpisodeTimelineBinding(
        package: 'another.source',
        version: own.version,
        detailUrl: own.detailUrl,
        key: (releaseId: own.key.releaseId, number: 5),
        canonicalDuration: own.canonicalDuration,
        edition: own.edition,
        segments: own.segments,
      );
      const otherUrl = 'https://fixture.example/series/other';
      final anotherUrl = EpisodeTimelineBinding(
        package: own.package,
        version: own.version,
        detailUrl: otherUrl,
        key: (releaseId: own.key.releaseId, number: 6),
        canonicalDuration: own.canonicalDuration,
        edition: own.edition,
        segments: own.segments,
      );
      for (final binding in [own, anotherPackage, anotherUrl]) {
        await EpisodeProgressStore.recordWindow(
          EpisodePlaybackWindow(binding, 1),
          700,
        );
      }
      final titleKey = jsonEncode(['canonical-release', own.key.releaseId]);
      final before = Map<Object?, Object?>.of(
        settings.get(SettingKey.episodeProgress) as Map,
      );
      final canonical = Map<Object?, Object?>.of(before[titleKey] as Map)
        ..['7'] = EpisodeProgress(
          100,
          1200,
          savedAt: 100,
          scope: 'malformed',
        ).toMap()
        ..['8'] = EpisodeProgress(100, 1200, savedAt: 100).toMap();
      before[titleKey] = canonical;
      await settings.put(SettingKey.episodeProgress, before);
      final serializedBefore = jsonEncode(before);
      final details = [
        _cached(),
        _cached(package: 'another.source'),
        _cached(url: otherUrl),
      ];
      expect(
        HomePlaybackHistory.restore(
          histories: [],
          progressSnapshot: before,
          details: details,
        ),
        hasLength(3),
      );

      await EpisodeProgressStore.remove(_package, _url);

      final after = settings.get(SettingKey.episodeProgress) as Map;
      final remaining = after[titleKey] as Map;
      expect(remaining.containsKey('4'), isFalse);
      expect(remaining.keys, containsAll(['5', '6', '7', '8']));
      expect(jsonEncode(before), serializedBefore);
      final restored = HomePlaybackHistory.restore(
        histories: [],
        progressSnapshot: after,
        details: details,
      );
      expect(restored, hasLength(2));
      expect(
        restored.any((h) => h.package == _package && h.url == _url),
        isFalse,
      );
      expect(restored.any((h) => h.package == 'another.source'), isTrue);
      expect(restored.any((h) => h.url == otherUrl), isTrue);

      // A sole canonical row disappears completely after the same operation.
      await settings.put(
        SettingKey.episodeProgress,
        _canonicalRows(own, _progress(300, timeline: own)),
      );
      await EpisodeProgressStore.remove(_package, _url);
      expect(settings.get(SettingKey.episodeProgress), isEmpty);
      expect(
        HomePlaybackHistory.restore(
          histories: [],
          progressSnapshot: settings.get(SettingKey.episodeProgress),
          details: details,
        ),
        isEmpty,
      );
    },
  );
  test(
    'restores the latest source episode by exact URL and keeps the cached index',
    () {
      final snapshot = _sourceRows({
        _episode(3): _progress(100),
        _episode(2, name: 'Old episode label'): _progress(300, position: 700),
        _episode(1): _progress(200),
      });
      final before = jsonEncode(snapshot);
      final rows = HomePlaybackHistory.restore(
        histories: [],
        progressSnapshot: snapshot,
        details: [
          _cached(
            detail: _detail(
              episodes: [
                ExtensionEpisode(
                  name: 'Episode 3',
                  url: 'https://fixture.example/3',
                ),
                ExtensionEpisode(
                  name: 'Episode 1',
                  url: 'https://fixture.example/1',
                ),
                ExtensionEpisode(
                  name: 'Episode 2',
                  url: 'https://fixture.example/2',
                ),
              ],
            ),
          ),
        ],
      );
      final result = rows.single as RestoredPlaybackHistory;
      expect(result.title, 'River');
      expect(result.episodeId, 2);
      expect(result.episodeTitle, 'Episode 2');
      expect(result.episodeUrl, 'https://fixture.example/2');
      expect(result.progress, '700');
      expect(result.totalProgress, '1200');
      expect(result.date.millisecondsSinceEpoch, 300);
      expect(result.timeline, isNull);
      expect(jsonEncode(snapshot), before);
    },
  );

  test('sorts sources by last playback and preserves non-video history', () {
    final comic = _history(
      package: 'comic',
      at: 250,
      type: ExtensionType.manga,
    );
    final snapshot = <String, Object>{
      ..._sourceRows({_episode(2): _progress(300)}),
      ..._sourceRows({_episode(1): _progress(100)}, package: 'second'),
    };
    final rows = HomePlaybackHistory.restore(
      histories: [comic],
      progressSnapshot: snapshot,
      details: [
        _cached(),
        _cached(package: 'second'),
      ],
    );
    expect(rows.map((h) => h.package), [_package, 'comic', 'second']);
    expect(identical(rows[1], comic), isTrue);
  });

  test('keeps newer stored history and never mutates a replaced row', () {
    final newer = _history(at: 500),
        older = _history(package: 'second', at: 10);
    final rows = HomePlaybackHistory.restore(
      histories: [older, newer],
      progressSnapshot: {
        ..._sourceRows({_episode(2): _progress(300)}),
        ..._sourceRows({_episode(3): _progress(600)}, package: 'second'),
      },
      details: [
        _cached(),
        _cached(package: 'second'),
      ],
    );
    expect(identical(rows[1], newer), isTrue);
    expect(rows.first.id, older.id);
    expect(rows.first.episodeId, 2);
    expect(older.episodeId, 0);
    expect(older.progress, '20');
  });

  test(
    'missing cache or unverified episodes cannot replace existing history',
    () {
      final existing = _history();
      final snapshot = _sourceRows({
        _episode(9): _progress(500),
        _episode(1, group: 5): _progress(600),
        'not json': _progress(700),
      });
      final rows = HomePlaybackHistory.restore(
        histories: [existing],
        progressSnapshot: snapshot,
        details: [_cached()],
      );
      expect(rows.single, same(existing));
      expect(
        HomePlaybackHistory.restore(
          histories: [],
          progressSnapshot: snapshot,
          details: [],
        ),
        isEmpty,
      );
    },
  );

  test('malformed detail and progress rows do not abort valid recovery', () {
    final broken = _cached(package: 'broken')..data = '{invalid json';
    final snapshot = <Object?, Object?>{
      ..._sourceRows({_episode(1): _progress(100)}),
      ..._sourceRows({_episode(2): _progress(900)}, package: 'broken'),
      'broken key': {},
      jsonEncode([_package, 'https://unseen.example']): 'not a map',
      20: [],
    };
    final rows = HomePlaybackHistory.restore(
      histories: [],
      progressSnapshot: snapshot,
      details: [broken, _cached()],
    );
    expect(rows.single.package, _package);
    for (final invalid in [
      {'position': -1, 'duration': 1200, 'savedAt': 100},
      {'position': 1, 'duration': 0, 'savedAt': 100},
      {'position': 1, 'duration': 1200, 'savedAt': 0},
      {'position': 1, 'duration': 1200, 'savedAt': 8640000000000001},
    ]) {
      expect(
        HomePlaybackHistory.restore(
          histories: [],
          progressSnapshot: _sourceRows({_episode(2): invalid}),
          details: [_cached()],
        ),
        isEmpty,
      );
    }
  });

  test(
    'duplicate episode URLs and equally recent distinct episodes stay ambiguous',
    () {
      expect(
        HomePlaybackHistory.restore(
          histories: [],
          progressSnapshot: _sourceRows({_episode(1): _progress(100)}),
          details: [
            _cached(
              detail: _detail(
                episodes: [
                  ExtensionEpisode(
                    name: 'One',
                    url: 'https://fixture.example/1',
                  ),
                  ExtensionEpisode(
                    name: 'Two',
                    url: 'https://fixture.example/1',
                  ),
                ],
              ),
            ),
          ],
        ),
        isEmpty,
      );
      final existing = _history(at: 50);
      final rows = HomePlaybackHistory.restore(
        histories: [existing],
        progressSnapshot: _sourceRows({
          _episode(1): _progress(100),
          _episode(2): _progress(100),
        }),
        details: [_cached()],
      );
      expect(rows.single, same(existing));
    },
  );

  test(
    'uses already available favorite metadata when cached text is empty',
    () {
      final favorite = Favorite()
        ..package = _package
        ..url = _url
        ..type = ExtensionType.bangumi
        ..title = 'Saved river'
        ..cover = '/local/poster.png';
      final rows = HomePlaybackHistory.restore(
        histories: [],
        favorites: [favorite],
        progressSnapshot: _sourceRows({_episode(1): _progress(100)}),
        details: [
          _cached(
            detail: _detail(title: '', cover: ''),
          ),
        ],
      );
      expect(rows.single.title, 'Saved river');
      expect(rows.single.cover, '/local/poster.png');
    },
  );

  test(
    'canonical-only playback restores a verified timeline and canonical progress',
    () {
      final binding = _timeline();
      final rows = HomePlaybackHistory.restore(
        histories: [],
        details: [_cached()],
        progressSnapshot: _canonicalRows(
          binding,
          _progress(300, position: 1100, timeline: binding),
        ),
      );
      final result = rows.single as RestoredPlaybackHistory;
      expect(result.timeline?.scope, binding.scope);
      expect(result.episodeUrl, 'https://fixture.example/2');
      expect(result.episodeId, 1);
      expect(result.episodeTitle, '4');
      expect(result.progress, '1100');
      expect(result.totalProgress, '1200');
      expect(result.timeline!.segments.last.physicalPosition(1100), 700);
    },
  );

  test(
    'canonical mismatches or changed cached segments cannot become playback rows',
    () {
      final binding = _timeline(),
          valid = _progress(300, timeline: _timeline());
      for (final bad in [
        {...valid, 'scope': '[]'},
        {...valid, 'duration': 999},
        {...valid, 'edition': 'bluray'},
      ]) {
        expect(
          HomePlaybackHistory.restore(
            histories: [],
            details: [_cached()],
            progressSnapshot: _canonicalRows(binding, bad),
          ),
          isEmpty,
        );
      }
      expect(
        HomePlaybackHistory.restore(
          histories: [],
          details: [_cached()],
          progressSnapshot: {
            jsonEncode(['canonical-release', 999]): {'4': valid},
          },
        ),
        isEmpty,
      );
      expect(
        HomePlaybackHistory.restore(
          histories: [],
          details: [
            _cached(
              detail: _detail(
                episodes: [
                  ExtensionEpisode(
                    name: 'Changed',
                    url: 'https://fixture.example/different',
                  ),
                ],
              ),
            ),
          ],
          progressSnapshot: _canonicalRows(binding, valid),
        ),
        isEmpty,
      );
    },
  );
}
