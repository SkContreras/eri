import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';

class _Source extends ExtensionService {
  _Source(String package, {this.lookup, this.load, ExtensionDetail? detail})
    : fixture = detail ?? _detail() {
    extension = Extension(
      package: package,
      name: package,
      version: '1',
      author: '',
      lang: '',
      license: '',
      type: ExtensionType.bangumi,
      webSite: '',
    );
    isinit = true;
  }
  final Future<List<ExtensionListItem>> Function(String)? lookup;
  final Future<ExtensionDetail> Function(String)? load;
  final ExtensionDetail fixture;
  final queries = <String>[];
  final details = <String>[];
  final watches = <String>[];

  @override
  Future<List<ExtensionListItem>> search(
    String kw,
    int page, {
    Map<String, List<String>>? filter,
  }) {
    queries.add(kw);
    return lookup?.call(kw) ??
        Future.value([ExtensionListItem(title: fixture.title, url: '/anime')]);
  }

  @override
  Future<ExtensionDetail> detail(String url) {
    details.add(url);
    return load?.call(url) ?? Future.value(fixture);
  }

  @override
  Future<Object?> watch(String url) async {
    watches.add(url);
    throw StateError('Resolving a scene card must not start a stream');
  }
}

SceneMatch _match({
  String title = 'Alias',
  String? episode = '2',
  bool ambiguous = false,
  List<String> synonyms = const [],
}) => SceneMatch(
  anilistId: 42,
  title: title,
  romaji: title,
  episode: episode,
  episodeIsAmbiguous: ambiguous,
  synonyms: synonyms,
  from: 30,
  to: 32,
  similarity: .98,
);

ExtensionEpisodeGroup _group(
  List<String> numbers, {
  String title = '',
  int? season,
  String? audio,
  String prefix = '',
}) => ExtensionEpisodeGroup(
  title: title,
  seasonNumber: season,
  audioLabel: audio,
  urls: [
    for (final number in numbers)
      ExtensionEpisode(name: 'Episodio $number', url: '/$prefix$number'),
  ],
);

ExtensionDetail _detail({
  String title = 'Alias',
  List<ExtensionEpisodeGroup>? groups,
}) => ExtensionDetail(
  title: title,
  episodes:
      groups ??
      [
        _group(['3', '1', '2']),
      ],
);

Future<ScenePlaybackDestination?> _resolve(
  SceneMatch match,
  Map<String, ExtensionService> sources, {
  SourcePreference preference = const SourcePreference(),
  bool Function()? current,
  DiscoverCancellation? cancellation,
  ScenePlaybackMetadata? metadata,
  Future<Set<int>> Function(String, String)? knownIdentities,
  Duration budget = const Duration(seconds: 5),
  Duration requestTimeout = const Duration(seconds: 3),
}) => AnimeScenePlayback.resolve(
  match,
  sources: sources,
  current: current ?? () => true,
  preference: preference,
  cancellation: cancellation,
  metadata: (_) async => metadata,
  knownIdentities: knownIdentities ?? (_, _) async => <int>{},
  budget: budget,
  requestTimeout: requestTimeout,
  observation: (_, _) => const SourceObservation(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'keeps the AniList identity and chooses the numbered episode, not its list position',
    () async {
      final source = _Source('one');
      final found = await _resolve(_match(), {'one': source});
      expect(found, isNotNull);
      expect(found!.intent.anilistId, 42);
      expect(found.hint!.lookupId, 42);
      expect(found.hint!.sourceIdentityConfirmed, isFalse);
      expect(found.hint!.matchesSource(source.extension, '/anime'), isTrue);
      expect(
        found.hint!.applies(
          source.extension,
          '/anime',
          source.fixture,
          knownIds: [202],
        ),
        isFalse,
      );
      expect(found.intent.episode, '2');
      expect(found.canAutoPlay, isTrue);
      final episode = found.intent.episodeFor(source.fixture);
      expect((episode!.group, episode.index, episode.url), (0, 2, '/2'));
      expect(source.watches, isEmpty);
    },
  );

  test(
    'a contradictory release ID cancels shared and music navigation',
    () async {
      final other = ExtensionDetail(
        title: 'Alias',
        anilistId: 100,
        episodes: _detail().episodes,
      );
      final conflict = _Source('one', detail: other);
      expect(await _resolve(_match(), {'one': conflict}), isNull);
      final original = await _resolve(_match(), {'one': _Source('one')});
      expect(original!.intent.episodeFor(other), isNull);
    },
  );

  test('uses localized aliases and continues after a failed search', () async {
    final source = _Source(
      'localized',
      detail: _detail(title: 'Título localizado'),
      lookup: (query) async {
        if (query == 'Alias') throw StateError('Unavailable');
        return [ExtensionListItem(title: 'Título localizado', url: '/local')];
      },
    );
    final found = await _resolve(_match(synonyms: ['Título localizado']), {
      'localized': source,
    });
    expect(found?.url, '/local');
    expect(found?.intent.aliases, contains('Título localizado'));
    expect(source.queries, ['Alias', 'Título localizado']);
  });

  test(
    'rejects explicit contradictory source IDs before loading a detail',
    () async {
      final wrong = _Source(
        'wrong',
        lookup: (_) async => [
          ExtensionListItem(title: 'Alias', url: '/wrong', anilistId: 43),
        ],
      );
      final good = _Source('good');
      expect(
        (await _resolve(_match(), {'wrong': wrong, 'good': good}))?.package,
        'good',
      );
      expect(wrong.details, isEmpty);
    },
  );

  test('rejects a conflicting saved identity without overwriting it', () async {
    final source = _Source('one');
    expect(
      await _resolve(_match(), {
        'one': source,
      }, knownIdentities: (_, _) async => {43}),
      isNull,
    );
    expect(source.details, isEmpty);
  });

  test(
    'duplicate search rows cannot hide a contradictory identity for one URL',
    () async {
      final source = _Source(
        'one',
        lookup: (_) async => [
          ExtensionListItem(title: 'Alias', url: '/anime', anilistId: 43),
          ExtensionListItem(title: 'Alias', url: '/anime', anilistId: 42),
        ],
      );
      expect(await _resolve(_match(), {'one': source}), isNull);
      expect(source.details, isEmpty);
    },
  );

  test(
    'rejects a different release in the source detail and a conflicting year',
    () async {
      final wrongSeason = _Source(
        'wrong-season',
        lookup: (_) async => [ExtensionListItem(title: 'Alias', url: '/wrong')],
        detail: _detail(title: 'Alias Season 2'),
      );
      final wrongYear = _Source(
        'wrong-year',
        lookup: (_) async => [
          ExtensionListItem(title: 'Alias (2021)', url: '/wrong'),
        ],
      );
      expect(
        await _resolve(_match(), {
          'wrong-season': wrongSeason,
          'wrong-year': wrongYear,
        }, metadata: const ScenePlaybackMetadata(anilistId: 42, year: 2020)),
        isNull,
      );
      expect(wrongYear.details, isEmpty);
    },
  );

  test(
    'release punctuation is significant in legacy search results without IDs',
    () async {
      for (final titles in [
        ('K-On!!', 'K-On!'),
        ('K-On!!', 'K-On！'),
        ('K-On!', 'K-On!!'),
        ('Gochuumon wa Usagi Desu ka??', 'Gochuumon wa Usagi Desu ka?'),
        ('Gochuumon wa Usagi Desu ka？？', 'Gochuumon wa Usagi Desu ka？'),
      ]) {
        final source = _Source('one', detail: _detail(title: titles.$2));
        expect(
          await _resolve(_match(title: titles.$1), {'one': source}),
          isNull,
          reason: '${titles.$1} must not open ${titles.$2}',
        );
        expect(source.details, isEmpty);
      }
    },
  );

  test(
    'equivalent fullwidth release punctuation still opens the correct anime',
    () async {
      for (final titles in [
        ('K-On!!', 'K-On！！'),
        ('K-On！！', 'K-On!!'),
        ('Gochuumon wa Usagi Desu ka??', 'Gochuumon wa Usagi Desu ka？？'),
      ]) {
        final source = _Source('one', detail: _detail(title: titles.$2));
        final found = await _resolve(_match(title: titles.$1), {'one': source});
        expect(found?.canAutoPlay, isTrue);
        expect(found?.intent.episodeFor(source.fixture)?.url, '/2');
      }
    },
  );

  test(
    'an explicit legitimate alias retains season and year normalization',
    () async {
      final source = _Source(
        'one',
        detail: _detail(title: 'K-On！ 2nd Season (2010)'),
      );
      final found = await _resolve(
        _match(title: 'K-On!!', synonyms: ['K-On! Season 2']),
        {'one': source},
        metadata: const ScenePlaybackMetadata(anilistId: 42, year: 2010),
      );
      expect(found?.canAutoPlay, isTrue);
      expect(found?.intent.episodeFor(source.fixture)?.url, '/2');
    },
  );

  test(
    'release punctuation is rechecked in detail extraction and before autoplay',
    () async {
      final wrong = _Source(
        'wrong',
        lookup: (_) async => [
          ExtensionListItem(title: 'K-On!!', url: '/anime'),
        ],
        detail: _detail(title: 'K-On!'),
      );
      expect(await _resolve(_match(title: 'K-On!!'), {'wrong': wrong}), isNull);
      expect(wrong.details, ['/anime']);
      final correct = _Source('correct', detail: _detail(title: 'K-On!!'));
      final found = (await _resolve(_match(title: 'K-On!!'), {
        'correct': correct,
      }))!;
      expect(found.intent.episodeFor(_detail(title: 'K-On!')), isNull);
      expect(found.intent.episodeFor(_detail(title: 'K-On！！'))?.url, '/2');
    },
  );

  test(
    'two indistinguishable detail URLs do not select an arbitrary anime',
    () async {
      final source = _Source(
        'one',
        lookup: (_) async => [
          ExtensionListItem(title: 'Alias', url: '/a'),
          ExtensionListItem(title: 'Alias', url: '/b'),
        ],
      );
      expect(await _resolve(_match(), {'one': source}), isNull);
      expect(source.details, isEmpty);
    },
  );

  test(
    'an unknown or ranged episode opens the anime detail without automatic playback',
    () async {
      final source = _Source('one');
      for (final match in [
        _match(episode: null),
        _match(episode: '1–3', ambiguous: true),
        _match(episode: '1', ambiguous: true),
      ]) {
        final found = await _resolve(match, {'one': source});
        expect(found?.url, '/anime');
        expect(found?.canAutoPlay, isFalse);
        expect(found?.intent.episodeFor(source.fixture), isNull);
      }
    },
  );

  test('fractional episodes keep their exact ordinal', () async {
    final source = _Source(
      'one',
      detail: _detail(
        groups: [
          _group(['1', '1.5', '2']),
        ],
      ),
    );
    final found = await _resolve(_match(episode: '1.5'), {'one': source});
    expect(found?.intent.episodeFor(source.fixture)?.url, '/1.5');
  });

  test(
    'duplicate episode numbers and unknown parallel groups require a choice',
    () async {
      for (final groups in [
        [
          _group(['2', '2']),
        ],
        [
          _group(['1', '2'], prefix: 'a'),
          _group(['1', '2'], prefix: 'b'),
        ],
      ]) {
        final source = _Source('one', detail: _detail(groups: groups));
        final found = await _resolve(_match(), {'one': source});
        expect(found?.canAutoPlay, isFalse);
      }
    },
  );

  test('equivalent labelled mirrors respect the audio preference', () async {
    final source = _Source(
      'one',
      detail: _detail(
        groups: [
          _group(['1', '2'], prefix: 'sub', audio: 'sub'),
          _group(['1', '2'], prefix: 'latino-a', audio: 'latino'),
          _group(['1', '2'], prefix: 'latino-b', audio: 'latino'),
        ],
      ),
    );
    final found = await _resolve(_match(), {
      'one': source,
    }, preference: const SourcePreference(audio: CatalogAudio.latino));
    expect(found?.intent.episodeFor(source.fixture)?.url, '/latino-a2');
    expect((await _resolve(_match(), {'one': source}))?.canAutoPlay, isFalse);
  });

  test(
    'seasons need an explicit matching release and never fall back to another group',
    () async {
      final groups = [
        _group(['1', '2'], season: 1, prefix: 's1'),
        _group(['1', '2'], season: 2, prefix: 's2'),
      ];
      final unnamed = _Source('unnamed', detail: _detail(groups: groups));
      expect(
        (await _resolve(_match(), {'unnamed': unnamed}))?.canAutoPlay,
        isFalse,
      );
      final second = _Source(
        'second',
        detail: _detail(title: 'Alias Season 2', groups: groups),
      );
      final found = await _resolve(_match(title: 'Alias Season 2'), {
        'second': second,
      });
      expect(found?.intent.episodeFor(second.fixture)?.url, '/s22');
    },
  );

  test(
    'an aggregate playlist exceeding the identified release is not auto-mapped',
    () async {
      final source = _Source(
        'one',
        detail: _detail(
          groups: [
            _group(['1', '2', '3']),
          ],
        ),
      );
      final found = await _resolve(
        _match(),
        {'one': source},
        metadata: const ScenePlaybackMetadata(
          anilistId: 42,
          count: 2,
          finished: true,
        ),
      );
      expect(found?.canAutoPlay, isFalse);
    },
  );

  test(
    'revalidation follows a stable locator after reorder and rejects its replacement',
    () async {
      final source = _Source('one');
      final found = (await _resolve(_match(), {'one': source}))!;
      final reordered = _detail(
        groups: [
          _group(['2', '1', '3']),
        ],
      );
      expect(found.intent.episodeFor(reordered)?.index, 0);
      expect(
        found.intent.episodeFor(
          _detail(
            groups: [
              _group(['2'], prefix: 'changed'),
            ],
          ),
        ),
        isNull,
      );
      expect(
        found.intent.episodeFor(
          _detail(
            groups: [
              _group(['2']),
              _group(['2'], prefix: 'other'),
            ],
          ),
        ),
        isNull,
      );
      expect(found.intent.episodeFor(reordered, linkedId: 43), isNull);
      expect(found.intent.episodeFor(reordered, verifiedId: 43), isNull);
      source.isinit = false;
      expect(found.intent.episodeFor(reordered), isNull);
    },
  );

  test(
    'manual source selection queries only the configured extension',
    () async {
      final wanted = _Source('wanted'), other = _Source('other');
      final found = await _resolve(
        _match(),
        {'wanted': wanted, 'other': other},
        preference: const SourcePreference(
          mode: SourceMode.manual,
          package: 'wanted',
        ),
      );
      expect(found?.package, 'wanted');
      expect(other.queries, isEmpty);
    },
  );

  test('favorite source outranks an equally ready source', () async {
    final wanted = _Source('wanted'), other = _Source('other');
    final found = await _resolve(
      _match(),
      {'other': other, 'wanted': wanted},
      preference: const SourcePreference(
        mode: SourceMode.favorite,
        package: 'wanted',
      ),
    );
    expect(found?.package, 'wanted');
  });

  test('a failed detail extractor falls back to another extension', () async {
    final failed = _Source(
      'a-failed',
      load: (_) async => throw StateError('Missing detail'),
    );
    final good = _Source('b-good');
    final found = await _resolve(_match(), {
      'a-failed': failed,
      'b-good': good,
    });
    expect(found?.package, 'b-good');
  });

  testWidgets(
    'a working extension opens while a different source is still waiting',
    (tester) async {
      final pending = Completer<List<ExtensionListItem>>();
      final slow = _Source('a-slow', lookup: (_) => pending.future),
          good = _Source('b-good');
      ScenePlaybackDestination? found;
      final result = _resolve(_match(), {
        'a-slow': slow,
        'b-good': good,
      }).then((value) => found = value);
      await tester.pump();
      expect(found?.package, 'b-good');
      pending.complete([]);
      await result;
      expect(slow.details, isEmpty);
    },
  );

  testWidgets(
    'explicit cancellation aborts the wait and discards late source results',
    (tester) async {
      final pending = Completer<List<ExtensionListItem>>();
      final source = _Source('one', lookup: (_) => pending.future);
      final cancellation = DiscoverCancellation();
      var done = false;
      ScenePlaybackDestination? found;
      final result =
          _resolve(_match(synonyms: ['Other']), {
            'one': source,
          }, cancellation: cancellation).then((value) {
            done = true;
            found = value;
          });
      await tester.pump();
      cancellation.cancel();
      await tester.pump();
      expect(done, isTrue);
      expect(found, isNull);
      pending.complete([ExtensionListItem(title: 'Alias', url: '/late')]);
      await result;
      await tester.pump();
      expect(source.queries, ['Alias']);
      expect(source.details, isEmpty);
    },
  );

  testWidgets('global deadline includes metadata work before source queries', (
    tester,
  ) async {
    final pending = Completer<ScenePlaybackMetadata?>();
    final source = _Source('one');
    var done = false;
    ScenePlaybackDestination? found;
    final result =
        AnimeScenePlayback.resolve(
          _match(),
          sources: {'one': source},
          current: () => true,
          metadata: (_) => pending.future,
          budget: const Duration(seconds: 1),
          requestTimeout: const Duration(seconds: 5),
        ).then((value) {
          found = value;
          done = true;
        });
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(done, isTrue);
    expect(found, isNull);
    pending.complete(null);
    await result;
    await tester.pump();
    expect(source.queries, isEmpty);
  });

  test(
    'a detail consumes the playback request once and preserves its tracking ID',
    () async {
      final source = _Source('one');
      final found = (await _resolve(_match(), {'one': source}))!;
      final previous = ExtensionUtils.runtimes['one'];
      ExtensionUtils.runtimes['one'] = source;
      try {
        final controller = DetailPageController(package: 'one', url: '/anime');
        controller.runtime.value = source;
        controller.detail = source.fixture;
        controller.aniListID.value = '42';
        expect(
          controller.takeScenePlayback(found.intent),
          isNull,
        ); // still loading
        controller.isLoading.value = false;
        expect(controller.takeScenePlayback(found.intent)?.url, '/2');
        expect(
          controller.takeScenePlayback(found.intent),
          isNull,
        ); // player returned / rebuilt
        expect(controller.aniListID.value, '42');
        controller.scrollController.dispose();
      } finally {
        if (previous == null) {
          ExtensionUtils.runtimes.remove('one');
        } else {
          ExtensionUtils.runtimes['one'] = previous;
        }
      }
    },
  );
}
