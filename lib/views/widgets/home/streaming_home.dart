import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/dialogs/add_url_source_dialog.dart';
import 'package:jiruhub/services/app_resources.dart';
import 'dart:async';

import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/home_recommendation_service.dart';
import 'package:jiruhub/data/services/featured_session.dart';
import 'package:jiruhub/data/services/home_catalog_presentation.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/data/services/home_recommendation_sources.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/taste_signal_service.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/home_media_preferences.dart';
import 'package:jiruhub/views/widgets/home/featured_carousel.dart';
import 'package:jiruhub/views/widgets/home/catalog_welcome.dart';
import 'package:jiruhub/views/widgets/home/my_library.dart';
import 'package:jiruhub/views/widgets/home/featured_feedback_controls.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:jiruhub/data/services/recommendation_diagnostics.dart';
import 'package:jiruhub/data/services/recommendation_feedback.dart';
import 'package:jiruhub/data/services/recommendation_interaction_store.dart';
import 'package:jiruhub/data/services/recommendation_presentation_cache.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/controllers/home_catalog_controller.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart';
import 'package:jiruhub/views/widgets/home/home_recent.dart';
import 'package:jiruhub/views/widgets/home/home_scroll_cache.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';
import 'package:jiruhub/views/widgets/home/announcement_list_button.dart';
import 'package:jiruhub/views/widgets/home/home_catalog_details.dart';

typedef _HomeCatalog = ({List<Featured> recent, List<Featured> trending, List<Featured> announced});

List<Featured> retainedRecommendations(Iterable<Featured> items,
    Iterable<Featured> hero, bool Function(Featured) visible) {
  final kept = items.where(visible).toList(growable: false);
  return kept.isNotEmpty ? kept : hero.where(visible).toList(growable: false);
}

class StreamingHome extends StatefulWidget {
  const StreamingHome({super.key});

  @override
  State<StreamingHome> createState() => _StreamingHomeState();
}

class _StreamingHomeState extends State<StreamingHome> with WidgetsBindingObserver {
  final _home = Get.find<HomePageController>();
  bool _savingHomeConsent = false;
  int _openGeneration = 0;
  bool _openDialog = false;
  HomeRecommendationPlan? _warmPlan;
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
        !identical(_featuredCatalogData?.announced, data.announced) ||
        _featuredCatalogLanguage != language) {
      _featuredCatalogData = data;
      _featuredCatalogLanguage = language;
      _featuredCatalog = (
        recent: data.recent.map((item) => _catalogFeature(item, 'Estreno reciente',
          publishedEpisodes: AnimeDiscovery.publishedEpisodes(item))).toList(),
        trending: data.trending.map((item) => _catalogFeature(item, 'En tendencia')).toList(),
        announced: data.announced.map((item) => _catalogFeature(item, 'Anunciado')).toList(),
      );
    }
    return _featuredCatalog!;
  }
  String? _profileKey;
  String? _presentationKey;
  String? _persistentProfileKey;
  int _generation = 0;
  int _recommendationRotation = 0;
  bool _loadingRecommendations = false;
  bool? _planOnline, _planAdultAllowed;
  Timer? _profileTimer;
  bool _routeVisible = false, _visible = false, _profileDirty = true;
  bool _foreground = appVisible(WidgetsBinding.instance.lifecycleState);
  DateTime? _profileDate;
  late final Listenable _recommendationSettings;
  final _workers = <Worker>[];
  Map<dynamic, dynamic> _settingMap(String key) {
    final data = JiruHubStorage.getSetting(key);
    return data is Map ? Map.of(data) : {};
  }

  Map<dynamic, dynamic> _feedback = {};
  int _profileReadGeneration = 0;
  int get _count {
    final value = JiruHubStorage.getSetting(SettingKey.homeRecommendationCount);
    return [3,6,8].contains(value) ? value as int : 6;
  }
  bool _showInCatalog(Featured item) {
    return !RecommendationFeedback.isHidden(_feedback, item, DateTime.now());
  }

  Future<void> _recordFeedback(Featured item, String action) async {
    if (!AnimeDiscovery.enabled) return;
    final permissionEpoch = AnimeDiscovery.recommendationPermissionEpoch;
    await JiruHubStorage.homeActivity?.updateMap(HomeActivityStore.feedbackKey, (feedback) {
      RecommendationFeedback.replace(feedback, item, action, DateTime.now());
    }, allowed: () => AnimeDiscovery.enabled &&
      permissionEpoch == AnimeDiscovery.recommendationPermissionEpoch);
    if (permissionEpoch == AnimeDiscovery.recommendationPermissionEpoch) _recordInteraction(item, action);
  }

  void _recordInteraction(Featured item, String action) {
    unawaited(RecommendationInteractionStore.record(item, action).catchError((Object error) {
      logger.warning('[Home] Local interaction write failed: ${error.runtimeType}');
    }));
  }

  Future<HomeRecommendationPlan> _recommend(List<History> histories, {
    required bool adultAllowed, required DateTime now,
    required int generation, required Map<dynamic, dynamic> playbackRows,
    bool refresh = false, Set<int> previousHero = const {},
  }) {
    final online = AnimeDiscovery.enabled;
    final permissionEpoch = AnimeDiscovery.recommendationPermissionEpoch;
    final sessionKey = _presentationKey;
    final persistentKey = _persistentProfileKey;
    bool current() => mounted && online == AnimeDiscovery.enabled &&
        permissionEpoch == AnimeDiscovery.recommendationPermissionEpoch &&
        generation == _generation &&
        (JiruHubStorage.getSetting(SettingKey.enableNSFW) == true) == adultAllowed;
    return HomeRecommendationService(featureBuilder: _catalogFeature).recommend(
      histories, adultAllowed: adultAllowed, now: now, isCurrent: current,
      playbackRows: playbackRows, feedback: Map.of(_feedback),
      rawRatings: _settingMap(SettingKey.homePersonalRatings),
      picks: _settingMap(SettingKey.homeTastePicks), count: _count,
      refresh: refresh, rotation: _recommendationRotation, previousHero: previousHero,
      onHeroReady: (hero, sources) {
        if (!current() || hero.isEmpty) return;
        setState(() {
          _hero = hero;
          _heroSources
            ..clear()
            ..addAll(sources);
        });
        if (sessionKey != null) FeaturedSession.shared.remember(sessionKey, hero, now);
      },
      onSourceResolved: (identity, source) {
        if (current()) _heroSources[identity] = source;
      },
    ).timeout(const Duration(seconds: 30)).then((plan) {
      if (!current()) return plan;
      if (plan.items.isEmpty && _warmPlan != null) {
        return (
          items: _warmPlan!.items, sequels: plan.sequels,
          localSources: {..._warmPlan!.localSources, ...plan.localSources}, notice: plan.notice,
        );
      }
      if (online && persistentKey != null && plan.items.isNotEmpty) {
        unawaited(RecommendationPresentationCache.write(persistentKey,
          (hero: List.of(_hero), items: plan.items), now, current: current)
          .catchError((Object error) {
            logger.warning('[Home] Presentation cache write failed: ${error.runtimeType}');
          }));
      }
      return plan;
    });
  }

  Featured _catalogFeature(Map<dynamic, dynamic> item, String reason, {int? match, int? publishedEpisodes}) {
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
        if (publishedEpisodes == 1)
          'home.one-episode-published'.i18n
        else if (publishedEpisodes != null)
          '$publishedEpisodes ${'home.episodes-published'.i18n}'
        else if (item['episodes'] is int) '${item['episodes']} ${'video.episodes'.i18n.toLowerCase()}',
      ],
      backdrop: item['bannerImage'] as String? ?? '',
      cover: (item['coverImage'] as Map?)?['large'] as String?,
      coverHeaders: item['_sourceCoverHeaders'] is Map<String, String>
          ? item['_sourceCoverHeaders'] as Map<String, String> : null,
      reason: reason,
      match: match,
      anilistId: id > 0 ? id : null,
      recommendationId: id,
      adult: item['isAdult'] == true,
      episodeCount: HomeAnimeIdentity.positiveId(item['episodes']),
      genres: (item['genres'] as List?)?.whereType<String>().toList() ?? const [],
      malId: item['idMal'] as int?,
      artworkYear: year,
      artworkFormat: item['format'] as String?,
      artworkAliases: aliases,
      trailerAniListId: id > 0 ? id : null,
      trailerHasPrequel: AnimeDiscovery.hasAnimePrequel(item),
      youtubeId: AnimeDiscovery.trailer(item),
      streamingLinks: HomeCatalogPresentation.streamingLinks(item),
    );
  }

  Map<String, ExtensionService> _recommendationSources() =>
      HomeRecommendationSources.enabledAnimeSources(
        adultAllowed: JiruHubStorage.getSetting(SettingKey.enableNSFW) == true,
      );

  Future<HomeAnimeSource?> _findFeaturedSource(
    Featured item, bool Function() current, {
    HomeAnimeSource? local,
  }) async {
    if (!current()) return null;
    final sources = _recommendationSources();
    if (sources.isEmpty) return null;
    final known = local ?? _heroSources[item.identity];
    if (known != null &&
        HomeRecommendationSources.selectableSource(known.package, sources, releaseId: item.anilistId) != null) {
      return known;
    }
    if (item.anilistId == null) {
      return HomeRecommendationSources.resolveTitle([item.title, ...item.artworkAliases],
        sources: sources, current: current);
    }
    final cachedMedia = AnimeDiscovery.cachedCatalogMedia
        .where((media) => media['id'] == item.anilistId).firstOrNull;
    return HomeRecommendationSources.verify({
      ...?cachedMedia,
      'id': item.anilistId,
      'title': {'romaji': item.artworkAliases.firstOrNull ?? item.title},
      'synonyms': [item.title, ...item.artworkAliases],
      'seasonYear': item.artworkYear,
      'episodes': item.episodeCount,
    }, sources: sources, current: current, budget: const Duration(seconds: 8),
      rememberIdentity: AnimeDiscovery.enabled);
  }

  Future<void> _openCatalogTitle(Featured item, {
    Map<dynamic, dynamic>? announcement, HomeAnimeSource? local,
  }) async {
    if (_openDialog) return;
    final announced = announcement != null;
    if (!announced) _recordInteraction(item, 'open');
    final attempt = ++_openGeneration;
    final permission = AnimeDiscovery.recommendationPermissionEpoch;
    bool current() => mounted && _foreground && attempt == _openGeneration &&
        permission == AnimeDiscovery.recommendationPermissionEpoch &&
        Get.find<MainController>().selectedTab.value == 0;
    // Present the selected work before any network request. Opening our
    // own modal temporarily hides Home, but must not cancel its lookup.
    _openDialog = true;
    HomeAnimeSource? source;
    try {
      source = await showDialog<HomeAnimeSource>(context: context, builder: (_) =>
        HomeCatalogDetails(item: item, announcement: announcement,
          dynamicLighting: HomePerformanceProfile.parse(
            JiruHubStorage.getSetting(SettingKey.homePerformanceProfile),
          ) != HomePerformanceProfile.economy,
          findSource: announced ? null :
            (active) => _findFeaturedSource(item, () => active() && current(), local: local),
          onSearch: announced ? null : () {
            if (current()) _searchTitle(item.title, animeOnly: true, animeId: item.anilistId);
          },
          addSource: !announced && _recommendationSources().isEmpty
              ? (context) => showAddUrlSourceDialog(context: context) : null));
    } finally {
      _openDialog = false;
    }
    if (mounted && source != null && current() && (ModalRoute.of(context)?.isCurrent ?? true)) {
      if (!_openSource(source, item: item)) {
        showPlatformSnackbar(context: context, content: 'detail.catalog-unavailable'.i18n);
      }
    }
  }

  void _searchTitle(String title, {bool animeOnly = false, int? animeId}) {
    ++_openGeneration;
    Get.find<MainController>().changeTab(1);
    router.go(DiscoverNavigation.searchLocation(title,
      type: animeOnly ? ExtensionType.bangumi : null, mediaId: animeId));
  }

  bool _openSource(HomeAnimeSource source, {required Featured item}) {
    final runtime = HomeRecommendationSources.selectableSource(
      source.package, _recommendationSources(), releaseId: item.anilistId,
    );
    if (runtime == null) return false;
    ++_openGeneration;
    final id = item.anilistId;
    final hint = runtime.extension.nsfw
        ? null
        : HomeRecommendationSources.navigationHint(
            runtime,
            source.url,
            releaseId: id,
          ) ??
          (id != null && id > 0
              ? SearchCatalogHint.lookup(
                  source: runtime.extension,
                  url: source.url,
                  title: item.title,
                  releaseId: id,
                )
              : null);
    unawaited(DetailPage.open(context, package: source.package, url: source.url, hint: hint));
    return true;
  }

  void _skipHero(Featured item) {
    final id = item.recommendationId;
    if (id == null || _openedHero == item.identity || !AnimeDiscovery.enabled) return;
    _recordInteraction(item, 'skip');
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
    RecommendationFeedback.rate(updated, history.title, choice, DateTime.now());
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
          'AniList proporciona el catálogo y sugerencias a partir de hasta cinco títulos representativos, '
          'que cambian al renovar. Para identificar tu perfil, podemos consultar hasta veinte nombres '
          'de tu historial y biblioteca, metadatos de sus IDs conocidos y hasta tres géneros o etiquetas derivados de tus gustos. '
          'Tus notas, progreso y contadores de clics se quedan en este dispositivo. Jikan ayuda a buscar avances y YouTube '
          'los reproduce. Con una credencial válida de TMDB, el destacado consulta imágenes, logotipos y la sinopsis en español por título y año. '
          'Al pulsar Activar, permites el catálogo, los metadatos, YouTube y las imágenes de TMDB. '
          'Por defecto, los avances de Inicio y las fichas se reproducen automáticamente con sonido. '
          'Puedes cambiar estas preferencias en Ajustes → General → Avances y sonido. El perfil Económico desactiva los avances integrados. '
          'Si eliges «Ahora no», se conservan tus preferencias actuales.',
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
    WidgetsBinding.instance.addObserver(this);
    _catalog.setVisible(false);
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
    _scheduleProfile();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _updateVisibility();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = appVisible(state);
    _updateVisibility();
  }

  void _updateVisibility() {
    final visible = _routeVisible && _foreground;
    if (_visible == visible) return;
    _visible = visible;
    _catalog.setVisible(visible);
    if (!visible) {
      if (!_openDialog) ++_openGeneration;
      ++_profileReadGeneration;
      _profileTimer?.cancel();
    } else if (_profileDirty || !DateUtils.isSameDay(_profileDate, DateTime.now())) {
      _scheduleProfile();
    }
  }

  // Coalesce bursts (Hive writes, history reloads and extension installs).
  // The callback runs outside build and is disposed with this widget.
  void _scheduleProfile() {
    ++_profileReadGeneration;
    _profileTimer?.cancel();
    _profileDirty = true;
    if (!_visible) {
      if (!AnimeDiscovery.enabled) _catalog.setEnabled(false);
      return;
    }
    _profileTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted && _visible) unawaited(_syncProfile());
    });
  }

  Future<void> _syncProfile({bool refresh = false}) async {
    if (!mounted) return;
    final readGeneration = ++_profileReadGeneration;
    final online = AnimeDiscovery.enabled;
    final permissionEpoch = AnimeDiscovery.recommendationPermissionEpoch;
    // Disable immediately; enable only once hidden-title feedback is loaded.
    if (!online) _catalog.setEnabled(false);
    Map<dynamic, dynamic> feedback;
    Map<dynamic, dynamic> playbackRows;
    try {
      feedback = await JiruHubStorage.homeActivity?.readMap(HomeActivityStore.feedbackKey) ?? {};
      if (!mounted || readGeneration != _profileReadGeneration ||
          online != AnimeDiscovery.enabled ||
          permissionEpoch != AnimeDiscovery.recommendationPermissionEpoch) return;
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
        online != AnimeDiscovery.enabled ||
          permissionEpoch != AnimeDiscovery.recommendationPermissionEpoch) return;
    _feedback = feedback;
    _catalog.setEnabled(online);
    final histories = _home.resents.toList();
    final now = DateTime.now();
    _profileDate = now;
    _profileDirty = false;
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
    final activityGroups = <String, List<Map<dynamic, dynamic>>>{};
    for (final row in playbackRows.values.whereType<Map<dynamic, dynamic>>()) {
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
    final savedRotation = JiruHubStorage.settings.get(RecommendationPresentationCache.rotationKey);
    _recommendationRotation = online && savedRotation is int && savedRotation >= 0
        ? savedRotation : 0;
    if (refresh && online) {
      _recommendationRotation = (_recommendationRotation + 1) % 1000000;
      try {
        await JiruHubStorage.settings.put(RecommendationPresentationCache.rotationKey,
          _recommendationRotation);
      } catch (error) {
        logger.warning('[Home] Rotation persistence failed: ${error.runtimeType}');
      }
      if (!mounted || readGeneration != _profileReadGeneration ||
          online != AnimeDiscovery.enabled ||
          permissionEpoch != AnimeDiscovery.recommendationPermissionEpoch) return;
    }
    final language = JiruHubStorage.getSetting(SettingKey.language);
    final persistentProfileKey = [
      'recommendations-v2', _recommendationRotation,
      online, adultAllowed, _count,
      familiar.toList()..sort(), animeFavorites.map((item) => item.title).toSet().toList()..sort(),
      watchDays, activityBuckets, completedGroups, sources,
      language, _feedback, picks, ratings,
    ].join('|');
    // Votes and playback activity change the ranking, not the identity of
    // the carousel. Never reuse it across incompatible display settings.
    final presentationKey = [
      online, permissionEpoch, adultAllowed, language, sources,
      RecommendationPresentationCache.epoch,
    ].join('|');
    final profileKey = '$persistentProfileKey|day:${now.year}-${now.month}-${now.day}'
      '|runtime:${ExtensionUtils.runtimeChanges.value}|permission:$permissionEpoch'
      '|reset:${RecommendationPresentationCache.epoch}';
    if (!refresh && _profileKey == profileKey) return;
    final previousHero = refresh
        ? _hero.map((item) => item.recommendationId).whereType<int>().toSet()
        : const <int>{};
    if (!online || refresh) FeaturedSession.shared.clear();
    if (refresh && online) unawaited(_catalog.refresh());
    final generation = ++_generation;
    if (!_openDialog) ++_openGeneration;
    final compatible = _presentationKey == presentationKey;
    final cached = online && !refresh && (!compatible || _hero.isEmpty)
        ? RecommendationPresentationCache.read(persistentProfileKey, now) : null;
    final previous = compatible && _hero.isNotEmpty
        ? _hero
        : FeaturedSession.shared.restore(presentationKey, now) ?? cached?.hero ?? const <Featured>[];
    final previousItems = (compatible ? _warmPlan?.items : null) ?? cached?.items ?? const <Featured>[];
    // A hide or snooze takes effect even if the replacement request fails.
    bool visible(Featured item) => !RecommendationFeedback.isHidden(feedback, item, now);
    final retainedItems = retainedRecommendations(previousItems, previous, visible);
    final retainedHero = previous.where(visible).take(_count).toList(growable: false);
    setState(() {
      _profileKey = profileKey;
      _presentationKey = presentationKey;
      _persistentProfileKey = persistentProfileKey;
      _planOnline = online;
      _planAdultAllowed = adultAllowed;
      _hero = retainedHero.isNotEmpty
          ? retainedHero
          : retainedItems.take(_count).toList(growable: false);
      final prior = compatible ? _warmPlan : null;
      _warmPlan = retainedItems.isEmpty && prior == null ? null : (
        items: retainedItems,
        sequels: prior?.sequels ?? Future.value(const <VerifiedHomeFeature>[]),
        localSources: prior?.localSources ?? const <String, HomeAnimeSource>{},
        notice: null,
      );
      if (!compatible) _heroSources.clear();
      _heroSources.removeWhere((id, _) => !_hero.any((item) => item.identity == id));
      if (!_hero.any((item) => item.identity == _openedHero)) _openedHero = null;
      _loadingRecommendations = true;
    });
    HomeRecommendationPlan plan;
    try {
      plan = await _recommend(histories, adultAllowed: adultAllowed,
          now: now, generation: generation, playbackRows: playbackRows,
          refresh: refresh, previousHero: previousHero);
    } catch (error, stack) {
      if (!mounted || generation != _generation) return;
      logger.warning('[Home] Recommendation plan failed: ${error.runtimeType}', null, stack);
      // Invalidate late callbacks from a timed-out ranking operation.
      ++_generation;
      plan = (
        items: _warmPlan?.items ?? const <Featured>[],
        sequels: _warmPlan?.sequels ?? Future.value(const <VerifiedHomeFeature>[]),
        localSources: _warmPlan?.localSources ?? const <String, HomeAnimeSource>{},
        notice: 'No se pudieron cargar las recomendaciones. Inténtalo de nuevo.',
      );
      setState(() {
        _warmPlan = plan;
        _loadingRecommendations = false;
      });
      return;
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _warmPlan = plan;
      _loadingRecommendations = false;
    });
  }

  void _renewRecommendations() {
    _profileTimer?.cancel();
    unawaited(_syncProfile(refresh: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    SettingKey.homePreviewSeconds, SettingKey.homeFullPreview, SettingKey.homePerformanceProfile,
    SettingKey.homeRotation, SettingKey.homeAnimations, SettingKey.homeRotationSeconds,
    SettingKey.homeTastePicks, SettingKey.enableNSFW, SettingKey.homeTmdbArtwork,
    SettingKey.tmdbKey, SettingKey.language,
  ]);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _viewSettings,
    builder: (context, box, _) => Obx(() {
    final online = AnimeDiscovery.enabled;
    final artwork = box.get(SettingKey.homeTmdbArtwork) == true && (JiruHubStorage.getSetting(SettingKey.tmdbKey) as String? ?? '').isNotEmpty;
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
    final presentationKey = _presentationKey ?? 'home-loading';
    final waitingForHero = online && visibleHero.isEmpty && (!activePlan || _loadingRecommendations);
    final familiar = {
      ...histories.where((item) => item.type == ExtensionType.bangumi)
          .map((item) => AnimeDiscovery.normalize(item.title)),
      ...(favorites[ExtensionType.bangumi] ?? <Favorite>[])
          .map((item) => AnimeDiscovery.normalize(item.title)),
    }..remove('');
    final picks = _settingMap(SettingKey.homeTastePicks);
    final continueWatching = histories.any((h) => h.type == ExtensionType.bangumi)
        ? ContinueWatching(key: const ValueKey('home-continue-watching'), histories: histories, onRate: _rateHistory)
        : null;
    final hasSources = ExtensionUtils.runtimes.values.any(
      (source) => adultAllowed || !source.extension.nsfw,
    );
    final saved = visibleHero.isEmpty && !online
        ? favorites.values.expand((items) => items).where((item) {
            final source = ExtensionUtils.runtimes[item.package];
            return source != null && (adultAllowed || !source.extension.nsfw);
          }).toList(growable: false)
        : const <Favorite>[];
    final content = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (showHomeConsent && visibleHero.isEmpty) _homeConsent(),
      if (visibleHero.isNotEmpty)
        FeaturedCarousel(
          key: ValueKey(presentationKey),
          items: visibleHero,
          tmdbArtwork: artwork,
          initialIndex: FeaturedSession.shared.indexFor(presentationKey, visibleHero),
          onManualSkip: _skipHero,
          onSelectionChanged: (item) {
            _openedHero = null;
            FeaturedSession.shared.select(presentationKey, item);
          },
          autoplay: autoplay,
          youtubeAllowed: youtubeAllowed, previewSeconds: previewSeconds,
          fullPreview: box.get(SettingKey.homeFullPreview) == true,
          profile: performance,
          rotation: rotation, interval: interval, animations: animations,
          onFeedback: _recordFeedback,
          onRefresh: online ? _renewRecommendations : null,
          refreshing: _loadingRecommendations,
          onView: (item) {
            _openedHero = item.identity;
            unawaited(_openCatalogTitle(item));
          },
        )
      else if (waitingForHero)
        LayoutBuilder(builder: (context, constraints) {
          final height = featuredHeroHeight(
            constraints.maxWidth,
            MediaQuery.sizeOf(context).height,
            MediaQuery.textScalerOf(context).scale(16) / 16,
          );
          return Container(
            height: height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const CircularProgressIndicator(semanticsLabel: 'Cargando recomendaciones'),
          );
        })
      else
        CatalogWelcome(
          hasSources: hasSources,
          onExplore: () {
            if (hasSources) {
              _searchTitle('');
            } else {
              Get.find<MainController>().changeTab(2);
              router.go('/extension');
            }
          },
        ),
      if (online && visibleHero.isEmpty && !waitingForHero)
        Align(alignment: Alignment.center,
          child: FeaturedFeedbackControls(
            onRefresh: _renewRecommendations,
            refreshing: _loadingRecommendations,
          )),
      if (continueWatching != null) ...[
        const SizedBox(height: 24),
        continueWatching,
      ],
      if (showHomeConsent && visibleHero.isNotEmpty) _homeConsent(),
      if (!online && !showHomeConsent)
        Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
          Expanded(child: Text('home.offline-note'.i18n, style: const TextStyle(color: Colors.white70))),
          TextButton(onPressed: () {
            Get.find<MainController>().changeTab(4);
            router.go('/settings');
          }, child: Text('home.privacy-link'.i18n)),
        ])),
      const SizedBox(height: 23),
      if (saved.isNotEmpty) ...[
        MyLibrary(favorites: saved),
        const SizedBox(height: 24),
      ],
      if (kDebugMode)
        ValueListenableBuilder(
          valueListenable: RecommendationDiagnostics.current,
          builder: (context, data, _) => data == null ? const SizedBox.shrink() :
            Text('${data.recognizedTitles} de ${data.totalTitles} títulos reconocidos',
              style: Theme.of(context).textTheme.bodySmall),
        ),
      Builder(
          builder: (context) {
            final ready = _warmPlan;
            if (!activePlan || ready == null) return const SizedBox.shrink();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (ready.notice != null && (online || ready.items.isNotEmpty))
                Padding(padding: const EdgeInsets.only(top: 16), child: Row(children: [
                  Expanded(child: Text(ready.notice!)),
                  TextButton(onPressed: _loadingRecommendations ? null : _renewRecommendations,
                    child: const Text('Reintentar')),
                ])),
              HomeSequelRail(
                key: ValueKey(presentationKey),
                sequels: ready.sequels,
                visible: _showInCatalog,
                onOpen: (entry) => _openCatalogTitle(entry.item, local: entry.source),
              ),
              AnimeCatalogRail(
                title: 'Para ti',
                subtitle: 'Recomendaciones para descubrir',
                items: ready.items,
                onOpen: (item) {
                  final local = [item.title, ...item.artworkAliases]
                      .map((title) => ready.localSources[AnimeDiscovery.normalize(title)])
                      .whereType<HomeAnimeSource>().firstOrNull;
                  _openCatalogTitle(item, local: item.anilistId == null ? local : null);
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
            if (data == null || data.recent.isEmpty && data.trending.isEmpty && data.announced.isEmpty) {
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
                  title: 'home.recent-releases'.i18n,
                  subtitle: 'home.recent-releases-hint'.i18n,
                  items: catalog.recent.where(_showInCatalog).toList(),
                  onOpen: _openCatalogTitle,
                ),
                AnimeCatalogRail(
                  title: 'home.announced-anime'.i18n,
                  subtitle: 'home.announced-anime-hint'.i18n,
                  items: catalog.announced.where(_showInCatalog).toList(),
                  headerAction: AnnouncementListButton(
                    catalog: data, loading: _catalog.loading,
                    onOpen: (row) => _openCatalogTitle(
                      _catalogFeature(row, 'Anunciado'), announcement: row),
                  ),
                  onOpen: (item) => _openCatalogTitle(item, announcement:
                    data.announced.firstWhere((row) => row['id'] == item.anilistId)),
                ),
                AnimeCatalogRail(
                  title: 'En tendencia',
                  subtitle: 'Anime en emisión con más actividad en AniList',
                  items: catalog.trending.where(_showInCatalog).toList(),
                  onOpen: _openCatalogTitle,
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
    return HomeScrollCache(child: _HomeViewport(child: content));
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


/// Retain the last verified cards during a ranking refresh. Changing the
/// presentation key discards both their artwork and their source links.
class HomeSequelRail extends StatelessWidget {
  const HomeSequelRail({super.key, required this.sequels, required this.visible,
    required this.onOpen});

  final Future<List<VerifiedHomeFeature>> sequels;
  final bool Function(Featured) visible;
  final ValueChanged<VerifiedHomeFeature> onOpen;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<VerifiedHomeFeature>>(
    future: sequels,
    builder: (context, verification) {
      final entries = verification.data ?? const <VerifiedHomeFeature>[];
      return AnimeCatalogRail(
        title: 'Siguiente temporada',
        subtitle: 'Continúa las series que terminaste',
        items: [for (final entry in entries) if (visible(entry.item)) entry.item],
        onOpen: (item) => onOpen(entries.firstWhere((e) => e.item == item)),
      );
    },
  );
}
