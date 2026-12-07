import 'dart:math';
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
  Future<Featured?>? _recommendation;
  String? _profileKey;

  Future<Featured?> _recommend(List<String> titles) async {
    if (titles.isEmpty || !AnimeDiscovery.enabled) return null;
    final taste = <String, int>{};
    final seen = titles.map(AnimeDiscovery.normalize).toSet();
    final ids = <int>{};
    final selected = titles.take(8).toList();
    final matches = <Map?>[];
    for (var i = 0; i < selected.length; i += 3) {
      if (!AnimeDiscovery.enabled) return null;
      matches.addAll(await Future.wait(
        selected.skip(i).take(3).map(AnimeDiscovery.lookup),
      ));
    }
    if (!AnimeDiscovery.enabled) return null;
    for (final m in matches) {
      if (m == null) continue;
      final id = m['id'];
      if (id is int && !ids.add(id)) continue;
      seen.addAll(AnimeDiscovery.titles(m).map(AnimeDiscovery.normalize));
      for (final g in AnimeDiscovery.genres(m)) {
        taste[g] = (taste[g] ?? 0) + 1;
      }
    }
    if (taste.isEmpty || !AnimeDiscovery.enabled) return null;
    final candidates = await AnimeDiscovery.candidates(taste);
    final ranked = <({Map media, int score})>[];
    for (final m in candidates) {
      if (ids.contains(m['id']) || AnimeDiscovery.titles(m).any((t) =>
          seen.contains(AnimeDiscovery.normalize(t)))) continue;
      final banner = m['bannerImage'];
      final cover = m['coverImage'];
      if ((banner is! String || banner.isEmpty) &&
          (cover is! Map || cover['large'] is! String)) continue;
      final score = AnimeDiscovery.matchPercent(AnimeDiscovery.genres(m), taste);
      if (score > 0) ranked.add((media: m, score: score));
    }
    if (ranked.isEmpty || !AnimeDiscovery.enabled) return null;
    ranked.sort((a,b) => b.score.compareTo(a.score));
    // Keep selection among relevant candidates, rotate on each explicit refresh.
    final pool = ranked.where((r) => r.score >= ranked.first.score - 12).take(12).toList();
    final previous = JiruHubStorage.getSetting(SettingKey.homeLastRecommendation);
    final fresh = pool.where((r) => r.media['id'] != previous).toList();
    final choices = fresh.isEmpty ? pool : fresh;
    final chosen = choices[Random().nextInt(choices.length)];
    final m = chosen.media;
    final score = chosen.score;
    if (!AnimeDiscovery.enabled || !mounted) return null;
    await JiruHubStorage.setSetting(SettingKey.homeLastRecommendation, m['id']);
    if (!AnimeDiscovery.enabled || !mounted) return null;
    final title = AnimeDiscovery.titles(m).firstOrNull;
    if (title == null) return null;
    return Featured(title: title,
      overview: (m['description'] as String? ?? '').replaceAll(RegExp(r'<[^>]+>'), ''),
      meta: [if (m['seasonYear'] != null) '${m['seasonYear']}',
        if (m['episodes'] != null) '${m['episodes']} episodios'],
      backdrop: m['bannerImage'] as String? ?? '',
      cover: (m['coverImage'] as Map?)?['large'] as String?,
      reason: AnimeDiscovery.reasonFor(AnimeDiscovery.genres(m), taste),
      match: score, youtubeId: await AnimeDiscovery.trailerFor(m));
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
    valueListenable: JiruHubStorage.settings.listenable(keys: [SettingKey.homeOnlineDiscovery, SettingKey.homeMetadata, SettingKey.homeAutoplay]),
    builder: (context, box, _) => Obx(() {
    final online = AnimeDiscovery.enabled;
    final metadata = AnimeDiscovery.metadataEnabled;
    final autoplay = AnimeDiscovery.autoplay;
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
    final profileKey = '$online|$metadata|'+profile.join('|');
    if (_profileKey != profileKey) {
      _profileKey = profileKey;
      _features.clear();
      _recommendation = online ? _recommend(profile) : null;
    }
    return LayoutBuilder(builder: (context, constraints) {
      final horizontalPadding = constraints.maxWidth < 1050 ? 20.0 : 34.0;
      return SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(horizontalPadding, 18, horizontalPadding, 30),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FutureBuilder<Featured?>(
              key: ValueKey(profileKey),
              future: _recommendation,
              builder: (context, recommendation) {
                final recommended = online ? recommendation.data : null;
                if (recommended != null) {
                  return FeaturedHero(
                    key: ValueKey('recommend|${recommended.title}|${recommended.backdrop}'),
                    item: recommended,
                    autoplay: autoplay,
                    onView: () => _searchTitle(recommended.title),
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
                    isFavorite: isFavorite,
                    onView: () => router.push(Uri(path: '/detail', queryParameters: {
                      'package': package!, 'url': url!,
                    }).toString()),
                    onFavorite: _saving ? null : () => _toggle(package!, url!, title!, cover),
                  );
                },
              );
                return FeaturedHero(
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
                  label: const Text('Otra recomendación'),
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
