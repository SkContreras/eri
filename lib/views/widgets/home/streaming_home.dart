import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/data/services/featured_session.dart';
import 'package:jiruhub/models/user_taste_profile.dart';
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
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart';
import 'package:jiruhub/views/widgets/home/my_library.dart';
import 'package:jiruhub/views/widgets/home/home_recent.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';

typedef _HomeCatalog = ({List<Featured> recent, List<Featured> trending});

class StreamingHome extends StatefulWidget {
  const StreamingHome({super.key});

  @override
  State<StreamingHome> createState() => _StreamingHomeState();
}

class _StreamingHomeState extends State<StreamingHome> {
  final _home = Get.find<HomePageController>();
  final _features = <String, Future<Featured>>{};
  bool _saving = false;
  bool _savingHomeConsent = false;
  bool _resolving = false;
  Future<List<Featured>>? _recommendation;
  Future<_HomeCatalog>? _catalog;
  DateTime? _catalogAt;
  String? _profileKey;
  int _generation = 0;
  Map<String, int> _weights = {};
  Map<String,List<Map>> _playbackGroups = {};
  Map<int,double> get _imdbRatings {
    final data = JiruHubStorage.getSetting(SettingKey.homeImdbRatings);
    if (data is! Map) return {};
    return {for (final e in data.entries) if (e.key is int && e.value is num && (e.value as num).isFinite && (e.value as num) >= 1 && (e.value as num) <= 10) e.key as int: (e.value as num).toDouble()};
  }
  Map get _feedback {
    final value = JiruHubStorage.getSetting(SettingKey.homeFeedback);
    return value is Map ? Map.of(value) : {};
  }
  int get _count {
    final value = JiruHubStorage.getSetting(SettingKey.homeRecommendationCount);
    return [3,6,8].contains(value) ? value as int : 6;
  }
  Future<void> _recordFeedback(Featured item, String action) async {
    if (!AnimeDiscovery.enabled || item.anilistId == null) return;
    final feedback = _feedback;
    final id = item.anilistId.toString();
    feedback.remove(id);
    feedback[id] = {'action': action, 'at': DateTime.now().millisecondsSinceEpoch, 'genres': item.genres};
    while (feedback.length > 200) { feedback.remove(feedback.keys.first); }
    await JiruHubStorage.setSetting(SettingKey.homeFeedback, feedback);

  }

  Future<List<Featured>> _recommend(List<String> titles) async {
    final sessionKey = _profileKey;
    final generation = ++_generation;
    if (titles.isEmpty || !AnimeDiscovery.enabled) return [];
    final profile = UserTasteProfile();
    final taste = profile.genres;
    final weights = Map<String,int>.of(_weights);
    final evidence = Map<String,List<Map>>.of(_playbackGroups);
    final seen = titles.map(AnimeDiscovery.normalize).toSet();
    final ids = <int>{};
    final selected = titles.take(8).toList();
    for (var i = 0; i < selected.length; i += 2) {
      if (!AnimeDiscovery.enabled || generation != _generation) return [];
      final batch = selected.skip(i).take(2).toList();
      final matches = await Future.wait(
        batch.map(AnimeDiscovery.lookup));
      for (var j = 0; j < matches.length; j++) {
        final m = matches[j];
        if (m == null) continue;
        final id = m['id'];
        if (id is int && !ids.add(id)) continue;
        seen.addAll(AnimeDiscovery.titles(m).map(AnimeDiscovery.normalize));
        final key = AnimeDiscovery.normalize(batch[j]);
        final groups = evidence[key] ?? <Map>[];
        final activity = TasteSignalService.activity(groups, DateTime.now());
        final completion = TasteSignalService.seriesComplete(m, groups)
          ? TasteSignalService.recency(5, activity.last ?? DateTime.now(), DateTime.now()) : 0;
        profile.add(m, (weights[key] ?? 1) + completion);
      }
    }
    final feedback = _feedback;
    final now = DateTime.now().millisecondsSinceEpoch;
    final hidden = <int>{};
    for (final entry in feedback.entries) {
      final id = int.tryParse(entry.key.toString());
      final value = entry.value;
      if (id == null || value is! Map) continue;
      final action = value['action'];
      final at = value['at'];
      if (action == 'hide' || (action == 'later' && at is int && now - at < const Duration(days: 7).inMilliseconds)) hidden.add(id);
      if ((action == 'similar' || action == 'hide') && value['genres'] is List) {
        for (final genre in (value['genres'] as List).whereType<String>()) {
          final date = at is int ? DateTime.fromMillisecondsSinceEpoch(at) : DateTime.now();
          taste[genre] = (taste[genre] ?? 0) + TasteSignalService.recency(action == 'hide' ? -5 : 2, date, DateTime.now());
        }
      }
    }
    taste.removeWhere((_, weight) => weight <= 0);
    if (taste.isEmpty || !AnimeDiscovery.enabled || generation != _generation) return [];
    final candidates = await AnimeDiscovery.candidates(taste, seedIds: ids);
    if (!mounted || !AnimeDiscovery.enabled || generation != _generation) return [];
    final previous = JiruHubStorage.getSetting(SettingKey.homeLastRecommendation);
    final history = JiruHubStorage.getSetting(SettingKey.homeRecommendationHistory);
    final recent = <int>{if (previous is int) previous};
    if (history is Map) {
      for (final entry in history.entries) {
        if (entry.key is int && entry.value is int && now - (entry.value as int) < const Duration(days: 2).inMilliseconds) recent.add(entry.key as int);
      }
    }
    final ratings = _imdbRatings;
    final ranked = RecommendationService.rank(candidates, taste,
      profile: profile, imdbRatings: ratings,
      knownIds: {...ids, ...hidden}, knownTitles: seen, limit: _count,
      recentlyShown: recent);
    final items = <Featured>[];
    for (final entry in ranked) {
      final m = entry.media;
      items.add(Featured(
        title: AnimeDiscovery.titles(m).first,
        anilistId: m['id'] as int, malId: m['idMal'] is int ? m['idMal'] as int : null, genres: AnimeDiscovery.genres(m),
        artworkYear: m['seasonYear'] is int ? m['seasonYear'] as int : null,
        artworkFormat: m['format'] as String?, artworkAliases: AnimeDiscovery.titles(m),
        trailerAniListId: m['id'] as int, trailerHasPrequel: AnimeDiscovery.hasAnimePrequel(m),
        overview: (m['description'] as String? ?? '').replaceAll(RegExp(r'<[^>]+>'), ''),
        meta: [if (m['seasonYear'] != null) '${m['seasonYear']}',
          if (m['episodes'] != null) '${m['episodes']} episodios',
          if (ratings.containsKey(m['id'])) 'IMDb ${ratings[m['id']]!.toStringAsFixed(1)}/10'
          else if (m['averageScore'] is num) 'AniList ${m['averageScore']}/100'],
        backdrop: m['bannerImage'] as String? ?? '',
        cover: (m['coverImage'] as Map?)?['large'] as String?,
        reason: AnimeDiscovery.reasonFor(AnimeDiscovery.genres(m), taste),
        match: entry.score, youtubeId: AnimeDiscovery.trailer(m)));
    }
    if (ranked.isNotEmpty && AnimeDiscovery.enabled && mounted) {
      final updated = <int,int>{if (history is Map) for (final e in history.entries) if (e.key is int && e.value is int && now - (e.value as int) < const Duration(days: 2).inMilliseconds) e.key as int: e.value as int};
      for (final entry in ranked) { updated.remove(entry.media['id']); updated[entry.media['id'] as int] = now; }
      while (updated.length > 100) { updated.remove(updated.keys.first); }
      await JiruHubStorage.setSetting(SettingKey.homeRecommendationHistory, updated);
      if (generation == _generation && AnimeDiscovery.enabled) await JiruHubStorage.setSetting(SettingKey.homeLastRecommendation, ranked.first.media['id']);
    }
    if (!mounted || !AnimeDiscovery.enabled || generation != _generation || sessionKey != _profileKey) return [];
    if (sessionKey != null) FeaturedSession.shared.remember(sessionKey, items, DateTime.now());
    return items;
  }

  Future<_HomeCatalog> _loadCatalog() async {
    final catalog = await AnimeDiscovery.homeCatalog();
    return (
      recent: catalog.recent.map((item) => _catalogFeature(item, 'Estreno reciente')).toList(),
      trending: catalog.trending.map((item) => _catalogFeature(item, 'En tendencia')).toList(),
    );
  }

  Featured _catalogFeature(Map item, String reason) {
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
      match: null,
      anilistId: id,
      malId: item['idMal'] as int?,
      artworkYear: year,
      artworkFormat: item['format'] as String?,
      artworkAliases: aliases,
      trailerAniListId: id,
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
    final sources = ExtensionUtils.runtimes.values.where((source) =>
      source.extension.type == ExtensionType.bangumi &&
      (JiruHubStorage.getSetting(SettingKey.enableNSFW) == true || !source.extension.nsfw)).toList();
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

  Future<Featured> _feature(String package, String url, String title,
      String reason, String? cover) async {
    final fallback = Featured(title: title,
      overview: 'Explora los detalles de este título.', meta: const [],
      backdrop: '', cover: cover, reason: reason, match: null);
    Map<dynamic, dynamic>? anime;
    String? youtubeId;
    if (AnimeDiscovery.metadataEnabled) {
      anime = await AnimeDiscovery.lookup(title, recommendation: false);
      if (!AnimeDiscovery.metadataEnabled) return fallback;
      if (anime != null) {
        youtubeId = AnimeDiscovery.trailer(anime);
      }
      if (!AnimeDiscovery.metadataEnabled) return fallback;
    }
    final banner = anime?['bannerImage'];
    final description = anime?['description'];
    final alternative = Featured(title: title,
      overview: description is String
          ? description.replaceAll(RegExp(r'<[^>]+>'), '') : fallback.overview,
      meta: const [], backdrop: banner is String ? banner : '',
      cover: cover, reason: reason, match: null, youtubeId: youtubeId,
      malId: anime?['idMal'] is int ? anime!['idMal'] as int : null,
      artworkYear: anime?['seasonYear'] is int ? anime!['seasonYear'] as int : null,
      artworkFormat: anime?['format'] as String?, artworkAliases: anime == null ? [] : AnimeDiscovery.titles(anime),
       trailerAniListId: anime?['id'] is int ? anime!['id'] as int : null,
       trailerHasPrequel: anime == null ? null : AnimeDiscovery.hasAnimePrequel(anime));
    try {
      final stored = await DatabaseService.getJiruHubDetail(package, url);
      final id = stored?.tmdbID;
      final tmdb = id != null && id >= 0
          ? await DatabaseService.getTMDBDetail(id) : null;
      if (tmdb == null) return alternative;
      final backdrop = tmdb.backdrop ?? (tmdb.images.isEmpty ? null : tmdb.images.first);
      return Featured(title: title,
        overview: description is String ? alternative.overview : tmdb.overview ?? fallback.overview,
        meta: [
          if (tmdb.releaseDate.length >= 4) tmdb.releaseDate.substring(0, 4),
          if (tmdb.runtime > 0) '${tmdb.runtime} min',
        ],
        backdrop: alternative.backdrop,
        secondaryBackdrop: backdrop == null ? null : TmdbApi.getImageUrl(backdrop),
        cover: cover, reason: reason, match: null, youtubeId: youtubeId,
        malId: alternative.malId, artworkYear: alternative.artworkYear, artworkFormat: alternative.artworkFormat, artworkAliases: alternative.artworkAliases,
         trailerAniListId: alternative.trailerAniListId, trailerHasPrequel: alternative.trailerHasPrequel,
         trailerSeasonNumber: alternative.trailerSeasonNumber);
    } catch (_) {
      return alternative;
    }
  }

  Future<void> _toggle(String package, String url, String title, String? cover) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await DatabaseService.toggleFavorite(package: package, url: url, name: title, cover: cover);
      await _home.onRefresh();
    } catch (e) {
      if (mounted) {
        showPlatformSnackbar(
          context: context,
          title: 'Mi biblioteca',
          content: 'No se pudo actualizar Mi lista.',
          severity: fluent.InfoBarSeverity.error,
        );
        debugPrint('Favorite update failed: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
          'El catálogo de estrenos y tendencias se consulta en AniList. Para recomendarte anime, AniList recibe el título destacado y hasta ocho títulos de tu historial y '
          'favoritos para recomendarte anime. Jikan ayuda a buscar avances y YouTube '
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
    valueListenable: JiruHubStorage.settings.listenable(keys: [SettingKey.homeConsentAnswered, SettingKey.homeOnlineDiscovery, SettingKey.homeMetadata, SettingKey.homeAutoplay, SettingKey.homeYouTubePreview, SettingKey.homePreviewSeconds, SettingKey.homePerformanceProfile, SettingKey.homeRotation, SettingKey.homeAnimations, SettingKey.homeRecommendationCount, SettingKey.homeRotationSeconds, SettingKey.homeFeedback, SettingKey.homeImdbRatings, SettingKey.homePlaybackTaste, SettingKey.homeTmdbArtwork, SettingKey.tmdbKey, SettingKey.language]),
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
    final recent = histories.where((h) => h.type == ExtensionType.bangumi &&
      ExtensionUtils.runtimes.containsKey(h.package)).firstOrNull;
    final saved = (favorites[ExtensionType.bangumi] ?? []).where(
      (f) => ExtensionUtils.runtimes.containsKey(f.package)).firstOrNull;
    final package = recent?.package ?? saved?.package;
    final url = recent?.url ?? saved?.url;
    final title = recent?.title ?? saved?.title;
    final cover = recent?.cover ?? saved?.cover;
    final reason = recent != null ? 'Continúa donde lo dejaste' : 'De tu biblioteca';
    final hasItem = package != null && url != null && title != null;
    final key = '$package|$url|$reason';
    final isFavorite = favorites.values.expand((v) => v).any(
      (f) => f.package == package && f.url == url);
    final now = DateTime.now();
    final signals = <String, ({String title, int weight})>{};
    final favoriteWeights = <String,int>{};
    final historyWeights = <String,int>{};
    final groups = <String,List<Map>>{};
    final labels = <String,String>{};
    for (final f in favorites[ExtensionType.bangumi] ?? <Favorite>[]) {
      final key = AnimeDiscovery.normalize(f.title);
      if (key.isEmpty) continue;
      labels[key] = f.title;
      final weight = TasteSignalService.recency(4, f.date, now);
      if (weight > (favoriteWeights[key] ?? 0)) favoriteWeights[key] = weight;
    }
    for (final h in histories.where((h) => h.type == ExtensionType.bangumi)) {
      final key = AnimeDiscovery.normalize(h.title);
      if (key.isEmpty) continue;
      labels[key] = h.title;
      // Legacy progress is only a weak signal; a seek does not establish viewing.
      final weight = TasteSignalService.recency(1, h.date, now);
      if (weight > (historyWeights[key] ?? 0)) historyWeights[key] = weight;
    }
    for (final row in PlaybackTasteStore.read().values.whereType<Map>()) {
      final title = row['title'];
      if (title is! String) continue;
      final key = AnimeDiscovery.normalize(title);
      if (key.isEmpty) continue;
      labels[key] = title;
      (groups[key] ??= []).add(row);
    }
    final completedGroups = <String>[];
    for (final entry in groups.entries) {
      final activity = TasteSignalService.activity(entry.value, now);
      final last = activity.last;
      if (last != null) {
        final weight = TasteSignalService.recency(TasteSignalService.activityWeight(
          watchedSeconds: activity.seconds, activeDays: activity.days, last: last, now: now), last, now);
        if (weight > (historyWeights[entry.key] ?? 0)) historyWeights[entry.key] = weight;
      }
      for (final group in entry.value) {
        final count = group['count'];
        if (count is int && TasteSignalService.groupComplete(group, count)) {
          completedGroups.add('${entry.key}:$count');
        }
      }
    }
    for (final entry in labels.entries) {
      final weight = (favoriteWeights[entry.key] ?? 0) + (historyWeights[entry.key] ?? 0);
      if (weight > 0) signals[entry.key] = (title: entry.value, weight: weight);
    }
    final ordered = signals.values.toList()..sort((a,b) => b.weight.compareTo(a.weight));
    final profile = ordered.map((e) => e.title).toList();
    _weights = {for (final e in signals.entries) e.key: e.value.weight};
    _playbackGroups = groups;
    completedGroups.sort();
    final profileKey = '$online|$metadata|$_count|${box.get(SettingKey.homeFeedback)}|${box.get(SettingKey.homeImdbRatings)}|${completedGroups.join(",")}|' + ordered.map((e) => '${e.title}:${e.weight}').join('|');
    if (_profileKey != profileKey) {
      _profileKey = profileKey;
      _generation++;
      _features.clear();
      if (!online) {
        FeaturedSession.shared.clear();
        _recommendation = null;
      } else {
        final restored = FeaturedSession.shared.restore(profileKey, now);
        _recommendation = restored == null ? _recommend(profile) : Future.value(restored);
      }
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
            FutureBuilder<List<Featured>>(
              key: ValueKey(profileKey),
              future: _recommendation,
              builder: (context, recommendation) {
                final recommended = online && recommendation.connectionState == ConnectionState.done ? recommendation.data : null;
                if (recommended != null && recommended.isNotEmpty) {
                  return FeaturedCarousel(
                    key: ObjectKey(recommended),
                    items: recommended,
                    tmdbArtwork: artwork && online,
                    initialIndex: FeaturedSession.shared.indexFor(profileKey, recommended),
                    onSelectionChanged: (item) => FeaturedSession.shared.select(profileKey, item),
                    autoplay: autoplay,
                    youtubeAllowed: youtubeAllowed, previewSeconds: previewSeconds,
                    profile: performance,
                    rotation: rotation, interval: interval, animations: animations,
                    onFeedback: (item, action) => _recordFeedback(item, action),
                    onView: _openRecommended,
                  );
                }
                if (hasItem) return FutureBuilder<Featured>(
                key: ValueKey('$metadata|$key'),
                future: _features.putIfAbsent('$metadata|$key|$cover', () => _feature(package!, url!, title!, reason, cover)),
                builder: (context, snapshot) {
                  final item = snapshot.data ?? Featured(
                    title: title!, overview: metadata ? 'Cargando información del título.' : 'Explora los detalles de este título.',
                    meta: const [], backdrop: '', cover: cover, reason: reason, match: null);
                  return FeaturedHero(
                    key: ValueKey('$metadata|$key|${item.backdrop}|${item.secondaryBackdrop}|${item.cover}|${item.youtubeId}'),
                    item: item,
                    tmdbArtwork: artwork && metadata,
                    autoplay: autoplay,
                    youtubeAllowed: youtubeAllowed, previewSeconds: previewSeconds,
                    profile: performance, animations: animations,
                    isFavorite: isFavorite,
                    onView: () => router.push(Uri(path: '/detail', queryParameters: {
                      'package': package!, 'url': url!,
                    }).toString()),
                    onFavorite: _saving ? null : () => _toggle(package!, url!, title!, cover),
                  );
                },
              );
                return FutureBuilder<_HomeCatalog>(
                  future: _catalog,
                  builder: (context, snapshot) {
                    final item = online
                        ? snapshot.data?.recent.firstOrNull ?? snapshot.data?.trending.firstOrNull
                        : null;
                    if (item != null) {
                      return FeaturedHero(
                        key: ValueKey(item.identity),
                        item: item,
                        profile: performance,
                        animations: animations,
                        autoplay: autoplay,
                        youtubeAllowed: youtubeAllowed,
                        tmdbArtwork: artwork,
                        previewSeconds: previewSeconds,
                        onView: () => _openRecommended(item.title),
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
                );
              },
            ),
            if (online && profile.isNotEmpty)
              Align(alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    FeaturedSession.shared.clear();
                    _recommendation = _recommend(profile);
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
            ContinueWatching(histories: histories),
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
                      AnimeCatalogRail(
                        title: 'Estrenos recientes',
                        subtitle: 'Estrenados en los últimos 90 días',
                        items: catalog.recent,
                        onOpen: _openRecommended,
                      ),
                      AnimeCatalogRail(
                        title: 'En tendencia',
                        subtitle: 'Anime en emisión con más actividad en AniList',
                        items: catalog.trending,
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
