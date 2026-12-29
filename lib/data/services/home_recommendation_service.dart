import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/data/services/recommendation_diagnostics.dart';
import 'package:jiruhub/data/services/taste_profile_builder.dart';
import 'package:jiruhub/models/catalog_media.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/models/recommendation_config.dart';
import 'package:jiruhub/models/user_taste_profile.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';

typedef VerifiedHomeFeature = ({Featured item, HomeAnimeSource source});
typedef HomeRecommendationPlan = ({
  List<Featured> items,
  Future<List<VerifiedHomeFeature>> sequels,
  Map<String, HomeAnimeSource> localSources,
  String? notice,
});
typedef RecommendationFeatureBuilder =
    Featured Function(CatalogMedia media, String reason, {int? match});
typedef HomeCandidatePool = ({
  List<Map<dynamic, dynamic>> media,
  Map<int, Map<int, int>> links,
});

/// The external data boundary of the recommendation pipeline. A caller can
/// supply a different storage/network backend without mounting the Home UI or
/// changing application-wide settings. Ranking and evidence remain unchanged.
abstract interface class HomeRecommendationBackend {
  bool get onlineEnabled;
  int get permissionEpoch;
  Future<Map<dynamic, dynamic>> readExposure();
  Future<List<Favorite>> readFavorites();
  Future<List<LocalCatalogAnime>> localCatalog({required bool adultAllowed});
  Future<List<KnownAnimeDestination>> loadIdentities(
    Map<AnimeDestination, KnownAnimeInput> inputs, {
    required bool Function() current,
    required Map<AnimeDestination, List<String>> aliasesByDestination,
  });
  Future<void> rememberIdentity(
    AnimeDestination source,
    Map<dynamic, dynamic> media, {
    required bool Function() current,
  });
  Future<List<Map<dynamic, dynamic>>> publicAnimeByIds(Iterable<int> ids);
  Future<Map<String, Map<dynamic, dynamic>>> lookupTitles(
    Iterable<String> titles, {
    required Map<String, Set<int>> episodeCounts,
    required Map<String, List<String>> aliases,
  });
  Future<HomeCandidatePool> candidatePool(
    Iterable<int> ids, {
    required bool adultAllowed,
    required bool refresh,
    required int rotation,
    required Map<String, double> affinityTraits,
    required RecommendationConfig config,
  });
  Future<TraitFrequency?> traitFrequency();
  void publishDiagnostics(RecommendationDiagnosticSnapshot snapshot);
  Map<String, ExtensionService> enabledSources({required bool adultAllowed});
  Future<HomeAnimeSource?> verifySource(
    Map<dynamic, dynamic> media, {
    required Map<String, ExtensionService> sources,
    required bool Function() current,
    required Duration budget,
    HomeAnimeSource? local,
  });
}

/// Production adapters keep persistence, permission revocation and source
/// verification in the same services used elsewhere in the application.
class DefaultHomeRecommendationBackend implements HomeRecommendationBackend {
  const DefaultHomeRecommendationBackend();
  @override
  bool get onlineEnabled => AnimeDiscovery.enabled;
  @override
  int get permissionEpoch => AnimeDiscovery.recommendationPermissionEpoch;
  @override
  Future<Map<dynamic, dynamic>> readExposure() =>
      JiruHubStorage.homeActivity?.readMap(HomeActivityStore.exposureKey) ??
      Future.value({});
  @override
  Future<List<Favorite>> readFavorites() =>
      DatabaseService.getFavoritesByType(type: ExtensionType.bangumi);
  @override
  Future<List<LocalCatalogAnime>> localCatalog({required bool adultAllowed}) =>
      HomeRecommendationSources.localCatalog(adultAllowed: adultAllowed);
  @override
  Future<List<KnownAnimeDestination>> loadIdentities(
    Map<AnimeDestination, KnownAnimeInput> inputs, {
    required bool Function() current,
    required Map<AnimeDestination, List<String>> aliasesByDestination,
  }) => HomeAnimeIdentityStore.load(
    inputs,
    current: current,
    aliasesByDestination: aliasesByDestination,
  );
  @override
  Future<void> rememberIdentity(
    AnimeDestination source,
    Map<dynamic, dynamic> media, {
    required bool Function() current,
  }) => HomeAnimeIdentityStore.remember(source, media, current: current);
  @override
  Future<List<Map<dynamic, dynamic>>> publicAnimeByIds(Iterable<int> ids) =>
      AnimeDiscovery.publicAnimeByIds(ids);
  @override
  Future<Map<String, Map<dynamic, dynamic>>> lookupTitles(
    Iterable<String> titles, {
    required Map<String, Set<int>> episodeCounts,
    required Map<String, List<String>> aliases,
  }) => AnimeDiscovery.lookupRecommendationTitles(
    titles,
    episodeCounts: episodeCounts,
    aliases: aliases,
  );
  @override
  Future<HomeCandidatePool> candidatePool(
    Iterable<int> ids, {
    required bool adultAllowed,
    required bool refresh,
    required int rotation,
    required Map<String, double> affinityTraits,
    required RecommendationConfig config,
  }) => AnimeDiscovery.recommendationPool(
    ids,
    adultAllowed: adultAllowed,
    refresh: refresh,
    rotation: rotation,
    affinityTraits: affinityTraits,
    config: config,
  );
  @override
  Future<TraitFrequency?> traitFrequency() =>
      AnimeDiscovery.globalTraitFrequency();
  @override
  void publishDiagnostics(RecommendationDiagnosticSnapshot snapshot) =>
      RecommendationDiagnostics.publish(snapshot);
  @override
  Map<String, ExtensionService> enabledSources({required bool adultAllowed}) =>
      HomeRecommendationSources.enabledAnimeSources(adultAllowed: adultAllowed);
  @override
  Future<HomeAnimeSource?> verifySource(
    Map<dynamic, dynamic> media, {
    required Map<String, ExtensionService> sources,
    required bool Function() current,
    required Duration budget,
    HomeAnimeSource? local,
  }) => HomeRecommendationSources.verify(
    media,
    sources: sources,
    current: current,
    budget: budget,
    local: local,
    rememberIdentity: true,
  );
}

/// Coordinates local evidence, identity, remote candidates and ranking.
/// Rendering and lifecycle belong to the caller; stale work cannot publish.
class HomeRecommendationService {
  const HomeRecommendationService({
    required this.featureBuilder,
    this.config = const RecommendationConfig(),
    this.backend = const DefaultHomeRecommendationBackend(),
  });
  final RecommendationFeatureBuilder featureBuilder;
  final RecommendationConfig config;
  final HomeRecommendationBackend backend;

  static HomeRecommendationPlan emptyPlan({String? notice}) => (
    items: const <Featured>[],
    sequels: Future.value(const <VerifiedHomeFeature>[]),
    localSources: const <String, HomeAnimeSource>{},
    notice: notice,
  );

  Future<HomeRecommendationPlan> recommend(
    List<History> histories, {
    required bool adultAllowed,
    required DateTime now,
    required bool Function() isCurrent,
    required Map<Object?, Object?> playbackRows,
    required Map<Object?, Object?> feedback,
    required Map<Object?, Object?> rawRatings,
    required Map<Object?, Object?> picks,
    required int count,
    required void Function(List<Featured>, Map<String, HomeAnimeSource>)
    onHeroReady,
    required void Function(String, HomeAnimeSource) onSourceResolved,
    bool refresh = false,
    int rotation = 0,
    Set<int> previousHero = const {},
  }) async {
    final online = backend.onlineEnabled;
    final permissionEpoch = backend.permissionEpoch;
    bool current() =>
        isCurrent() &&
        backend.onlineEnabled == online &&
        permissionEpoch == backend.permissionEpoch;
    HomeRecommendationPlan empty() => emptyPlan();
    if (!current()) return empty();

    final (exposure, favorites, local) = await (
      online ? backend.readExposure() : Future<Map<dynamic, dynamic>>.value({}),
      backend.readFavorites(),
      backend.localCatalog(adultAllowed: adultAllowed),
    ).wait;
    if (!current()) return empty();
    final localByTitle = <String, LocalCatalogAnime>{};
    final localById = <int, LocalCatalogAnime>{};
    final localTitleIds = <String, Set<int>>{};
    for (final entry in local) {
      final id = entry.media['id'] as int;
      localById.putIfAbsent(id, () => entry);
      for (final title in AnimeDiscovery.titles(entry.media)) {
        (localTitleIds[AnimeDiscovery.normalize(title)] ??= <int>{}).add(id);
      }
    }
    for (final entry in localTitleIds.entries) {
      if (entry.value.length == 1)
        localByTitle[entry.key] = localById[entry.value.single]!;
    }

    final profile = TasteProfileBuilder.build(
      favorites: favorites,
      histories: histories,
      playbackRows: playbackRows,
      ratings: rawRatings,
      feedback: feedback,
      picks: picks,
      now: now,
      config: config,
    );
    final titles = profile.titles;
    final watchedTitles = Set<String>.of(profile.watchedTitles);
    final knownTitles = Set<String>.of(profile.knownTitles);
    final knownIds = <int>{...profile.knownIds, ...profile.likedIds};
    final watchedIds = <int>{};
    final blockedIds = Set<int>.of(profile.blockedIds);
    final inputs = profile.identityInputs;
    DateTime? dateOf(Object? raw) =>
        raw is int ? DateTime.fromMillisecondsSinceEpoch(raw) : null;

    final observations = await backend.loadIdentities(
      inputs,
      current: current,
      aliasesByDestination: profile.aliasesByDestination,
    );
    if (!current()) return empty();
    final linkedByTitle = <String, Set<int>>{};
    // ID-addressed votes and explicit picks are authoritative exclusions for
    // that work; a shared alias must not hide another season.
    for (final entry in feedback.entries) {
      final id = HomeAnimeIdentity.positiveId(entry.key);
      final row = entry.value;
      if (id == null || row is! Map || !knownIds.contains(id)) continue;
      for (final title in [
        if (row['title'] is String) row['title'] as String,
        if (row['aliases'] is List)
          ...(row['aliases'] as List).whereType<String>(),
      ]) {
        final key = AnimeDiscovery.normalize(title);
        if (key.isNotEmpty) (linkedByTitle[key] ??= <int>{}).add(id);
      }
    }
    for (final entry in picks.entries) {
      final id = HomeAnimeIdentity.positiveId(entry.key);
      if (id != null && entry.value is String) {
        (linkedByTitle[AnimeDiscovery.normalize(entry.value as String)] ??=
                <int>{})
            .add(id);
      }
    }
    final lookupMedia = <int, CatalogMedia>{};
    void exclude(
      KnownAnimeDestination observation,
      int id,
      Iterable<String> aliases,
    ) {
      knownIds.add(id);
      if (observation.watched) watchedIds.add(id);
      for (final title in {...observation.titles, ...aliases}) {
        final key = AnimeDiscovery.normalize(title);
        if (key.isEmpty) continue;
        knownTitles.add(key);
        if (observation.watched) watchedTitles.add(key);
        (linkedByTitle[key] ??= <int>{}).add(id);
      }
    }

    for (final observation in observations) {
      for (final title in observation.titles) {
        final key = AnimeDiscovery.normalize(title);
        if (key.isEmpty) continue;
        knownTitles.add(key);
        if (observation.watched) watchedTitles.add(key);
      }
      if (observation.id != null)
        exclude(observation, observation.id!, const []);
    }
    int? linkedId(String key) {
      final ids = linkedByTitle[key];
      return ids != null && ids.length == 1 ? ids.single : null;
    }

    final newlyLinked = <AnimeDestination>{};
    Future<void> reconcile(
      KnownAnimeDestination observation,
      Iterable<CatalogMedia> candidates,
    ) async {
      if (!current() ||
          observation.id != null ||
          newlyLinked.contains(observation.source))
        return;
      final match = HomeAnimeIdentity.uniqueMatch(
        candidates,
        observation.titles,
        observation.counts,
      );
      if (match == null || !current()) return;
      final id = HomeAnimeIdentity.positiveId(match['id'])!;
      newlyLinked.add(observation.source);
      exclude(observation, id, AnimeDiscovery.titles(match));
      if (online)
        await backend.rememberIdentity(
          observation.source,
          match,
          current: current,
        );
    }

    for (final key in knownTitles) {
      final entry = localByTitle[key];
      if (entry != null && (entry.media['id'] as int) < 0) {
        final id = entry.media['id'] as int;
        knownIds.add(id);
        if (watchedTitles.contains(key)) watchedIds.add(id);
      }
    }

    final sample = profile.sampleTitleKeys;
    final resolvedTitles = <String, CatalogMedia>{};
    final completed = <int>{};

    final selected = <String>[];
    final selectedIdentities = <int>{};
    for (final key in sample) {
      if (!online && !localByTitle.containsKey(key)) continue;
      final id = linkedId(key);
      if (id != null && !selectedIdentities.add(id)) continue;
      selected.add(key);
      if (online && selected.length >= config.seedHydrationLimit) break;
    }
    final pickedIds = profile.pickedIds;
    final linkedIds = selected.map(linkedId).whereType<int>().toSet();
    final extraIds = profile.extraIds;
    final evidenceCounts = <String, Set<int>>{
      for (final entry in profile.countsByTitle.entries)
        entry.key: Set<int>.of(entry.value),
    };
    final evidenceAliases = <String, List<String>>{};
    for (final observation in observations) {
      for (final title in observation.titles) {
        final key = AnimeDiscovery.normalize(title);
        (evidenceCounts[key] ??= <int>{}).addAll(observation.counts);
        evidenceAliases[key] = <String>{
          ...?evidenceAliases[key],
          ...observation.titles,
        }.toList();
      }
    }
    final hydrated = <int, CatalogMedia>{};
    if (online) {
      final ids = {...linkedIds, ...extraIds}.toList();
      // Resolve known IDs in bounded batches; title matching is only for unresolved identities.
      final batches = await Future.wait([
        for (var i = 0; i < ids.length; i += 20)
          backend.publicAnimeByIds(ids.skip(i).take(20)),
      ]);
      for (final batch in batches) {
        for (final media in batch) {
          if (media['id'] is int) hydrated[media['id'] as int] = media;
        }
      }
    }
    final linkedMedia = {
      for (final id in linkedIds)
        if (hydrated.containsKey(id)) id: hydrated[id]!,
    };
    if (!current()) return empty();
    final titleMedia = online
        ? await backend.lookupTitles(
            selected
                .where((key) => linkedId(key) == null)
                .map((key) => titles[key]!),
            episodeCounts: evidenceCounts,
            aliases: evidenceAliases,
          )
        : <String, CatalogMedia>{};
    if (!current()) return empty();
    for (final key in selected) {
      final bound = linkedId(key);
      final cached = bound != null
          ? localById[bound]?.media
          : localByTitle[key]?.media;
      final media = bound != null
          ? linkedMedia[bound] ?? cached
          : titleMedia[AnimeDiscovery.normalize(titles[key]!)] ?? cached;
      if (media == null) continue;
      final id = media['id'];
      if (id is! int || bound != null && id != bound) continue;
      if (online && id > 0) lookupMedia[id] = media;
      if (profile.isComplete(key, media)) completed.add(id);
      resolvedTitles[key] = media;
    }

    final extra = <CatalogMedia>[
      for (final id in extraIds)
        if (hydrated[id] ?? localById[id]?.media case final CatalogMedia media) media,
    ];
    if (!current()) return empty();
    for (final item in extra) {
      final id = item['id'] as int;
      if (pickedIds.contains(id)) {
        knownIds.add(id);
        knownTitles.addAll(
          AnimeDiscovery.titles(item).map(AnimeDiscovery.normalize),
        );
      }
    }
    knownTitles.addAll(profile.blockedTitles);

    for (final key in sample) {
      if (selected.contains(key)) continue;
      final media = localByTitle[key]?.media;
      if (media != null) {
        resolvedTitles[key] = media;
        if (profile.isComplete(key, media)) completed.add(media['id'] as int);
      }
    }

    final seeds = <int, AnimeTaste>{
      for (final seed in profile.seeds(
        resolvedTitles: resolvedTitles,
        explicitMedia: extra,
        adultAllowed: adultAllowed,
      ))
        seed.media['id'] as int: seed,
    };
    final representatives = RecommendationService.selectSeeds(
      seeds.values,
      limit: config.representativeSeedLimit,
      rotation: rotation,
      config: config,
      adultAllowed: adultAllowed,
    );
    final affinityTraits = <String, double>{};
    for (final seed in seeds.values.where((seed) => seed.weight > 0)) {
      for (final trait in UserTasteProfile.features(
        seed.media,
        config: config,
      ).entries) {
        affinityTraits.update(
          trait.key,
          (value) => value + trait.value * seed.weight,
          ifAbsent: () => trait.value * seed.weight,
        );
      }
    }
    final poolFuture = online
        ? backend.candidatePool(
            representatives.map((seed) => seed.media['id'] as int),
            adultAllowed: adultAllowed,
            refresh: refresh,
            rotation: rotation,
            affinityTraits: affinityTraits,
            config: config,
          )
        : Future<HomeCandidatePool>.value((
            media: const <Map<dynamic, dynamic>>[],
            links: const <int, Map<int, int>>{},
          ));
    // Do not make the Hero wait on an unavailable global reference catalog.
    final frequencyFuture = online && representatives.isNotEmpty
        ? backend
              .traitFrequency()
              .timeout(const Duration(seconds: 3), onTimeout: () => null)
              .catchError((Object _) => null)
        : null;
    final pool = await poolFuture;
    if (!current()) return empty();

    // Reuse metadata already returned by AniList for every unresolved
    // history destination, without sending the rest of the history to AniList.
    if (online) {
      final candidates = [
        ...pool.media,
        ...linkedMedia.values,
        ...lookupMedia.values,
        ...extra,
      ];
      for (var i = 0; i < observations.length && current(); i += 16) {
        await Future.wait(
          observations
              .skip(i)
              .take(16)
              .map((entry) => reconcile(entry, candidates)),
        );
      }
    }
    if (!current()) return empty();
    final reusable = <int, CatalogMedia>{
      for (final media in [
        ...pool.media,
        ...hydrated.values,
        ...lookupMedia.values,
      ])
        if (media['id'] is int) media['id'] as int: media,
    };
    for (final key in titles.keys) {
      final id = linkedId(key);
      if (id != null && reusable.containsKey(id))
        resolvedTitles.putIfAbsent(key, () => reusable[id]!);
    }
    for (final entry in resolvedTitles.entries) {
      final id = entry.value['id'] as int;
      if (knownTitles.contains(entry.key)) {
        knownIds.add(id);
        (linkedByTitle[entry.key] ??= <int>{}).add(id);
      }
      if (profile.watchedTitles.contains(entry.key)) watchedIds.add(id);
      if (profile.isComplete(entry.key, entry.value)) completed.add(id);
    }
    seeds
      ..clear()
      ..addEntries(
        profile
            .seeds(
              resolvedTitles: resolvedTitles,
              explicitMedia: extra,
              adultAllowed: adultAllowed,
            )
            .map((seed) => MapEntry(seed.media['id'] as int, seed)),
      );

    // A known ID is authoritative. Do not hide a different season solely
    // because AniList lists a shared alias. Keep text fallback for unbound titles.
    final unresolved = <String>{};
    final unresolvedWatched = <String>{};
    for (final observation in observations) {
      if (observation.id != null || newlyLinked.contains(observation.source))
        continue;
      final keys = observation.titles
          .map(AnimeDiscovery.normalize)
          .where((key) => key.isNotEmpty);
      unresolved.addAll(keys);
      if (observation.watched) unresolvedWatched.addAll(keys);
    }
    final titleFallback = knownTitles
        .where(
          (key) => !linkedByTitle.containsKey(key) || unresolved.contains(key),
        )
        .toSet();
    final watchedFallback = {
      ...profile.blockedTitles,
      ...watchedTitles.where(
        (key) =>
            !linkedByTitle.containsKey(key) || unresolvedWatched.contains(key),
      ),
    };

    final sequelIds = <int>{};
    for (final id in completed) {
      final relations = seeds[id]?.media['relations'];
      final edges = relations is Map ? relations['edges'] : null;
      if (edges is! List) continue;
      for (final edge in edges.whereType<Map<Object?, Object?>>()) {
        final node = edge['node'];
        if (edge['relationType'] == 'SEQUEL' &&
            node is Map &&
            node['type'] == 'ANIME' &&
            node['id'] is int &&
            !watchedIds.contains(node['id']) &&
            !blockedIds.contains(node['id']))
          sequelIds.add(node['id'] as int);
      }
    }
    Future<List<CatalogMedia>> loadSequels() async {
      final sequelMedia = <int, CatalogMedia>{
        for (final item in pool.media)
          if (sequelIds.contains(item['id'])) item['id'] as int: item,
      };
      final missing = sequelIds
          .where((id) => !sequelMedia.containsKey(id))
          .take(8)
          .toList();
      for (final item in await backend.publicAnimeByIds(missing)) {
        sequelMedia[item['id'] as int] = item;
      }
      if (!current()) return [];
      sequelMedia.removeWhere(
        (_, item) =>
            (!adultAllowed && item['isAdult'] != false) ||
            item['status'] == 'NOT_YET_RELEASED' ||
            item['status'] == 'CANCELLED' ||
            AnimeDiscovery.titles(item).isEmpty ||
            watchedIds.contains(item['id']) ||
            AnimeDiscovery.titles(
              item,
            ).map(AnimeDiscovery.normalize).any(watchedFallback.contains),
      );
      return sequelMedia.values.toList();
    }

    final localPool = local
        .where(
          (entry) =>
              !knownIds.contains(entry.media['id']) &&
              !AnimeDiscovery.titles(entry.media)
                  .map(AnimeDiscovery.normalize)
                  .any(
                    (entry.media['id'] as int) < 0
                        ? knownTitles.contains
                        : titleFallback.contains,
                  ),
        )
        .map((entry) => entry.media)
        .toList();
    final remote = [
      ...pool.media.where((item) => pool.links.containsKey(item['id'])),
      ...pool.media.where((item) => !pool.links.containsKey(item['id'])),
    ];
    final traitFrequency = frequencyFuture == null
        ? null
        : await frequencyFuture;
    if (!current()) return empty();
    final ranked = RecommendationService.rank(
      [...remote, ...localPool],
      seeds.values,
      community: pool.links,
      knownIds: {...knownIds, ...sequelIds},
      knownTitles: titleFallback,
      adultAllowed: adultAllowed,
      now: now,
      traitFrequency: traitFrequency,
      config: config,
      exposed: {
        for (final entry in exposure.entries)
          if (entry.key is int && dateOf(entry.value) != null)
            entry.key as int: dateOf(entry.value)!,
      },
    );
    backend.publishDiagnostics(
      RecommendationDiagnosticSnapshot(
        profile: profile,
        resolvedTitles: resolvedTitles,
        explicitMedia: extra,
        catalog: [
          ...pool.media,
          ...local.map((entry) => entry.media),
          ...resolvedTitles.values,
          ...extra,
        ],
        knownIds: knownIds,
        knownTitles: titleFallback,
        community: pool.links,
        traitFrequency: traitFrequency,
        adultAllowed: adultAllowed,
        heroSize: count,
      ),
    );
    final displayRanked = refresh
        ? RecommendationService.renewOrder(ranked, previousHero, config: config)
        : ranked;
    final franchises = RecommendationService.franchises([
      ...ranked.map((item) => item.media),
      ...seeds.values.map((seed) => seed.media),
    ]);
    final personalized = RecommendationService.diversify(
      displayRanked,
      limit: 12,
      franchiseIds: franchises,
      config: config,
    );
    final percentiles = RecommendationService.affinityPercentiles(
      ranked,
      seeds.values,
      adultAllowed: adultAllowed,
      config: config,
    );
    Featured feature(RankedAnime entry) => featureBuilder(
      entry.media,
      entry.reason ?? 'Para descubrir',
      match: percentiles[entry.media['id']],
    );

    LocalCatalogAnime? localFor(CatalogMedia media) =>
        localById[media['id']] ??
        AnimeDiscovery.titles(media)
            .map((title) => localByTitle[AnimeDiscovery.normalize(title)])
            .whereType<LocalCatalogAnime>()
            .firstOrNull;
    final heroCandidates = RecommendationService.diversify(
      displayRanked,
      limit: count,
      franchiseIds: franchises,
      config: config,
    );
    final hero = heroCandidates.map(feature).toList();
    if (!current()) return empty();

    // Ranking determines what is displayed. Source verification only enriches
    // destinations, so an unavailable extension cannot hide recommendations.
    final heroSources = <String, HomeAnimeSource>{};
    for (var i = 0; i < heroCandidates.length; i++) {
      final local = localFor(heroCandidates[i].media);
      if (local != null && local.media['id'] == heroCandidates[i].media['id']) {
        heroSources[hero[i].identity] = local.source;
      }
    }
    onHeroReady(hero, heroSources);

    final sequels = online
        ? _verifyHomePlan(
            heroCandidates,
            loadSequels,
            localFor,
            adultAllowed: adultAllowed,
            current: current,
            feature: feature,
            onSourceResolved: onSourceResolved,
          ).catchError((Object error, StackTrace stack) {
            if (current())
              logger.warning(
                '[Home] Source verification failed: ${error.runtimeType}',
                null,
                stack,
              );
            return const <VerifiedHomeFeature>[];
          })
        : Future.value(const <VerifiedHomeFeature>[]);
    return (
      items: personalized.map(feature).toList(),
      sequels: sequels,
      localSources: {
        for (final entry in localByTitle.entries) entry.key: entry.value.source,
      },
      notice: online && pool.media.isEmpty
          ? 'No se pudieron cargar recomendaciones de AniList. Puedes volver a intentarlo.'
          : personalized.isEmpty
          ? 'No hay recomendaciones nuevas disponibles.'
          : null,
    );
  }

  Future<List<VerifiedHomeFeature>> _verifyHomePlan(
    List<RankedAnime> heroCandidates,
    Future<List<CatalogMedia>> Function() loadSequels,
    LocalCatalogAnime? Function(CatalogMedia) localFor, {
    required bool adultAllowed,
    required bool Function() current,
    required Featured Function(RankedAnime) feature,
    required void Function(String, HomeAnimeSource) onSourceResolved,
  }) async {
    final sources = backend.enabledSources(adultAllowed: adultAllowed);
    if (sources.isEmpty) return [];
    final confirmed = <VerifiedHomeFeature>[];

    Future<HomeAnimeSource?> verify(
      CatalogMedia media,
      Duration remaining,
      bool Function() active,
    ) {
      const perTitle = HomeRecommendationSources.titleVerificationBudget;
      return backend.verifySource(
        media,
        sources: sources,
        current: active,
        budget: remaining < perTitle ? remaining : perTitle,
        local: localFor(media)?.source,
      );
    }

    return HomeRecommendationSources.withinBudget<List<VerifiedHomeFeature>>(
      HomeRecommendationSources.homeVerificationBudget,
      current: current,
      fallback: () => current() ? List.of(confirmed) : [],
      work: (active, remaining) async {
        final left = remaining();
        final heroBudget =
            left < HomeRecommendationSources.heroVerificationBudget
            ? left
            : HomeRecommendationSources.heroVerificationBudget;
        await HomeRecommendationSources.withinBudget<bool>(
          heroBudget,
          current: active,
          fallback: () => false,
          work: (heroActive, heroRemaining) async {
            // Check only the displayed candidates, without reordering the carousel.
            final known = heroCandidates
                .where((entry) => localFor(entry.media) != null)
                .firstOrNull;
            final candidates = [
              if (known != null) known,
              ...heroCandidates.where((entry) => entry != known),
            ];
            for (final entry in candidates) {
              if (!heroActive()) break;
              final source = await verify(
                entry.media,
                heroRemaining(),
                heroActive,
              );
              if (!heroActive()) break;
              if (source != null)
                onSourceResolved(feature(entry).identity, source);
            }
            return true;
          },
        );

        if (!active()) return List.of(confirmed);
        // This lookup also counts against the global deadline.
        final sequels = await loadSequels();
        if (!active()) return List.of(confirmed);
        for (final media in sequels.take(4)) {
          if (!active()) break;
          final source = await verify(media, remaining(), active);
          if (!active()) break;
          if (source != null) {
            confirmed.add((
              item: featureBuilder(media, 'Siguiente temporada'),
              source: source,
            ));
          }
        }
        return List.of(confirmed);
      },
    );
  }
}
