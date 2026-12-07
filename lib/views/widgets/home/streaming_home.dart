import 'package:jiruhub/data/services/recommendation_service.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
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

class StreamingHome extends StatefulWidget {
  const StreamingHome({super.key});

  @override
  State<StreamingHome> createState() => _StreamingHomeState();
}

class _StreamingHomeState extends State<StreamingHome> {
  final _home = Get.find<HomePageController>();
  final _features = <String, Future<Featured>>{};
  bool _saving = false;
  bool _resolving = false;
  Future<List<Featured>>? _recommendation;
  String? _profileKey;
  int _generation = 0;
  Map get _feedback {
    final value = JiruHubStorage.getSetting(SettingKey.homeFeedback);
    return value is Map ? Map.of(value) : {};
  }
  int get _count {
    final value = JiruHubStorage.getSetting(SettingKey.homeRecommendationCount);
    return [3,6,8].contains(value) ? value as int : 6;
  }
  Future<void> _recordFeedback(Featured item, String action, List<String> titles) async {
    if (!AnimeDiscovery.enabled || item.anilistId == null) return;
    final feedback = _feedback;
    final id = item.anilistId.toString();
    feedback.remove(id);
    feedback[id] = {'action': action, 'at': DateTime.now().millisecondsSinceEpoch, 'genres': item.genres};
    while (feedback.length > 200) { feedback.remove(feedback.keys.first); }
    await JiruHubStorage.setSetting(SettingKey.homeFeedback, feedback);
    if (mounted && AnimeDiscovery.enabled) setState(() { _recommendation = _recommend(titles); });
  }

  Future<List<Featured>> _recommend(List<String> titles) async {
    final generation = ++_generation;
    if (titles.isEmpty || !AnimeDiscovery.enabled) return [];
    final taste = <String, int>{};
    final seen = titles.map(AnimeDiscovery.normalize).toSet();
    final ids = <int>{};
    final selected = titles.take(8).toList();
    for (var i = 0; i < selected.length; i += 2) {
      if (!AnimeDiscovery.enabled) return [];
      final matches = await Future.wait(
        selected.skip(i).take(2).map(AnimeDiscovery.lookup));
      for (final m in matches) {
        if (m == null) continue;
        final id = m['id'];
        if (id is int && !ids.add(id)) continue;
        seen.addAll(AnimeDiscovery.titles(m).map(AnimeDiscovery.normalize));
        for (final g in AnimeDiscovery.genres(m)) {
          taste[g] = (taste[g] ?? 0) + 1;
        }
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
      if (action == 'similar' && value['genres'] is List) {
        for (final genre in (value['genres'] as List).whereType<String>()) {
          taste[genre] = (taste[genre] ?? 0) + 2;
        }
      }
    }
    if (taste.isEmpty || !AnimeDiscovery.enabled || generation != _generation) return [];
    final candidates = await AnimeDiscovery.candidates(taste);
    if (!mounted || !AnimeDiscovery.enabled || generation != _generation) return [];
    final previous = JiruHubStorage.getSetting(SettingKey.homeLastRecommendation);
    final ranked = RecommendationService.rank(candidates, taste,
      knownIds: {...ids, ...hidden}, knownTitles: seen, limit: _count,
      recentlyShown: {if (previous is int) previous});
    final items = <Featured>[];
    for (final entry in ranked) {
      final m = entry.media;
      items.add(Featured(
        title: AnimeDiscovery.titles(m).first,
        anilistId: m['id'] as int, genres: AnimeDiscovery.genres(m),
        overview: (m['description'] as String? ?? '').replaceAll(RegExp(r'<[^>]+>'), ''),
        meta: [if (m['seasonYear'] != null) '${m['seasonYear']}',
          if (m['episodes'] != null) '${m['episodes']} episodios'],
        backdrop: m['bannerImage'] as String? ?? '',
        cover: (m['coverImage'] as Map?)?['large'] as String?,
        reason: AnimeDiscovery.reasonFor(AnimeDiscovery.genres(m), taste),
        match: entry.score, youtubeId: AnimeDiscovery.trailer(m)));
    }
    if (ranked.isNotEmpty && AnimeDiscovery.enabled && mounted) {
      await JiruHubStorage.setSetting(SettingKey.homeLastRecommendation,
        ranked.first.media['id']);
    }
    return mounted && AnimeDiscovery.enabled && generation == _generation ? items : [];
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
        youtubeId = await AnimeDiscovery.trailerFor(anime, recommendation: false);
      }
      if (!AnimeDiscovery.metadataEnabled) return fallback;
    }
    final banner = anime?['bannerImage'];
    final description = anime?['description'];
    final alternative = Featured(title: title,
      overview: description is String
          ? description.replaceAll(RegExp(r'<[^>]+>'), '') : fallback.overview,
      meta: const [], backdrop: banner is String ? banner : '',
      cover: cover, reason: reason, match: null, youtubeId: youtubeId);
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
        cover: cover, reason: reason, match: null, youtubeId: youtubeId);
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

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: JiruHubStorage.settings.listenable(keys: [SettingKey.homeOnlineDiscovery, SettingKey.homeMetadata, SettingKey.homeAutoplay, SettingKey.homePerformanceProfile, SettingKey.homeRotation, SettingKey.homeAnimations, SettingKey.homeSound, SettingKey.homeRecommendationCount, SettingKey.homeRotationSeconds]),
    builder: (context, box, _) => Obx(() {
    final online = AnimeDiscovery.enabled;
    final metadata = AnimeDiscovery.metadataEnabled;
    final autoplay = AnimeDiscovery.autoplay;
    final rotation = box.get(SettingKey.homeRotation) != false;
    final animations = box.get(SettingKey.homeAnimations) != false;
    final sound = box.get(SettingKey.homeSound) == true;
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
    final profile = <String>{
      for (final f in favorites[ExtensionType.bangumi] ?? <Favorite>[]) f.title,
      for (final h in histories.where((h) => h.type == ExtensionType.bangumi)) h.title,
    }.where((t) => t.trim().isNotEmpty).toList();
    final profileKey = '$online|$metadata|$_count|'+profile.join('|');
    if (_profileKey != profileKey) {
      _profileKey = profileKey;
      _generation++;
      _features.clear();
      _recommendation = online ? _recommend(profile) : null;
    }
    return LayoutBuilder(builder: (context, constraints) {
      final horizontalPadding = constraints.maxWidth < 1050 ? 20.0 : 34.0;
      return SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(horizontalPadding, 18, horizontalPadding, 30),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FutureBuilder<List<Featured>>(
              key: ValueKey(profileKey),
              future: _recommendation,
              builder: (context, recommendation) {
                final recommended = online && recommendation.connectionState == ConnectionState.done ? recommendation.data : null;
                if (recommended != null && recommended.isNotEmpty) {
                  return FeaturedCarousel(
                    key: ObjectKey(recommended),
                    items: recommended,
                    autoplay: autoplay,
                    profile: performance,
                    rotation: rotation, interval: interval, animations: animations, initialSound: sound,
                    onFeedback: (item, action) => _recordFeedback(item, action, profile),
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
                    autoplay: autoplay,
                    profile: performance, animations: animations, initialSound: sound,
                    isFavorite: isFavorite,
                    onView: () => router.push(Uri(path: '/detail', queryParameters: {
                      'package': package!, 'url': url!,
                    }).toString()),
                    onFavorite: _saving ? null : () => _toggle(package!, url!, title!, cover),
                  );
                },
              );
                return FeaturedHero(
                profile: performance, animations: animations,
                item: const Featured(
                  title: 'サメeri', overview: 'Encuentra un título para comenzar tu biblioteca.',
                  meta: [], backdrop: '', reason: 'Tu espacio de entretenimiento', match: null),
                onView: () => _searchTitle(''),
              );
              },
            ),
            if (online && profile.isNotEmpty)
              Align(alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => setState(() {
                    _recommendation = _recommend(profile);
                  }),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Renovar recomendaciones'),
                )),
            if (!online)
              Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [
                const Expanded(child: Text('Recomendaciones en línea desactivadas.', style: TextStyle(color: Colors.white60))),
                TextButton(onPressed: () {
                  Get.find<MainController>().changeTab(4);
                  router.go('/settings');
                }, child: const Text('Privacidad')),
              ])),
            const SizedBox(height: 23),
            ContinueWatching(histories: histories),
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
