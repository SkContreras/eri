import 'dart:async';

import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/data/services/featured_session.dart';
import 'package:jiruhub/data/services/home_catalog_presentation.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/data/services/taste_signal_service.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/home_media_preferences.dart';
import 'package:jiruhub/views/widgets/home/featured_carousel.dart';
import 'package:jiruhub/views/widgets/home/featured_feedback_controls.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/controllers/home_catalog_controller.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart';
import 'package:jiruhub/views/widgets/home/home_recent.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';

typedef _HomeCatalog = ({List<Featured> recent, List<Featured> trending});
typedef _VerifiedFeature = ({Featured item, HomeAnimeSource source});
typedef _HomePlan = ({List<Featured> items, Future<List<_VerifiedFeature>> sequels,
  Map<String, HomeAnimeSource> localSources, String? notice});

class StreamingHome extends StatefulWidget {
  const StreamingHome({super.key});

  @override
  State<StreamingHome> createState() => _StreamingHomeState();
}

class _StreamingHomeState extends State<StreamingHome> {
  final _home = Get.find<HomePageController>();
  bool _savingHomeConsent = false;
  int _openGeneration = 0;
  Future<_HomePlan>? _recommendation;
  List<Featured> _hero = const [];
  final _heroSources = <String, HomeAnimeSource>{};
  String? _openedHero;
  final _catalog = HomeCatalogController();
  HomeCatalogData? _featuredCatalogData;
  Object? _featuredCatalogLanguage;
  _HomeCatalog? _featuredCatalog;

  _HomeCatalog _featuresFor(HomeCatalogData data, Object? language) {
    // HomeCatalogData is a record; its list identities represent the payload.
    if (_featuredCatalog == null ||
        !identical(_featuredCatalogData?.recent, data.recent) ||
        !identical(_featuredCatalogData?.trending, data.trending) ||
        _featuredCatalogLanguage != language) {
      _featuredCatalogData = data;
      _featuredCatalogLanguage = language;
      _featuredCatalog = (
        recent: data.recent.map((item) => _catalogFeature(item, 'Estreno reciente')).toList(),
        trending: data.trending.map((item) => _catalogFeature(item, 'En tendencia')).toList(),
      );
    }
    return _featuredCatalog!;
  }
  String? _profileKey;
  int _generation = 0;
  bool _loadingRecommendations = false;
  bool? _planOnline, _planAdultAllowed;
  Timer? _profileTimer;
  late final Listenable _recommendationSettings;
  final _workers = <Worker>[];
  Map _settingMap(String key) {
    final data = JiruHubStorage.getSetting(key);
    return data is Map ? Map.of(data) : {};
  }

  Map _feedback = {};
  int _profileReadGeneration = 0;
  int get _count {
    final value = JiruHubStorage.getSetting(SettingKey.homeRecommendationCount);
    return [3,6,8].contains(value) ? value as int : 6;
  }
  String _feedbackKey(Featured item) =>
      item.anilistId?.toString() ?? 'title:${AnimeDiscovery.normalize(item.title)}';

  bool _showInCatalog(Featured item) {
    final feedback = _feedback;
    final id = feedback[_feedbackKey(item)];
    final title = feedback['title:${AnimeDiscovery.normalize(item.title)}'];
    return !(id is Map && id['action'] == 'hide') &&
        !(title is Map && title['action'] == 'hide');
  }

  Future<void> _recordFeedback(Featured item, String action) async {
    if (!AnimeDiscovery.enabled) return;
    final id = _feedbackKey(item);
    await JiruHubStorage.homeActivity?.updateMap(HomeActivityStore.feedbackKey, (feedback) {
      feedback.remove(id);
      feedback[id] = {'action': action, 'at': DateTime.now().millisecondsSinceEpoch, 'genres': item.genres};
      while (feedback.length > 200) { feedback.remove(feedback.keys.first); }
    }, allowed: () => AnimeDiscovery.enabled);

  }

  static _HomePlan _emptyPlan({String? notice}) => (
    items: const <Featured>[],
    sequels: Future.value(const <_VerifiedFeature>[]),
    localSources: const <String, HomeAnimeSource>{},
    notice: notice,
  );

  Future<_HomePlan> _recommend(List<History> histories, {
    required bool adultAllowed, required DateTime now,
    required int generation, required Map playbackRows,
    bool refresh = false, Set<int> previousHero = const {},
  }) async {
    final sessionKey = _profileKey;
    final online = AnimeDiscovery.enabled;
    bool current() => mounted && AnimeDiscovery.enabled == online && generation == _generation &&
        (JiruHubStorage.getSetting(SettingKey.enableNSFW) == true) == adultAllowed;
    _HomePlan empty() => _emptyPlan();
    if (!current()) return empty();

    final feedback = _feedback;
    final ratings = _settingMap(SettingKey.homePersonalRatings);
    final picks = _settingMap(SettingKey.homeTastePicks);
    final (exposure,favorites,local)=await (
      online?JiruHubStorage.homeActivity?.readMap(HomeActivityStore.exposureKey)??Future<Map>.value({}):Future<Map>.value({}),
      DatabaseService.getFavoritesByType(type: ExtensionType.bangumi),
      HomeRecommendationSources.localCatalog(adultAllowed:adultAllowed),
    ).wait;
    if (!current()) return empty();
    final localByTitle = <String, LocalCatalogAnime>{};
    final localById = <int, LocalCatalogAnime>{};
    for (final entry in local) {
      localById.putIfAbsent(entry.media['id'] as int, () => entry);
      for (final title in AnimeDiscovery.titles(entry.media)) {
        localByTitle.putIfAbsent(AnimeDiscovery.normalize(title), () => entry);
      }
    }

    final titles = <String, String>{};
    final liked = <String>{};
    final lastSeen = <String, DateTime>{};
    final coverage = <String, List<Map>>{};
    for (final favorite in favorites) {
      final key = AnimeDiscovery.normalize(favorite.title);
      if (key.isEmpty) continue;
      titles[key] = favorite.title;
      liked.add(key);
    }
    for (final history in histories.where((item) => item.type == ExtensionType.bangumi)) {
      final key = AnimeDiscovery.normalize(history.title);
      if (key.isEmpty) continue;
      titles.putIfAbsent(key, () => history.title);
      final previous = lastSeen[key];
      if (previous == null || history.date.isAfter(previous)) lastSeen[key] = history.date;
    }
    for (final row in playbackRows.values.whereType<Map>()) {
      final title = row['title'];
      if (title is! String) continue;
      final key = AnimeDiscovery.normalize(title);
      if (key.isEmpty) continue;
      titles.putIfAbsent(key, () => title);
      (coverage[key] ??= []).add(row);
    }
    for (final title in ratings.values.whereType<Map>().map((row) => row['title']).whereType<String>()) {
      final key = AnimeDiscovery.normalize(title);
      if (key.isNotEmpty) titles.putIfAbsent(key, () => title);
    }
    final profileDate = DateTime(now.year, now.month, now.day);
    DateTime? dateOf(Object? raw) => raw is int
        ? DateTime.fromMillisecondsSinceEpoch(raw) : null;
    double weightOf(String key, {bool complete = false}) {
      final rating = ratings[key];
      final groups = coverage[key] ?? const <Map>[];
      final activity = TasteSignalService.activity(groups, now);
      final historical = lastSeen[key];
      final last = historical == null ||
          (activity.last != null && activity.last!.isAfter(historical))
          ? activity.last : historical;
      final covered = TasteSignalService.coverageSeconds(groups);
      final watchedSeconds = activity.seconds > covered ? activity.seconds : covered;
      final score = rating is Map ? rating['score'] : null;
      return RecommendationService.seedWeight(
        favorite: liked.contains(key), completed: complete, watched: last != null,
        dropped: rating is Map && rating['dropped'] == true,
        lastWatched: last, ratedAt: rating is Map ? dateOf(rating['at']) : null,
        rating: score is num ? score.toDouble() : null, now: profileDate,
        watchedSeconds: groups.isEmpty ? null : watchedSeconds,
        activeDays: activity.days,
      );
    }

    final watchedTitles = <String>{...lastSeen.keys, ...coverage.keys};
    final knownTitles = <String>{...liked, ...watchedTitles,
      for (final entry in ratings.entries)
        if (entry.key is String && entry.value is Map &&
            (entry.value as Map)['dropped'] == true) entry.key as String,
    };
    final knownIds = <int>{};
    final watchedIds = <int>{};
    final blockedIds = <int>{};

    // Identity exclusion covers every history/library destination, not just
    // the recent catalog or eight titles selected for taste profiling.
    final inputs = <AnimeDestination, KnownAnimeInput>{};
    void observe(String package, String url, String title, {required bool watched, int? count}) {
      if (package.isEmpty || url.isEmpty || title.trim().isEmpty) return;
      final source = (package: package, url: url);
      final previous = inputs[source];
      inputs[source] = (title: title, watched: watched || (previous?.watched ?? false),
        counts: {...?previous?.counts, if (count != null && count > 0) count});
    }
    for (final favorite in favorites) {
      observe(favorite.package, favorite.url, favorite.title, watched: false);
    }
    for (final history in histories.where((item) => item.type == ExtensionType.bangumi)) {
      observe(history.package, history.url, history.title, watched: true);
    }
    for (final row in playbackRows.values.whereType<Map>()) {
      final package = row['package'], url = row['url'], title = row['title'];
      if (package is String && url is String && title is String) {
        observe(package, url, title, watched: true, count: HomeAnimeIdentity.positiveId(row['count']));
      }
    }
    final observations = await HomeAnimeIdentityStore.load(inputs, current: current);
    if (!current()) return empty();
    final linkedByTitle = <String, Set<int>>{};
    final lookupMedia = <int, Map>{};
    void exclude(KnownAnimeDestination observation, int id, Iterable<String> aliases) {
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
      if (observation.id != null) exclude(observation, observation.id!, const []);
    }
    int? linkedId(String key) {
      final ids = linkedByTitle[key];
      return ids != null && ids.length == 1 ? ids.single : null;
    }
    final newlyLinked = <AnimeDestination>{};
    Future<void> reconcile(KnownAnimeDestination observation, Iterable<Map> candidates) async {
      if (!current() || observation.id != null || newlyLinked.contains(observation.source)) return;
      final match = HomeAnimeIdentity.uniqueMatch(candidates, observation.titles, observation.counts);
      if (match == null || !current()) return;
      final id = HomeAnimeIdentity.positiveId(match['id'])!;
      newlyLinked.add(observation.source);
      exclude(observation, id, AnimeDiscovery.titles(match));
      if (online) await HomeAnimeIdentityStore.remember(observation.source, match, current: current);
    }
    for (final key in knownTitles) {
      final entry = localByTitle[key];
      if (entry != null && (entry.media['id'] as int) < 0) {
        final id = entry.media['id'] as int;
        knownIds.add(id);
        if (watchedTitles.contains(key)) watchedIds.add(id);
      }
    }

    final weights = {for (final key in titles.keys) key: weightOf(key)};
    final sample = weights.keys.where((key) => weights[key] != 0).toList()
      ..sort((a, b) {
        final order = weights[b]!.abs().compareTo(weights[a]!.abs());
        return order != 0 ? order : a.compareTo(b);
      });
    final seeds = <int, AnimeTaste>{};
    final completed = <int>{};
    void addSeed(Map media, double weight, bool favorite) {
      final id = media['id'];
      if (id is! int || weight == 0 || !adultAllowed && media['isAdult'] != false) return;
      final previous = seeds[id];
      if (previous == null) {
        seeds[id] = (media: media, weight: weight, favorite: favorite);
      } else {
        final strongest = previous.weight.abs() >= weight.abs() ? previous : (media: media, weight: weight, favorite: favorite);
        seeds[id] = (media: strongest.media, weight: strongest.weight,
          favorite: previous.favorite || favorite);
      }
    }

    final selected = online ? sample.take(8).toList() : sample
        .where(localByTitle.containsKey).toList();
    final pickedIds = picks.keys.map((id) => int.tryParse(id.toString())).whereType<int>().take(3).toSet();
    final likedIds = feedback.entries.toList().reversed.where((entry) =>
      entry.value is Map && (entry.value as Map)['action'] == 'similar')
      .map((entry) => int.tryParse(entry.key.toString())).whereType<int>().take(5).toSet();
    final linkedIds=selected.map(linkedId).whereType<int>().toSet();
    final extraIds={...pickedIds,...likedIds};
    final hydrated=<int,Map>{};
    if(online){
      final ids={...linkedIds,...extraIds}.toList();
      // At most two ID batches, each with the original eight-row limit.
      final batches=await Future.wait([
        for(var i=0;i<ids.length;i+=8)
          AnimeDiscovery.publicAnimeByIds(ids.skip(i).take(8)),
      ]);
      for(final batch in batches){
        for(final media in batch){
          if(media['id'] is int)hydrated[media['id'] as int]=media;
        }
      }
    }
    final linkedMedia={for(final id in linkedIds)if(hydrated.containsKey(id))id:hydrated[id]!};
    if (!current()) return empty();
    final titleMedia=online?await AnimeDiscovery.lookupRecommendationTitles(
      selected.where((key)=>linkedId(key)==null).map((key)=>titles[key]!)):<String,Map>{};
    if(!current())return empty();
    for(final key in selected){
      final bound=linkedId(key);
      final cached=bound!=null?localById[bound]?.media:localByTitle[key]?.media;
      final media=bound!=null?linkedMedia[bound]??cached:titleMedia[AnimeDiscovery.normalize(titles[key]!)]??cached;
      if(media==null)continue;
      final id=media['id'];
      if(id is! int||bound!=null&&id!=bound)continue;
      if(online&&id>0)lookupMedia[id]=media;
      final complete=TasteSignalService.seriesComplete(media,coverage[key]??[]);
      if(complete)completed.add(id);
      addSeed(media,weightOf(key,complete:complete),liked.contains(key));
    }

    final extra=[for(final id in extraIds)if(hydrated.containsKey(id))hydrated[id]!];
    if (!current()) return empty();
    for (final item in extra) {
      final favorite = pickedIds.contains(item['id']);
      addSeed(item, favorite ? 6 : 3, favorite);
      if (favorite) {
        knownIds.add(item['id'] as int);
        knownTitles.addAll(AnimeDiscovery.titles(item).map(AnimeDiscovery.normalize));
      }
    }
    knownIds.addAll(pickedIds);

    for (final entry in feedback.entries) {
      final id = int.tryParse(entry.key.toString());
      final row = entry.value;
      if (row is! Map) continue;
      final date = dateOf(row['at']);
      if (row['action'] == 'hide' || (row['action'] == 'later' && date != null &&
          now.difference(date) < const Duration(days: 7))) {
        if (id != null) {
          knownIds.add(id);
          blockedIds.add(id);
        }
        final key = entry.key;
        if (key is String && key.startsWith('title:')) {
          knownTitles.add(key.substring(6));
          watchedTitles.add(key.substring(6));
        }
      }
    }

    for (final key in sample) {
      if (selected.contains(key)) continue;
      final media = localByTitle[key]?.media;
      if (media != null && !seeds.containsKey(media['id'])) {
        addSeed(media, weightOf(key), liked.contains(key));
      }
    }

    final representatives = seeds.entries.where((entry) => entry.key > 0 && entry.value.weight > 0).toList()
      ..sort((a, b) {
        final order = b.value.weight.compareTo(a.value.weight);
        return order != 0 ? order : a.key.compareTo(b.key);
      });
    final poolFuture = AnimeDiscovery.recommendationPool(
        representatives.take(5).map((e) => e.key), adultAllowed: adultAllowed, refresh: refresh);
    // Do not make the Hero wait on an unavailable global reference catalog.
    final frequencyFuture = online && representatives.isNotEmpty
        ? AnimeDiscovery.globalTraitFrequency()
            .timeout(const Duration(seconds: 3), onTimeout: () => null)
            .catchError((Object _) => null)
        : null;
    final pool = await poolFuture;
    if (!current()) return empty();

    // Reuse metadata already returned by AniList for every unresolved
    // history destination, without sending the rest of the history to AniList.
    if (online) {
      final candidates = [...pool.media, ...linkedMedia.values, ...lookupMedia.values, ...extra];
      for (var i = 0; i < observations.length && current(); i += 16) {
        await Future.wait(observations.skip(i).take(16).map((entry) => reconcile(entry, candidates)));
      }
    }
    if (!current()) return empty();

    // A known ID is authoritative. Do not hide a different season solely
    // because AniList lists a shared alias. Keep text fallback for unbound titles.
    final unresolved = <String>{};
    final unresolvedWatched = <String>{};
    for (final observation in observations) {
      if (observation.id != null || newlyLinked.contains(observation.source)) continue;
      final keys = observation.titles.map(AnimeDiscovery.normalize).where((key) => key.isNotEmpty);
      unresolved.addAll(keys);
      if (observation.watched) unresolvedWatched.addAll(keys);
    }
    final titleFallback = knownTitles.where((key) => !linkedByTitle.containsKey(key) ||
        unresolved.contains(key) || ratings[key] is Map && (ratings[key] as Map)['dropped'] == true)
        .toSet();
    final watchedFallback = watchedTitles.where((key) => !linkedByTitle.containsKey(key) ||
        unresolvedWatched.contains(key)).toSet();

    final sequelIds = <int>{};
    for (final id in completed) {
      final relations = seeds[id]?.media['relations'];
      final edges = relations is Map ? relations['edges'] : null;
      if (edges is! List) continue;
      for (final edge in edges.whereType<Map>()) {
        final node = edge['node'];
        if (edge['relationType'] == 'SEQUEL' && node is Map &&
            node['type'] == 'ANIME' && node['id'] is int &&
            !watchedIds.contains(node['id']) && !blockedIds.contains(node['id'])) sequelIds.add(node['id'] as int);
      }
    }
    Future<List<Map>> loadSequels() async {
      final sequelMedia = <int, Map>{for (final item in pool.media)
        if (sequelIds.contains(item['id'])) item['id'] as int: item};
      final missing = sequelIds.where((id) => !sequelMedia.containsKey(id)).take(8).toList();
      for (final item in await AnimeDiscovery.publicAnimeByIds(missing)) {
        sequelMedia[item['id'] as int] = item;
      }
      if (!current()) return [];
      sequelMedia.removeWhere((_, item) => (!adultAllowed && item['isAdult'] != false) ||
        item['status'] == 'NOT_YET_RELEASED' || item['status'] == 'CANCELLED' ||
        AnimeDiscovery.titles(item).isEmpty ||
        watchedIds.contains(item['id']) ||
        AnimeDiscovery.titles(item).map(AnimeDiscovery.normalize).any(watchedFallback.contains));
      return sequelMedia.values.toList();
    }

    final localPool = local.where((entry) => !knownIds.contains(entry.media['id']) &&
        !AnimeDiscovery.titles(entry.media).map(AnimeDiscovery.normalize).any(
          (entry.media['id'] as int) < 0 ? knownTitles.contains : titleFallback.contains))
      .take(25).map((entry) => entry.media).toList();
    final remote = [...pool.media.where((item) => pool.links.containsKey(item['id'])),
      ...pool.media.where((item) => !pool.links.containsKey(item['id']))];
    final traitFrequency = frequencyFuture == null ? null : await frequencyFuture;
    if (!current()) return empty();
    final ranked = RecommendationService.rank([
      ...remote.take(100 - localPool.length), ...localPool,
    ], seeds.values, community: pool.links, knownIds: {...knownIds, ...sequelIds},
      knownTitles: titleFallback, adultAllowed: adultAllowed, now: now,
      traitFrequency: traitFrequency,
      exposed: {for (final entry in exposure.entries)
        if (entry.key is int && dateOf(entry.value) != null)
          entry.key as int: dateOf(entry.value)!});
    final displayRanked = refresh
        ? RecommendationService.renewOrder(ranked, previousHero)
        : ranked;
    final franchises = RecommendationService.franchises([
      ...ranked.map((item) => item.media), ...seeds.values.map((seed) => seed.media),
    ]);
    final personalized = RecommendationService.diversify(displayRanked,
      limit: 12, franchiseIds: franchises);
    final percentiles = RecommendationService.affinityPercentiles(ranked, seeds.values,
      adultAllowed: adultAllowed);
    Featured feature(RankedAnime entry) => _catalogFeature(entry.media,
        entry.reason ?? 'Para descubrir', match: percentiles[entry.media['id']]);

    LocalCatalogAnime? localFor(Map media) => localById[media['id']] ??
        AnimeDiscovery.titles(media).map((title) => localByTitle[AnimeDiscovery.normalize(title)])
          .whereType<LocalCatalogAnime>().firstOrNull;
    final heroCandidates = RecommendationService.diversify(displayRanked,
      limit: _count, franchiseIds: franchises);
    final hero = heroCandidates.map(feature).toList();
    if (!current()) return empty();

    // Ranking determines what is displayed. Source verification only enriches
    // destinations, so an unavailable extension cannot hide recommendations.
    setState(() {
      _hero = hero;
      for (var i = 0; i < heroCandidates.length; i++) {
        final local = localFor(heroCandidates[i].media);
        if (local != null && local.media['id'] == heroCandidates[i].media['id']) {
          _heroSources[hero[i].identity] = local.source;
        }
      }
    });
    if (sessionKey != null) FeaturedSession.shared.remember(sessionKey, hero, now);

    final sequels = online
        ? _verifyHomePlan(heroCandidates, loadSequels, localFor,
            adultAllowed: adultAllowed, current: current, feature: feature)
          .catchError((Object error, StackTrace stack) {
            if (current()) logger.warning('[Home] Source verification failed: ${error.runtimeType}', null, stack);
            return const <_VerifiedFeature>[];
          })
        : Future.value(const <_VerifiedFeature>[]);
    return (items: personalized.map(feature).toList(), sequels: sequels,
      localSources: {for (final entry in localByTitle.entries) entry.key: entry.value.source},
      notice: online && pool.media.isEmpty
          ? 'No se pudieron cargar recomendaciones de AniList. Puedes volver a intentarlo.'
          : personalized.isEmpty ? 'No hay recomendaciones nuevas disponibles.' : null);
  }

  Future<List<_VerifiedFeature>> _verifyHomePlan(
      List<RankedAnime> heroCandidates, Future<List<Map>> Function() loadSequels,
      LocalCatalogAnime? Function(Map) localFor, {
      required bool adultAllowed, required bool Function() current,
      required Featured Function(RankedAnime) feature,
  }) async {
    final sources = HomeRecommendationSources.enabledAnimeSources(adultAllowed: adultAllowed);
    if (sources.isEmpty) return [];
    final confirmed = <_VerifiedFeature>[];

    Future<HomeAnimeSource?> verify(Map media, Duration remaining, bool Function() active) {
      const perTitle = HomeRecommendationSources.titleVerificationBudget;
      return HomeRecommendationSources.verify(media, sources: sources, current: active,
          budget: remaining < perTitle ? remaining : perTitle, local: localFor(media)?.source,
          rememberIdentity: true);
    }

    return HomeRecommendationSources.withinBudget<List<_VerifiedFeature>>(
      HomeRecommendationSources.homeVerificationBudget,
      current: current,
      fallback: () => current() ? List.of(confirmed) : [],
      work: (active, remaining) async {
        final left = remaining();
        final heroBudget = left < HomeRecommendationSources.heroVerificationBudget
            ? left : HomeRecommendationSources.heroVerificationBudget;
        await HomeRecommendationSources.withinBudget<bool>(heroBudget,
          current: active,
          fallback: () => false,
          work: (heroActive, heroRemaining) async {
            // Check only the displayed candidates, without reordering the carousel.
            final known = heroCandidates.where((entry) => localFor(entry.media) != null).firstOrNull;
            final candidates = [if (known != null) known,
              ...heroCandidates.where((entry) => entry != known)];
            for (final entry in candidates) {
              if (!heroActive()) break;
              final source = await verify(entry.media, heroRemaining(), heroActive);
              if (!heroActive()) break;
              if (source != null) _heroSources[feature(entry).identity] = source;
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
            confirmed.add((item: _catalogFeature(media, 'Siguiente temporada'), source: source));
          }
        }
        return List.of(confirmed);
      },
    );
  }

  Featured _catalogFeature(Map item, String reason, {int? match}) {
    final aliases = AnimeDiscovery.titles(item);
    final start = item['startDate'];
    final year = item['seasonYear'] as int? ?? (start is Map ? start['year'] as int? : null);
    final id = item['id'] as int;
    return Featured(
      title: HomeCatalogPresentation.title(item, JiruHubStorage.getSetting(SettingKey.language)),
      overview: HomeCatalogPresentation.overview(item['description']),
      meta: [
        if (start is Map && start['year'] != null && start['month'] != null && start['day'] != null)
          '${start['day']}/${start['month']}/${start['year']}'
        else if (year != null) '$year',
        if (item['episodes'] is int) '${item['episodes']} episodios',
      ],
      backdrop: item['bannerImage'] as String? ?? '',
      cover: (item['coverImage'] as Map?)?['large'] as String?,
      reason: reason,
      match: match,
      anilistId: id > 0 ? id : null,
      recommendationId: id,
      episodeCount: HomeAnimeIdentity.positiveId(item['episodes']),
      genres: (item['genres'] as List?)?.whereType<String>().toList() ?? const [],
      malId: item['idMal'] as int?,
      artworkYear: year,
      artworkFormat: item['format'] as String?,
      artworkAliases: aliases,
      trailerAniListId: id > 0 ? id : null,
      trailerHasPrequel: AnimeDiscovery.hasAnimePrequel(item),
      youtubeId: AnimeDiscovery.trailer(item),
    );
  }

  Future<void> _openRecommended(Featured item) async {
    final attempt = ++_openGeneration;
    final generation = _generation;
    bool current() => mounted && attempt == _openGeneration && generation == _generation &&
        Get.find<MainController>().selectedTab.value == 0 &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    final sources = HomeRecommendationSources.enabledAnimeSources(
      adultAllowed: JiruHubStorage.getSetting(SettingKey.enableNSFW) == true,
    );
    final known = _heroSources[item.identity];
    if (known != null && sources.containsKey(known.package)) {
      _openSource(known);
      return;
    }
    final match = item.anilistId != null
        ? await HomeRecommendationSources.verify({
            'id': item.anilistId,
            'title': {'romaji': item.title},
            'synonyms': item.artworkAliases,
            'seasonYear': item.artworkYear,
            'episodes': item.episodeCount,
          }, sources: sources, current: current, budget: const Duration(seconds: 8),
            rememberIdentity: AnimeDiscovery.enabled)
        : await HomeRecommendationSources.resolveTitle([item.title, ...item.artworkAliases],
            sources: sources, current: current);
    if (!current()) return;
    if (match != null) {
      _openSource(match);
    } else {
      showPlatformSnackbar(context: context, title: 'Disponibilidad',
        content: 'No se pudo confirmar un destino para este anime. Puedes buscarlo en las fuentes manualmente.',
        severity: fluent.InfoBarSeverity.warning);
      _searchTitle(item.title);
    }
  }

  void _searchTitle(String title) {
    ++_openGeneration;
    Get.find<MainController>().changeTab(1);
    router.go(Uri(path: '/search', queryParameters: {'q': title}).toString());
  }

  void _openSource(HomeAnimeSource source) {
    ++_openGeneration;
    router.push(Uri(path: '/detail', queryParameters: {
      'package': source.package, 'url': source.url,
    }).toString());
  }

  void _skipHero(Featured item) {
    final id = item.recommendationId;
    if (id == null || _openedHero == item.identity || !AnimeDiscovery.enabled) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final store = JiruHubStorage.homeActivity;
    if (store == null) return;
    unawaited(store.updateMap(HomeActivityStore.exposureKey, (exposure) {
      exposure.removeWhere((_, value) => value is! int ||
          now - value >= const Duration(days: 1).inMilliseconds);
      exposure.remove(id);
      exposure[id] = now;
      while (exposure.length > 100) { exposure.remove(exposure.keys.first); }
    }, allowed: () => AnimeDiscovery.enabled).catchError((Object error) {
      logger.warning('[Home] Exposure write failed: ${error.runtimeType}');
    }));
  }

  Future<void> _rateHistory(History history) async {
    final key = AnimeDiscovery.normalize(history.title);
    if (key.isEmpty) return;
    final ratings = _settingMap(SettingKey.homePersonalRatings);
    final current = ratings[key];
    final choice = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(history.title),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Wrap(spacing: 6, children: [
              for (var score = 1; score <= 10; score++)
                ChoiceChip(
                  label: Text('$score'),
                  selected: current is Map && current['score'] == score,
                  onSelected: (_) => Navigator.pop(context, score),
                ),
            ]),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, -1),
            child: const Text('Marcar como abandonado'),
          ),
          if (current is Map)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 0),
              child: const Text('Borrar mi valoración'),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final updated = _settingMap(SettingKey.homePersonalRatings);
    if (choice == 0) {
      updated.remove(key);
    } else {
      updated[key] = {
        'title': history.title,
        if (choice > 0) 'score': choice,
        'dropped': choice == -1,
        'at': DateTime.now().millisecondsSinceEpoch,
      };
    }
    await JiruHubStorage.setSetting(SettingKey.homePersonalRatings, updated);
  }

  Future<void> _toggleTastePick(String id, String title) async {
    final picks = _settingMap(SettingKey.homeTastePicks);
    if (picks.containsKey(id)) {
      picks.remove(id);
    } else if (picks.length < 3) {
      picks[id] = title;
    }
    await JiruHubStorage.setSetting(SettingKey.homeTastePicks, picks);
  }

  Widget _tastePicker(_HomeCatalog catalog) {
    final picks = _settingMap(SettingKey.homeTastePicks);
    final choices = <String, String>{
      for (final entry in picks.entries)
        if (entry.key is String && entry.value is String)
          entry.key as String: entry.value as String,
      for (final item in [...catalog.trending.where(_showInCatalog).take(8),
          ...catalog.recent.where(_showInCatalog).take(4)])
        if (item.anilistId != null) item.anilistId.toString(): item.title,
    };
    if (choices.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Elige hasta tres animes que te gusten',
          style: Theme.of(context).textTheme.titleMedium),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final entry in choices.entries)
            FilterChip(
              label: Text(entry.value),
              selected: picks.containsKey(entry.key),
              onSelected: picks.containsKey(entry.key) || picks.length < 3
                  ? (_) => _toggleTastePick(entry.key, entry.value) : null,
            ),
        ]),
      ]),
    );
  }

  Future<void> _saveHomeConsent({required bool allow}) async {
    if (_savingHomeConsent) return;
    setState(() => _savingHomeConsent = true);
    try {
      await JiruHubStorage.settings.putAll(
        JiruHubStorage.homeConsentSettings(allow: allow),
      );
    } catch (_) {
      if (mounted) {
        showPlatformSnackbar(
          context: context,
          title: 'Privacidad',
          content: 'No se pudo guardar tu elección.',
          severity: fluent.InfoBarSeverity.error,
        );
      }
    } finally {
      if (mounted) setState(() => _savingHomeConsent = false);
    }
  }

  Widget _homeConsent() => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Recomendaciones y avances', style: Theme.of(context).textTheme.titleMedium),
        const Text(
          'AniList proporciona el catálogo y sugerencias a partir de hasta cinco títulos representativos. '
          'Para identificarlos, podemos consultar hasta ocho títulos de tu historial y favoritos. Tus notas y progreso se quedan aquí. Jikan ayuda a buscar avances y YouTube '
          'los reproduce. Con una credencial válida de TMDB, el destacado consulta imágenes, logotipos y la sinopsis en español por título y año. '
          'Al pulsar Activar, permites el catálogo, los metadatos, YouTube, la reproducción automática de avances y las imágenes de TMDB. '
          'Los avances empiezan sin sonido cuando el perfil de rendimiento y la integración de YouTube lo permiten; el perfil Económico no los reproduce automáticamente. '
          'Puedes cambiar cada permiso en Ajustes. Si eliges «Ahora no», se conservan tus preferencias actuales.',
        ),
        Wrap(spacing: 8, children: [
          FilledButton(
            onPressed: _savingHomeConsent ? null : () => _saveHomeConsent(allow: true),
            child: const Text('Activar'),
          ),
          TextButton(
            onPressed: _savingHomeConsent ? null : () => _saveHomeConsent(allow: false),
            child: const Text('Ahora no'),
          ),
        ]),
      ],
    ),
  );

  @override
  void initState() {
    super.initState();
    _recommendationSettings = JiruHubStorage.settings.listenable(keys: [
      SettingKey.homeOnlineDiscovery, SettingKey.enableNSFW,
      SettingKey.homeRecommendationCount,
      SettingKey.homeTastePicks, SettingKey.homePersonalRatings, SettingKey.language,
    ]);
    _recommendationSettings.addListener(_scheduleProfile);
    JiruHubStorage.homeActivity?.playbackChanges.addListener(_scheduleProfile);
    JiruHubStorage.homeActivity?.feedbackChanges.addListener(_scheduleProfile);
    ExtensionUtils.runtimeChanges.addListener(_scheduleProfile);
    _workers.add(ever(_home.resents, (_) => _scheduleProfile()));
    _workers.add(ever(_home.favorites, (_) => _scheduleProfile()));
    _workers.add(ever(Get.find<MainController>().selectedTab, (tab) {
      if (tab == 0) _scheduleProfile();
    }));
    _scheduleProfile();
  }

  // Coalesce bursts (Hive writes, history reloads and extension installs).
  // The callback runs outside build and is disposed with this widget.
  void _scheduleProfile() {
    ++_profileReadGeneration;
    _profileTimer?.cancel();
    _profileTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) unawaited(_syncProfile());
    });
  }

  Future<void> _syncProfile({bool refresh = false}) async {
    if (!mounted) return;
    final readGeneration = ++_profileReadGeneration;
    final online = AnimeDiscovery.enabled;
    // Disable immediately; enable only once hidden-title feedback is loaded.
    if (!online) _catalog.setEnabled(false);
    Map feedback;
    Map playbackRows;
    try {
      feedback = await JiruHubStorage.homeActivity?.readMap(HomeActivityStore.feedbackKey) ?? {};
      if (!mounted || readGeneration != _profileReadGeneration ||
          online != AnimeDiscovery.enabled) return;
      _feedback=feedback;
      // Public catalog needs the hide filter, not the complete playback history.
      _catalog.setEnabled(online);
      playbackRows = await PlaybackTasteStore.read();
    } catch (error, stack) {
      logger.warning('[Home] Local activity read failed', error, stack);
      if (!mounted || readGeneration != _profileReadGeneration) return;
      // Keep the previous hidden-title filter if a disk read fails.
      feedback = _feedback;
      playbackRows = {};
    }
    if (!mounted || readGeneration != _profileReadGeneration ||
        online != AnimeDiscovery.enabled) return;
    _feedback = feedback;
    _catalog.setEnabled(online);
    final histories = _home.resents.toList();
    final now = DateTime.now();
    final adultAllowed = JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;
    final animeHistory = histories.where((item) => item.type == ExtensionType.bangumi);
    final animeFavorites = _home.favorites[ExtensionType.bangumi] ?? <Favorite>[];
    final familiar = {
      ...animeHistory.map((item) => AnimeDiscovery.normalize(item.title)),
      ...animeFavorites.map((item) => AnimeDiscovery.normalize(item.title)),
    }..remove('');
    final picks = _settingMap(SettingKey.homeTastePicks);
    final ratings = _settingMap(SettingKey.homePersonalRatings);
    final watchDays = animeHistory.map((item) =>
      '${AnimeDiscovery.normalize(item.title)}:${item.date.toIso8601String().substring(0, 10)}')
        .toSet().toList()..sort();
    final activityGroups = <String, List<Map>>{};
    for (final row in playbackRows.values.whereType<Map>()) {
      final title = row['title'];
      if (title is! String) continue;
      final key = AnimeDiscovery.normalize(title);
      if (key.isNotEmpty) (activityGroups[key] ??= []).add(row);
    }
    final activityBuckets = <String>[];
    for (final entry in activityGroups.entries) {
      final activity = TasteSignalService.activity(entry.value, now);
      activityBuckets.add('${entry.key}:${TasteSignalService.activityBucket(activity.seconds)}:${activity.days}');
    }
    activityBuckets.sort();
    final completedGroups = [
      for (final entry in playbackRows.entries)
        if (entry.value is Map && (entry.value as Map)['count'] is int &&
            TasteSignalService.groupComplete(entry.value as Map, (entry.value as Map)['count'] as int))
          entry.key.toString(),
    ]..sort();
    final sources = HomeRecommendationSources.enabledAnimeSources(adultAllowed: adultAllowed)
        .entries.map((entry) => '${entry.key}:${entry.value.extension.version}').toList()..sort();
    final profileKey = [
      online, adultAllowed, _count, now.year, now.month, now.day,
      familiar.toList()..sort(), animeFavorites.map((item) => item.title).toSet().toList()..sort(),
      watchDays, activityBuckets, completedGroups, sources, ExtensionUtils.runtimeChanges.value,
      JiruHubStorage.getSetting(SettingKey.language), _feedback, picks, ratings,
    ].join('|');
    if (!refresh && _profileKey == profileKey) return;
    final previousHero = refresh
        ? _hero.map((item) => item.recommendationId).whereType<int>().toSet()
        : const <int>{};
    if (!online || refresh) FeaturedSession.shared.clear();
    if (refresh && online) unawaited(_catalog.refresh());
    final generation = ++_generation;
    ++_openGeneration;
    setState(() {
      _profileKey = profileKey;
      _planOnline = online;
      _planAdultAllowed = adultAllowed;
      _hero = const [];
      _heroSources.clear();
      _openedHero = null;
      _loadingRecommendations = true;
      _recommendation = _recommend(histories, adultAllowed: adultAllowed,
          now: now, generation: generation, playbackRows: playbackRows,
          refresh: refresh, previousHero: previousHero)
        .catchError((Object error, StackTrace stack) {
          logger.warning('[Home] Recommendation plan failed: ${error.runtimeType}', null, stack);
          if (mounted && generation == _generation) {
            setState(() {
              _hero = const [];
              _heroSources.clear();
            });
          }
          return _emptyPlan(notice: 'No se pudieron cargar las recomendaciones. Inténtalo de nuevo.');
        }).whenComplete(() {
          if (mounted && generation == _generation) {
            setState(() => _loadingRecommendations = false);
          }
        });
    });
  }

  void _renewRecommendations() {
    _profileTimer?.cancel();
    unawaited(_syncProfile(refresh: true));
  }

  @override
  void dispose() {
    ++_generation;
    ++_openGeneration;
    ++_profileReadGeneration;
    _profileTimer?.cancel();
    _recommendationSettings.removeListener(_scheduleProfile);
    JiruHubStorage.homeActivity?.playbackChanges.removeListener(_scheduleProfile);
    JiruHubStorage.homeActivity?.feedbackChanges.removeListener(_scheduleProfile);
    ExtensionUtils.runtimeChanges.removeListener(_scheduleProfile);
    for (final worker in _workers) { worker.dispose(); }
    _catalog.dispose();
    super.dispose();
  }

  // Only settings that directly affect rendering. Profile-only settings
  // are handled by the debounced recommendation listener above.
  late final _viewSettings = JiruHubStorage.settings.listenable(keys: [
    SettingKey.homeConsentAnswered, SettingKey.homeOnlineDiscovery,
    SettingKey.homeMetadata, SettingKey.homeAutoplay, SettingKey.homeYouTubePreview,
    SettingKey.homePreviewSeconds, SettingKey.homePerformanceProfile,
    SettingKey.homeRotation, SettingKey.homeAnimations, SettingKey.homeRotationSeconds,
    SettingKey.homeTastePicks, SettingKey.enableNSFW, SettingKey.homeTmdbArtwork,
    SettingKey.tmdbKey, SettingKey.language,
  ]);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _viewSettings,
    builder: (context, box, _) => Obx(() {
    final online = AnimeDiscovery.enabled;
    final artwork = box.get(SettingKey.homeTmdbArtwork) == true && (box.get(SettingKey.tmdbKey) as String? ?? '').isNotEmpty;
    final metadata = AnimeDiscovery.metadataEnabled;
    final autoplay = AnimeDiscovery.autoplay;
    final youtubeAllowed = box.get(SettingKey.homeYouTubePreview) == true;
    final showHomeConsent = box.get(SettingKey.homeConsentAnswered) != true &&
        !online && !metadata && !youtubeAllowed;
    final previewSeconds = HomeMediaPreferences.parseSeconds(box.get(SettingKey.homePreviewSeconds));
    final rotation = box.get(SettingKey.homeRotation) != false;
    final animations = box.get(SettingKey.homeAnimations) != false;
    final seconds = box.get(SettingKey.homeRotationSeconds);
    final interval = Duration(seconds: [8,12,20].contains(seconds) ? seconds as int : 12);
    final performance = HomePerformanceProfile.parse(box.get(SettingKey.homePerformanceProfile));
    final histories = _home.resents.toList();
    final favorites = <ExtensionType, List<Favorite>>{
      for (final entry in _home.favorites.entries) entry.key: List.of(entry.value),
    };
    final adultAllowed = box.get(SettingKey.enableNSFW) == true;
    final activePlan = _planOnline == online && _planAdultAllowed == adultAllowed;
    final visibleHero = activePlan ? _hero : const <Featured>[];
    final profileKey = _profileKey ?? 'home-loading';
    final familiar = {
      ...histories.where((item) => item.type == ExtensionType.bangumi)
          .map((item) => AnimeDiscovery.normalize(item.title)),
      ...(favorites[ExtensionType.bangumi] ?? <Favorite>[])
          .map((item) => AnimeDiscovery.normalize(item.title)),
    }..remove('');
    final picks = _settingMap(SettingKey.homeTastePicks);
    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (histories.any((h) => h.type == ExtensionType.bangumi)) ...[
        ContinueWatching(histories: histories, onRate: _rateHistory),
        const SizedBox(height: 24),
      ],
      if (showHomeConsent) _homeConsent(),
      if (visibleHero.isNotEmpty)
        FeaturedCarousel(
          key: ValueKey(profileKey),
          items: visibleHero,
          tmdbArtwork: artwork,
          initialIndex: FeaturedSession.shared.indexFor(profileKey, visibleHero),
          onManualSkip: _skipHero,
          onSelectionChanged: (item) {
            _openedHero = null;
            FeaturedSession.shared.select(profileKey, item);
          },
          autoplay: autoplay,
          youtubeAllowed: youtubeAllowed, previewSeconds: previewSeconds,
          profile: performance,
          rotation: rotation, interval: interval, animations: animations,
          onFeedback: _recordFeedback,
          onRefresh: online ? _renewRecommendations : null,
          refreshing: _loadingRecommendations,
          onView: (item) {
            _openedHero = item.identity;
            unawaited(_openRecommended(item));
          },
        )
      else
        FeaturedHero(
          profile: performance, animations: animations,
          showPreviewActions: false,
          item: const Featured(
            title: 'サメeri', overview: 'Explora el catálogo de anime.',
            meta: [], backdrop: '', reason: 'Inicio', match: null),
          onView: () => _searchTitle(''),
        ),
      if (online && visibleHero.isEmpty)
        Align(alignment: Alignment.center,
          child: FeaturedFeedbackControls(
            onRefresh: _renewRecommendations,
            refreshing: _loadingRecommendations,
          )),
      if (!online && !showHomeConsent)
        Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
          const Expanded(child: Text('Catálogo y recomendaciones en línea desactivados.', style: TextStyle(color: Colors.white60))),
          TextButton(onPressed: () {
            Get.find<MainController>().changeTab(4);
            router.go('/settings');
          }, child: const Text('Privacidad')),
        ])),
      const SizedBox(height: 23),
      FutureBuilder<_HomePlan>(
          key: ValueKey(_recommendation),
          future: activePlan ? _recommendation : null,
          builder: (context, snapshot) {
            if (!activePlan) return const SizedBox.shrink();
            final plan = snapshot.connectionState == ConnectionState.done ? snapshot.data : null;
            if (plan == null && !snapshot.hasError) {
              return const Padding(padding: EdgeInsets.only(top: 16),
                child: Text('Cargando recomendaciones…'));
            }
            if (snapshot.hasError) {
              return Row(children: [
                const Expanded(child: Text('No se pudieron cargar las recomendaciones.')),
                TextButton(onPressed: _renewRecommendations, child: const Text('Reintentar')),
              ]);
            }
            final ready = plan!;
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (ready.notice != null)
                Padding(padding: const EdgeInsets.only(top: 16), child: Row(children: [
                  Expanded(child: Text(ready.notice!)),
                  TextButton(onPressed: _loadingRecommendations ? null : _renewRecommendations,
                    child: const Text('Reintentar')),
                ])),
              FutureBuilder<List<_VerifiedFeature>>(
                future: ready.sequels,
                builder: (context, verification) {
                  final entries = verification.data ?? const <_VerifiedFeature>[];
                  return AnimeCatalogRail(
                    title: 'Siguiente temporada',
                    subtitle: 'Continúa las series que terminaste',
                    items: [for (final entry in entries) entry.item],
                    onOpen: (item) => _openSource(entries.firstWhere((e) => e.item == item).source),
                  );
                },
              ),
              AnimeCatalogRail(
                title: 'Para ti',
                subtitle: 'Recomendaciones para descubrir',
                items: ready.items,
                onOpen: (item) {
                  final local = [item.title, ...item.artworkAliases]
                      .map((title) => ready.localSources[AnimeDiscovery.normalize(title)])
                      .whereType<HomeAnimeSource>().firstOrNull;
                  if (local != null && item.anilistId == null) {
                    _openSource(local);
                  } else {
                    _openRecommended(item);
                  }
                },
              ),
            ]);
          },
        ),
      if (online)
        ListenableBuilder(
          listenable: _catalog,
          builder: (context, _) {
            final data = _catalog.data;
            if (data == null || data.recent.isEmpty && data.trending.isEmpty) {
              _featuredCatalogData = null;
              _featuredCatalog = null;
              return Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _catalog.loading
                      ? 'Cargando catálogo…' : 'El catálogo de AniList no está disponible ahora.',
                  style: const TextStyle(color: Colors.white70),
                ),
              );
            }
            final catalog = _featuresFor(data, box.get(SettingKey.language));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (familiar.length < 3 || picks.isNotEmpty) _tastePicker(catalog),
                AnimeCatalogRail(
                  title: 'Estrenos recientes',
                  subtitle: 'Estrenados en los últimos 90 días',
                  items: catalog.recent.where(_showInCatalog).toList(),
                  onOpen: _openRecommended,
                ),
                AnimeCatalogRail(
                  title: 'En tendencia',
                  subtitle: 'Anime en emisión con más actividad en AniList',
                  items: catalog.trending.where(_showInCatalog).toList(),
                  onOpen: _openRecommended,
                ),
              ],
            );
          },
        ),
      if (histories.any((h) => h.type != ExtensionType.bangumi)) ...[
        const SizedBox(height: 22),
        HomeRecent(data: histories.where((h) => h.type != ExtensionType.bangumi).toList()),
      ],
    ]);
    return _HomeViewport(child: content);
  }),
  );
}

// The child is constructed outside LayoutBuilder. Resizing changes only the
// viewport padding, not recommendation/catalog widget construction.
class _HomeViewport extends StatelessWidget {
  const _HomeViewport({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final horizontalPadding = constraints.maxWidth < 1050 ? 20.0 : 34.0;
      return SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(horizontalPadding, 18, horizontalPadding, 30),
          child: child,
        ),
      );
    },
  );
}
