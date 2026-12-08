import 'dart:async';

import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/data/services/featured_session.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/taste_signal_service.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/home_media_preferences.dart';
import 'package:jiruhub/views/widgets/home/featured_carousel.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart';
import 'package:jiruhub/views/widgets/home/my_library.dart';
import 'package:jiruhub/views/widgets/home/home_recent.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';

typedef _HomeCatalog = ({List<Featured> recent, List<Featured> trending});
typedef _HomePlan = ({List<Featured> items, Future<_PlayablePlan> playable,
  Map<String, HomeAnimeSource> localSources});
typedef _PlayablePlan = ({List<Featured> hero, List<Featured> sequels,
  Map<String, HomeAnimeSource> sources});

class StreamingHome extends StatefulWidget {
  const StreamingHome({super.key});

  @override
  State<StreamingHome> createState() => _StreamingHomeState();
}

class _StreamingHomeState extends State<StreamingHome> {
  final _home = Get.find<HomePageController>();
  bool _savingHomeConsent = false;
  bool _resolving = false;
  Future<_HomePlan>? _recommendation;
  Featured? _previousHero;
  bool _openedHero = false;
  Future<_HomeCatalog>? _catalog;
  DateTime? _catalogAt;
  String? _profileKey;
  int _generation = 0;
  Map _settingMap(String key) {
    final data = JiruHubStorage.getSetting(key);
    return data is Map ? Map.of(data) : {};
  }

  Map get _feedback {
    final value = JiruHubStorage.getSetting(SettingKey.homeFeedback);
    return value is Map ? Map.of(value) : {};
  }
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
    final feedback = _feedback;
    final id = _feedbackKey(item);
    feedback.remove(id);
    feedback[id] = {'action': action, 'at': DateTime.now().millisecondsSinceEpoch, 'genres': item.genres};
    while (feedback.length > 200) { feedback.remove(feedback.keys.first); }
    await JiruHubStorage.setSetting(SettingKey.homeFeedback, feedback);

  }

  Future<_HomePlan> _recommend(List<History> histories, {
    required bool adultAllowed, required DateTime now,
  }) async {
    final generation = ++_generation;
    final sessionKey = _profileKey;
    final online = AnimeDiscovery.enabled;
    const emptyPlayable = (hero: <Featured>[], sequels: <Featured>[],
      sources: <String, HomeAnimeSource>{});
    bool current() => mounted && AnimeDiscovery.enabled == online && generation == _generation &&
        (JiruHubStorage.getSetting(SettingKey.enableNSFW) == true) == adultAllowed;
    _HomePlan empty() => (items: const <Featured>[], playable: Future.value(emptyPlayable), localSources: const {});
    if (!current()) return empty();

    final feedback = _feedback;
    final ratings = _settingMap(SettingKey.homePersonalRatings);
    final picks = _settingMap(SettingKey.homeTastePicks);
    final exposure = _settingMap(SettingKey.homeRecommendationHistory);
    final favorites = await DatabaseService.getFavoritesByType(type: ExtensionType.bangumi);
    final local = await HomeRecommendationSources.localCatalog(adultAllowed: adultAllowed);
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
    for (final row in PlaybackTasteStore.read().values.whereType<Map>()) {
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
      final last = lastSeen[key] ?? TasteSignalService.activity(coverage[key] ?? [], now).last;
      final score = rating is Map ? rating['score'] : null;
      return RecommendationService.seedWeight(
        favorite: liked.contains(key), completed: complete, watched: last != null,
        dropped: rating is Map && rating['dropped'] == true,
        lastWatched: last, ratedAt: rating is Map ? dateOf(rating['at']) : null,
        rating: score is num ? score.toDouble() : null, now: profileDate,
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
    for (final key in knownTitles) {
      final entry = localByTitle[key];
      if (entry != null) {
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
    for (var i = 0; i < selected.length && current(); i += 2) {
      await Future.wait(selected.skip(i).take(2).map((key) async {
        final cached = localByTitle[key]?.media;
        final title = titles[key]!;
        final media = online ? await AnimeDiscovery.lookup(title) ?? cached : cached;
        if (!current() || media == null) return;
        final id = media['id'];
        if (id is! int) return;
        if (knownTitles.contains(key)) {
          knownIds.add(id);
          final aliases = AnimeDiscovery.titles(media).map(AnimeDiscovery.normalize);
          knownTitles.addAll(aliases);
          if (watchedTitles.contains(key)) {
            watchedIds.add(id);
            watchedTitles.addAll(aliases);
          }
        }
        final complete = TasteSignalService.seriesComplete(media, coverage[key] ?? []);
        if (complete) completed.add(id);
        addSeed(media, weightOf(key, complete: complete), liked.contains(key));
      }));
    }

    final pickedIds = picks.keys.map((id) => int.tryParse(id.toString())).whereType<int>().take(3).toSet();
    final likedIds = feedback.entries.toList().reversed.where((entry) =>
      entry.value is Map && (entry.value as Map)['action'] == 'similar')
      .map((entry) => int.tryParse(entry.key.toString())).whereType<int>().take(5).toSet();
    final extra = await AnimeDiscovery.publicAnimeByIds({...pickedIds, ...likedIds});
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
    final pool = await AnimeDiscovery.recommendationPool(representatives.take(5).map((e) => e.key),
        adultAllowed: adultAllowed);
    if (!current()) return empty();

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
    final sequelMedia = <int, Map>{for (final item in pool.media)
      if (sequelIds.contains(item['id'])) item['id'] as int: item};
    final missing = sequelIds.where((id) => !sequelMedia.containsKey(id)).take(8).toList();
    for (final item in await AnimeDiscovery.publicAnimeByIds(missing)) {
      sequelMedia[item['id'] as int] = item;
    }
    if (!current()) return empty();
    sequelMedia.removeWhere((_, item) => (!adultAllowed && item['isAdult'] != false) ||
      item['status'] == 'NOT_YET_RELEASED' || item['status'] == 'CANCELLED' ||
      AnimeDiscovery.titles(item).isEmpty ||
      AnimeDiscovery.titles(item).map(AnimeDiscovery.normalize).any(watchedTitles.contains));

    final localPool = local.where((entry) => !knownIds.contains(entry.media['id']) &&
        !AnimeDiscovery.titles(entry.media).map(AnimeDiscovery.normalize).any(knownTitles.contains))
      .take(25).map((entry) => entry.media).toList();
    final remote = [...pool.media.where((item) => pool.links.containsKey(item['id'])),
      ...pool.media.where((item) => !pool.links.containsKey(item['id']))];
    final ranked = RecommendationService.rank([
      ...remote.take(100 - localPool.length), ...localPool,
    ], seeds.values, community: pool.links, knownIds: {...knownIds, ...sequelIds},
      knownTitles: knownTitles, adultAllowed: adultAllowed, now: now,
      exposed: {for (final entry in exposure.entries)
        if (entry.key is int && dateOf(entry.value) != null)
          entry.key as int: dateOf(entry.value)!});
    final franchises = RecommendationService.franchises([
      ...ranked.map((item) => item.media), ...seeds.values.map((seed) => seed.media),
    ]);
    final personalized = RecommendationService.diversify(ranked,
      limit: 12, franchiseIds: franchises);
    Featured feature(RankedAnime entry) => _catalogFeature(entry.media,
        entry.reason ?? 'Para descubrir', match: entry.affinity == null
          ? null : (entry.affinity! * 100).round());

    final playable = online
        ? _verifyHomePlan(ranked, sequelMedia.values.toList(), localById,
            localByTitle, adultAllowed: adultAllowed, current: current,
            franchises: franchises, sessionKey: sessionKey, now: now, feature: feature)
        : Future.value(emptyPlayable);
    return (items: personalized.map(feature).toList(), playable: playable,
      localSources: {for (final entry in localByTitle.entries) entry.key: entry.value.source});
  }

  Future<_PlayablePlan> _verifyHomePlan(
      List<RankedAnime> ranked, List<Map> sequels,
      Map<int, LocalCatalogAnime> localById, Map<String, LocalCatalogAnime> localByTitle, {
      required bool adultAllowed, required bool Function() current,
      required Map<int, int> franchises, required String? sessionKey, required DateTime now,
      required Featured Function(RankedAnime) feature,
  }) async {
    final sources = HomeRecommendationSources.enabledAnimeSources(adultAllowed: adultAllowed);
    final destinations = <String, HomeAnimeSource>{};
    final ready = <int>{};
    final readySequels = <Featured>[];
    final timedOut = <String>{};
    final clock = Stopwatch()..start();

    Future<HomeAnimeSource?> verify(Map media) {
      final local = localById[media['id']] ?? AnimeDiscovery.titles(media)
          .map((title) => localByTitle[AnimeDiscovery.normalize(title)]).whereType<LocalCatalogAnime>().firstOrNull;
      return HomeRecommendationSources.verify(media, sources: sources,
          current: current, timedOut: timedOut, local: local?.source);
    }

    if (sources.isNotEmpty) {
      for (final entry in ranked.take(14)) {
        if (!current() || clock.elapsed >= const Duration(seconds: 14)) break;
        final source = await verify(entry.media);
        if (source == null) continue;
        final item = feature(entry);
        ready.add(entry.media['id'] as int);
        destinations[AnimeDiscovery.normalize(item.title)] = source;
        if (ready.length >= _count + 2) break;
      }
      for (final entry in sequels.take(4)) {
        if (!current() || clock.elapsed >= const Duration(seconds: 20)) break;
        final source = await verify(entry);
        if (source == null) continue;
        final item = _catalogFeature(entry, 'Siguiente temporada');
        destinations[AnimeDiscovery.normalize(item.title)] = source;
        readySequels.add(item);
      }
    }

    final hero = current() ? RecommendationService.diversify(ranked,
      eligible: ready, limit: _count, franchiseIds: franchises).map(feature).toList() : <Featured>[];
    if (sessionKey != null && hero.isNotEmpty) FeaturedSession.shared.remember(sessionKey, hero, now);
    return (hero: hero, sequels: readySequels, sources: destinations);
  }

  Future<_HomeCatalog> _loadCatalog() async {
    final catalog = await AnimeDiscovery.homeCatalog();
    return (
      recent: catalog.recent.map((item) => _catalogFeature(item, 'Estreno reciente')).toList(),
      trending: catalog.trending.map((item) => _catalogFeature(item, 'En tendencia')).toList(),
    );
  }

  Featured _catalogFeature(Map item, String reason, {int? match}) {
    final aliases = AnimeDiscovery.titles(item);
    final start = item['startDate'];
    final year = item['seasonYear'] as int? ?? (start is Map ? start['year'] as int? : null);
    final id = item['id'] as int;
    return Featured(
      title: aliases.first,
      overview: (item['description'] as String? ?? '').replaceAll(RegExp(r'<[^>]+>'), ''),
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

  Future<void> _openRecommended(String title) async {
    if (_resolving) return;
    _resolving = true;
    final generation = _generation;
    final matches = <({String package, String url})>{};
    var incomplete = false;
    final sources = HomeRecommendationSources.enabledAnimeSources(
      adultAllowed: JiruHubStorage.getSetting(SettingKey.enableNSFW) == true,
    ).values.toList();
    try {
      for (var i = 0; i < sources.length; i += 2) {
        await Future.wait(sources.skip(i).take(2).map((source) async {
          try {
            final results = await source.search(title, 1).timeout(const Duration(seconds: 8));
            for (final result in results) {
              if (AnimeDiscovery.normalize(result.title) == AnimeDiscovery.normalize(title)) {
                matches.add((package: source.extension.package, url: result.url));
              }
            }
          } catch (_) { incomplete = true; }
        }));
        if (!mounted || generation != _generation ||
            Get.find<MainController>().selectedTab.value != 0) return;
      }
      if (!mounted || generation != _generation ||
          Get.find<MainController>().selectedTab.value != 0 ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      if (matches.length == 1 && !incomplete) {
        final match = matches.single;
        router.push(Uri(path: '/detail', queryParameters: {
          'package': match.package, 'url': match.url,
        }).toString());
      } else {
        if (matches.isEmpty) {
          showPlatformSnackbar(context: context, title: 'Disponibilidad',
            content: incomplete ? 'No se pudieron verificar todas las fuentes.' :
              'No se encontró una coincidencia exacta. Puedes explorar las fuentes manualmente.',
            severity: fluent.InfoBarSeverity.warning);
        }
        _searchTitle(title);
      }
    } finally { _resolving = false; }
  }

  void _searchTitle(String title) {
    Get.find<MainController>().changeTab(1);
    router.go(Uri(path: '/search', queryParameters: {'q': title}).toString());
  }

  void _openSource(HomeAnimeSource source) {
    router.push(Uri(path: '/detail', queryParameters: {
      'package': source.package, 'url': source.url,
    }).toString());
  }

  void _selectHero(String key, Featured item) {
    FeaturedSession.shared.select(key, item);
    final previous = _previousHero;
    if (previous?.identity == item.identity) return;
    final id = previous?.recommendationId;
    if (id != null && !_openedHero && AnimeDiscovery.enabled) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final exposure = _settingMap(SettingKey.homeRecommendationHistory)
        ..removeWhere((_, value) => value is! int ||
            now - value >= const Duration(days: 1).inMilliseconds)
        ..remove(id);
      exposure[id] = now;
      while (exposure.length > 100) {
        exposure.remove(exposure.keys.first);
      }
      unawaited(JiruHubStorage.setSetting(SettingKey.homeRecommendationHistory, exposure));
    }
    _previousHero = item;
    _openedHero = false;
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
      await JiruHubStorage.settings.putAll({
        if (allow) ...{
          SettingKey.homeOnlineDiscovery: true,
          SettingKey.homeMetadata: true,
          SettingKey.homeYouTubePreview: true,
        },
        SettingKey.homeConsentAnswered: true,
      });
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
          'los reproduce. TMDB es opcional y consulta el título y año del destacado '
          'si lo activas y añades una credencial. Puedes cambiar estos permisos en Ajustes.',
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
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: JiruHubStorage.settings.listenable(keys: [SettingKey.homeConsentAnswered, SettingKey.homeOnlineDiscovery, SettingKey.homeMetadata, SettingKey.homeAutoplay, SettingKey.homeYouTubePreview, SettingKey.homePreviewSeconds, SettingKey.homePerformanceProfile, SettingKey.homeRotation, SettingKey.homeAnimations, SettingKey.homeRecommendationCount, SettingKey.homeRotationSeconds, SettingKey.homeFeedback, SettingKey.homeTastePicks, SettingKey.homePersonalRatings, SettingKey.enableNSFW, SettingKey.homePlaybackTaste, SettingKey.homeTmdbArtwork, SettingKey.tmdbKey, SettingKey.language]),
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
    final now = DateTime.now();
    final adultAllowed = box.get(SettingKey.enableNSFW) == true;
    final animeHistory = histories.where((item) => item.type == ExtensionType.bangumi);
    final animeFavorites = favorites[ExtensionType.bangumi] ?? <Favorite>[];
    final familiar = {
      ...animeHistory.map((item) => AnimeDiscovery.normalize(item.title)),
      ...animeFavorites.map((item) => AnimeDiscovery.normalize(item.title)),
    }..remove('');
    final picks = _settingMap(SettingKey.homeTastePicks);
    final ratings = _settingMap(SettingKey.homePersonalRatings);
    final watchDays = animeHistory.map((item) =>
      '${AnimeDiscovery.normalize(item.title)}:${item.date.toIso8601String().substring(0, 10)}')
        .toSet().toList()..sort();
    final completedGroups = [
      for (final entry in PlaybackTasteStore.read().entries)
        if (entry.value is Map && (entry.value as Map)['count'] is int &&
            TasteSignalService.groupComplete(entry.value as Map, (entry.value as Map)['count'] as int))
          entry.key.toString(),
    ]..sort();
    final sources = HomeRecommendationSources.enabledAnimeSources(adultAllowed: adultAllowed)
        .entries.map((entry) => '${entry.key}:${entry.value.extension.version}').toList()..sort();
    final profileKey = [
      online, adultAllowed, _count, now.year, now.month, now.day,
      familiar.toList()..sort(), animeFavorites.map((item) => item.title).toSet().toList()..sort(),
      watchDays, completedGroups, sources, _feedback, picks, ratings,
    ].join('|');
    if (_profileKey != profileKey) {
      _profileKey = profileKey;
      _previousHero = null;
      _openedHero = false;
      if (!online) FeaturedSession.shared.clear();
      _recommendation = _recommend(histories, adultAllowed: adultAllowed, now: now);
    }
    if (!online) {
      _catalog = null;
      _catalogAt = null;
    } else if (_catalogAt == null || now.difference(_catalogAt!) >= AnimeDiscovery.homeCatalogTtl) {
      _catalogAt = now;
      _catalog = _loadCatalog();
    }
    return LayoutBuilder(builder: (context, constraints) {
      final horizontalPadding = constraints.maxWidth < 1050 ? 20.0 : 34.0;
      return SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(horizontalPadding, 18, horizontalPadding, 30),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (showHomeConsent) _homeConsent(),
            FutureBuilder<_HomePlan>(
              key: ValueKey(profileKey),
              future: _recommendation,
              builder: (context, ranking) => FutureBuilder<_PlayablePlan>(
                future: ranking.data?.playable,
                builder: (context, verification) {
                  final plan = verification.connectionState == ConnectionState.done
                      ? verification.data : null;
                  if (plan != null && plan.hero.isNotEmpty) {
                    final initial = FeaturedSession.shared.indexFor(profileKey, plan.hero);
                    _previousHero ??= plan.hero[initial];
                    return FeaturedCarousel(
                      key: ObjectKey(plan.hero),
                      items: plan.hero,
                      tmdbArtwork: artwork,
                      initialIndex: initial,
                      onSelectionChanged: (item) => _selectHero(profileKey, item),
                      autoplay: autoplay,
                      youtubeAllowed: youtubeAllowed, previewSeconds: previewSeconds,
                      profile: performance,
                      rotation: rotation, interval: interval, animations: animations,
                      onFeedback: _recordFeedback,
                      onView: (title) {
                        _openedHero = true;
                        final source = plan.sources[AnimeDiscovery.normalize(title)];
                        if (source != null) _openSource(source);
                      },
                    );
                  }
                  return FeaturedHero(
                    profile: performance, animations: animations,
                    showPreviewActions: false,
                    item: const Featured(
                      title: 'サメeri', overview: 'Explora el catálogo de anime.',
                      meta: [], backdrop: '', reason: 'Inicio', match: null),
                    onView: () => _searchTitle(''),
                  );
                },
              ),
            ),
            if (online)
              Align(alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    FeaturedSession.shared.clear();
                    _previousHero = null;
                    _openedHero = false;
                    _recommendation = _recommend(histories, adultAllowed: adultAllowed, now: DateTime.now());
                  }),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Renovar recomendaciones'),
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
            ContinueWatching(histories: histories, onRate: _rateHistory),
            FutureBuilder<_HomePlan>(
                key: ValueKey(profileKey),
                future: _recommendation,
                builder: (context, snapshot) {
                  final plan = snapshot.connectionState == ConnectionState.done ? snapshot.data : null;
                  if (plan == null) return const SizedBox.shrink();
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    FutureBuilder<_PlayablePlan>(
                      future: plan.playable,
                      builder: (context, verification) {
                        final playable = verification.data;
                        if (playable == null) return const SizedBox.shrink();
                        return AnimeCatalogRail(
                          title: 'Siguiente temporada',
                          subtitle: 'Continúa las series que terminaste',
                          items: playable.sequels,
                          onOpen: (title) {
                            final source = playable.sources[AnimeDiscovery.normalize(title)];
                            if (source != null) _openSource(source);
                          },
                        );
                      },
                    ),
                    AnimeCatalogRail(
                      title: 'Para ti',
                      subtitle: 'Recomendaciones para descubrir',
                      items: plan.items,
                      onOpen: (title) {
                        final local = plan.localSources[AnimeDiscovery.normalize(title)];
                        if (local != null) {
                          _openSource(local);
                        } else {
                          _openRecommended(title);
                        }
                      },
                    ),
                  ]);
                },
              ),
            if (online)
              FutureBuilder<_HomeCatalog>(
                future: _catalog,
                builder: (context, snapshot) {
                  final catalog = snapshot.data;
                  if (catalog == null || catalog.recent.isEmpty && catalog.trending.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        snapshot.connectionState == ConnectionState.waiting
                            ? 'Cargando catálogo…' : 'El catálogo de AniList no está disponible ahora.',
                        style: const TextStyle(color: Colors.white70),
                      ),
                    );
                  }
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
            const SizedBox(height: 22),
            MyLibrary(favorites: favorites.values.expand((v) => v).toList()),
          ]),
        ),
      );
    });
  }),
  );
}
