import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/data/services/home_recommendation_service.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/recommendation_diagnostics.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/favorite.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/models/recommendation_config.dart';
import 'package:jiruhub/models/user_taste_profile.dart';

typedef _Media = Map<dynamic, dynamic>;
typedef _PoolRequest = ({
  List<int> ids,
  bool refresh,
  int rotation,
  Map<String, double> traits,
  RecommendationConfig config,
});

_Media _anime(
  int id, {
  String? title,
  String tag = 'Cooking',
  List<String> aliases = const [],
}) => {
  'id': id,
  'title': {'romaji': title ?? 'Anime $id'},
  'synonyms': aliases,
  'isAdult': false,
  'genres': <String>[],
  'tags': [
    {
      'name': tag,
      'rank': 100,
      'isAdult': false,
      'isGeneralSpoiler': false,
      'isMediaSpoiler': false,
    },
  ],
  'status': 'FINISHED',
  'averageScore': 75,
  'stats': {
    'scoreDistribution': [
      {'amount': 100},
    ],
  },
};

Favorite _saved(int id, String title) => Favorite()
  ..package = 'source'
  ..url = '/$id'
  ..title = title
  ..type = ExtensionType.bangumi;

Featured _feature(_Media media, String reason, {int? match}) => Featured(
  title: AnimeDiscovery.titles(media).first,
  overview: '',
  meta: const [],
  backdrop: '',
  reason: reason,
  match: match,
  recommendationId: media['id'] as int,
  anilistId: (media['id'] as int) > 0 ? media['id'] as int : null,
);

/// Every effect has an in-memory implementation: a missing override cannot
/// accidentally open Hive/Isar, access extensions or contact a remote API.
class _Backend implements HomeRecommendationBackend {
  @override
  bool onlineEnabled = true;
  @override
  int permissionEpoch = 0;
  List<Favorite> favorites = [];
  List<LocalCatalogAnime> local = [];
  final identities = <AnimeDestination, int>{};
  final mediaById = <int, _Media>{};
  final matchedTitles = <String, _Media>{};
  List<_Media> candidates = [];
  final hydrationRequests = <List<int>>[];
  final titleRequests = <List<String>>[];
  final poolRequests = <_PoolRequest>[];
  final diagnostics = <RecommendationDiagnosticSnapshot>[];
  final remembered = <AnimeDestination, int>{};
  final poolEntered = Completer<void>();
  Completer<HomeCandidatePool>? pendingPool;
  var exposureReads = 0;
  var frequencyReads = 0;
  var sourceReads = 0;
  var sourceProbes = 0;

  @override
  Future<_Media> readExposure() async {
    exposureReads++;
    return {};
  }

  @override
  Future<List<Favorite>> readFavorites() async => List.of(favorites);
  @override
  Future<List<LocalCatalogAnime>> localCatalog({
    required bool adultAllowed,
  }) async => List.of(local);
  @override
  Future<List<KnownAnimeDestination>> loadIdentities(
    Map<AnimeDestination, KnownAnimeInput> inputs, {
    required bool Function() current,
    required Map<AnimeDestination, List<String>> aliasesByDestination,
  }) async => [
    if (current())
      for (final entry in inputs.entries)
        KnownAnimeDestination(
          source: entry.key,
          watched: entry.value.watched,
          titles: aliasesByDestination[entry.key] ?? [entry.value.title],
          counts: entry.value.counts,
          id: identities[entry.key],
        ),
  ];
  @override
  Future<void> rememberIdentity(
    AnimeDestination source,
    _Media media, {
    required bool Function() current,
  }) async {
    if (current()) remembered[source] = media['id'] as int;
  }

  @override
  Future<List<_Media>> publicAnimeByIds(Iterable<int> ids) async {
    final request = ids.toList();
    hydrationRequests.add(request);
    return [
      for (final id in request)
        if (mediaById[id] case final _Media media) media,
    ];
  }

  @override
  Future<Map<String, _Media>> lookupTitles(
    Iterable<String> titles, {
    required Map<String, Set<int>> episodeCounts,
    required Map<String, List<String>> aliases,
  }) async {
    final request = titles.toList();
    titleRequests.add(request);
    return {
      for (final title in request)
        if (matchedTitles[AnimeDiscovery.normalize(title)]
            case final _Media media)
          AnimeDiscovery.normalize(title): media,
    };
  }

  @override
  Future<HomeCandidatePool> candidatePool(
    Iterable<int> ids, {
    required bool adultAllowed,
    required bool refresh,
    required int rotation,
    required Map<String, double> affinityTraits,
    required RecommendationConfig config,
  }) async {
    poolRequests.add((
      ids: ids.toList(),
      refresh: refresh,
      rotation: rotation,
      traits: Map.of(affinityTraits),
      config: config,
    ));
    if (!poolEntered.isCompleted) poolEntered.complete();
    if (pendingPool != null) return pendingPool!.future;
    return (media: List.of(candidates), links: const <int, Map<int, int>>{});
  }

  @override
  Future<TraitFrequency?> traitFrequency() async {
    frequencyReads++;
    return null;
  }

  @override
  void publishDiagnostics(RecommendationDiagnosticSnapshot snapshot) =>
      diagnostics.add(snapshot);
  @override
  Map<String, ExtensionService> enabledSources({required bool adultAllowed}) {
    sourceReads++;
    return {};
  }

  @override
  Future<HomeAnimeSource?> verifySource(
    _Media media, {
    required Map<String, ExtensionService> sources,
    required bool Function() current,
    required Duration budget,
    HomeAnimeSource? local,
  }) async {
    sourceProbes++;
    return null;
  }
}

Future<({HomeRecommendationPlan plan, List<Featured> hero, int publications})>
_run(
  _Backend backend, {
  List<History> histories = const [],
  _Media feedback = const {},
  _Media ratings = const {},
  _Media picks = const {},
  RecommendationConfig config = const RecommendationConfig(),
  bool Function()? current,
  bool refresh = false,
  int rotation = 0,
}) async {
  final hero = <Featured>[];
  var publications = 0;
  final service = HomeRecommendationService(
    featureBuilder: _feature,
    backend: backend,
    config: config,
  );
  final plan = await service.recommend(
    histories,
    adultAllowed: false,
    now: DateTime.utc(2026, 12, 11),
    isCurrent: current ?? () => true,
    playbackRows: const {},
    feedback: feedback,
    rawRatings: ratings,
    picks: picks,
    count: 3,
    onHeroReady: (items, sources) {
      publications++;
      hero.addAll(items);
    },
    onSourceResolved: (_, _) {},
    refresh: refresh,
    rotation: rotation,
  );
  await plan.sequels;
  return (plan: plan, hero: hero, publications: publications);
}

void main() {
  test(
    'ID-only dislikes hydrate into repulsion instead of just excluding their ID',
    () async {
      final backend = _Backend()
        ..mediaById[99] = _anime(99, tag: 'Time Travel')
        ..candidates = [
          _anime(10, tag: 'Time Travel'),
          _anime(11),
          _anime(99, tag: 'Time Travel'),
        ];
      final result = await _run(
        backend,
        feedback: {
          '99': {'action': 'hide', 'at': 1},
        },
      );
      expect(backend.hydrationRequests.expand((ids) => ids), contains(99));
      expect(backend.poolRequests.single.ids, isEmpty);
      expect(backend.poolRequests.single.traits, isEmpty);
      expect(result.plan.items.map((item) => item.recommendationId), [11, 10]);
      final snapshot = backend.diagnostics.single;
      final seeds = snapshot.profile.seeds(
        resolvedTitles: snapshot.resolvedTitles,
        explicitMedia: snapshot.explicitMedia,
      );
      expect(seeds.single.weight, -6);
      expect(result.publications, 1);
      expect(backend.sourceProbes, 0);
    },
  );

  test(
    'pending library entries no longer overpower an explicit liked interest',
    () async {
      final backend = _Backend()
        ..favorites = [
          for (var id = 2; id <= 4; id++) _saved(id, 'Pending $id'),
        ]
        ..candidates = [_anime(100), _anime(101, tag: 'Time Travel')]
        ..mediaById[1] = _anime(1, title: 'Liked');
      for (var id = 2; id <= 4; id++) {
        backend.identities[(package: 'source', url: '/$id')] = id;
        backend.mediaById[id] = _anime(
          id,
          title: 'Pending $id',
          tag: 'Time Travel',
        );
      }
      final feedback = {
        '1': {'action': 'similar', 'title': 'Liked', 'at': 1},
      };
      final current = await _run(backend, feedback: feedback);
      expect(current.plan.items.first.recommendationId, 100);
      final profile = backend.diagnostics.last.profile;
      expect(profile.weightOf('pending2'), .75);
      expect(profile.isFavorite('pending2'), isFalse);
      final oldSaveWeight = await _run(
        backend,
        feedback: feedback,
        config: const RecommendationConfig(savedUnwatchedWeight: 6),
      );
      expect(oldSaveWeight.plan.items.first.recommendationId, 101);
      expect(
        backend.hydrationRequests.every((batch) => batch.length <= 20),
        isTrue,
      );
    },
  );

  test(
    'an authoritative known ID does not exclude another season with a shared alias',
    () async {
      final backend = _Backend()
        ..mediaById[1] = _anime(1, title: 'Original', aliases: ['Shared title'])
        ..candidates = [
          _anime(1, title: 'Original', aliases: ['Shared title']),
          _anime(
            2,
            title: 'Second season',
            tag: 'Baseball',
            aliases: ['Shared title'],
          ),
        ];
      final result = await _run(
        backend,
        feedback: {
          '1': {
            'action': 'hide',
            'title': 'Original',
            'aliases': ['Shared title'],
            'at': 1,
          },
        },
      );
      expect(result.plan.items.map((item) => item.recommendationId), [2]);
      expect(backend.diagnostics.single.knownIds, contains(1));
      expect(
        backend.diagnostics.single.knownTitles,
        isNot(contains('sharedtitle')),
      );
    },
  );

  test(
    'ambiguous local aliases cannot choose the first work or contact the network offline',
    () async {
      final backend = _Backend()
        ..onlineEnabled = false
        ..favorites = [_saved(99, 'Shared title')]
        ..local = [
          (
            media: _anime(-1, title: 'Shared title'),
            source: (package: 'a', url: '/1'),
          ),
          (
            media: _anime(-2, title: 'Shared title', tag: 'Baseball'),
            source: (package: 'b', url: '/2'),
          ),
          (
            media: _anime(-3, title: 'Fresh candidate'),
            source: (package: 'c', url: '/3'),
          ),
        ];
      final result = await _run(backend);
      expect(result.plan.items.map((item) => item.recommendationId), [-3]);
      expect(result.plan.items.single.reason, 'Para descubrir');
      expect(backend.diagnostics.single.resolvedTitles, isEmpty);
      expect(backend.hydrationRequests, isEmpty);
      expect(backend.titleRequests, isEmpty);
      expect(backend.poolRequests, isEmpty);
      expect(backend.exposureReads, 0);
      expect(backend.frequencyReads, 0);
      expect(backend.sourceReads, 0);
    },
  );

  test(
    'cancellation or a changed consent epoch prevents stale publication',
    () async {
      for (final revokePermission in [false, true]) {
        final backend = _Backend()
          ..pendingPool = Completer<HomeCandidatePool>();
        var active = true;
        final pending = _run(backend, current: () => active);
        await backend.poolEntered.future;
        if (revokePermission) {
          // Re-enabling the setting cannot revive an old, already revoked job.
          backend.onlineEnabled = false;
          backend.permissionEpoch++;
          backend.onlineEnabled = true;
          backend.permissionEpoch++;
        } else {
          active = false;
        }
        backend.pendingPool!.complete((
          media: [_anime(100)],
          links: const <int, Map<int, int>>{},
        ));
        final result = await pending;
        expect(result.plan.items, isEmpty);
        expect(result.hero, isEmpty);
        expect(result.publications, 0);
        expect(backend.diagnostics, isEmpty);
        expect(backend.remembered, isEmpty);
        expect(backend.sourceReads, 0);
      }
    },
  );

  test(
    'renewal forwards changed representatives, rotation and pool configuration',
    () async {
      final backend = _Backend()
        ..candidates = [_anime(100), _anime(101, tag: 'Baseball')];
      final feedback = <String, _Media>{};
      for (var id = 1; id <= 6; id++) {
        backend.mediaById[id] = _anime(id, tag: 'Interest $id');
        feedback['$id'] = {'action': 'similar', 'title': 'Anime $id', 'at': id};
      }
      const config = RecommendationConfig(
        representativeSeedLimit: 2,
        seedHydrationLimit: 8,
        affinityPoolLimit: 2,
        minimumCandidateScore: 70,
      );
      await _run(backend, feedback: feedback, config: config);
      await _run(
        backend,
        feedback: feedback,
        config: config,
        rotation: 1,
        refresh: true,
      );
      final first = backend.poolRequests[0], second = backend.poolRequests[1];
      expect(first.ids, hasLength(2));
      expect(second.ids, hasLength(2));
      expect(second.ids.toSet(), isNot(equals(first.ids.toSet())));
      expect(first.rotation, 0);
      expect(second.rotation, 1);
      expect(second.refresh, isTrue);
      expect(second.config, same(config));
      expect(
        second.traits.keys.where((key) => key.startsWith('tag:')),
        hasLength(6),
      );
      expect(
        backend.hydrationRequests.every((batch) => batch.length <= 20),
        isTrue,
      );
    },
  );
}
