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
    final candidates = await AnimeDiscovery.popular();
    Map? best;
    var score = 0;
    for (final m in candidates) {
      if (ids.contains(m['id']) || AnimeDiscovery.titles(m).any((t) =>
          seen.contains(AnimeDiscovery.normalize(t)))) continue;
      final banner = m['bannerImage'];
      if (banner is! String || banner.isEmpty) continue;
      final s = AnimeDiscovery.matchPercent(AnimeDiscovery.genres(m), taste);
      if (s > score) { score = s; best = m; }
    }
    if (best == null || !AnimeDiscovery.enabled) return null;
    final m = best;
    final title = AnimeDiscovery.titles(m).firstOrNull;
    if (title == null) return null;
    return Featured(title: title,
      overview: (m['description'] as String? ?? '').replaceAll(RegExp(r'<[^>]+>'), ''),
      meta: [if (m['seasonYear'] != null) '${m['seasonYear']}',
        if (m['episodes'] != null) '${m['episodes']} episodios'],
      backdrop: m['bannerImage'] as String,
      reason: AnimeDiscovery.reasonFor(AnimeDiscovery.genres(m), taste),
      match: score, youtubeId: await AnimeDiscovery.trailerFor(m));
  }

  void _searchTitle(String title) {
    Get.find<MainController>().changeTab(1);
    router.go(Uri(path: '/search', queryParameters: {'q': title}).toString());
  }

  Future<Featured> _feature(String package, String url, String title, String reason) async {
    final fallback = Featured(title: title, overview: 'Explora los detalles de este título.',
      meta: const [], backdrop: '', reason: reason, match: null);
    if (!AnimeDiscovery.enabled) return fallback;
    final anime = await AnimeDiscovery.lookup(title);
    if (!AnimeDiscovery.enabled) return fallback;
    final youtubeId = anime == null ? null : await AnimeDiscovery.trailerFor(anime);
    final alternative = Featured(title: title,
      overview: (anime?['description'] as String? ?? fallback.overview).replaceAll(RegExp(r'<[^>]+>'), ''),
      meta: const [], backdrop: anime?['bannerImage'] as String? ?? '',
      reason: reason, match: null, youtubeId: youtubeId);
    try {
      if (!AnimeDiscovery.enabled) return fallback;
      final stored = await DatabaseService.getJiruHubDetail(package, url);
      final id = stored?.tmdbID;
      final cached = id != null && id >= 0 ? await DatabaseService.getTMDBDetail(id) : null;
      // No uncancellable title search from the home screen. Use cached TMDB metadata only.
      if (!AnimeDiscovery.enabled) return fallback;
      final tmdb = cached;
      if (tmdb == null) return alternative;
      final backdrop = tmdb.backdrop ?? (tmdb.images.isEmpty ? null : tmdb.images.first);
      return Featured(
        title: title,
        overview: tmdb.overview ?? fallback.overview,
        meta: [
          if (tmdb.releaseDate.length >= 4) tmdb.releaseDate.substring(0, 4),
          if (tmdb.runtime > 0) '${tmdb.runtime} min',
        ],
        backdrop: backdrop == null ? alternative.backdrop : TmdbApi.getImageUrl(backdrop) ?? alternative.backdrop,
        reason: reason, match: null, youtubeId: youtubeId,
      );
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
    valueListenable: JiruHubStorage.settings.listenable(keys: [SettingKey.homeOnlineDiscovery]),
    builder: (context, box, _) => Obx(() {
    final online = AnimeDiscovery.enabled;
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
    final profileKey = '$online|'+profile.join('|');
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
                    onView: () => _searchTitle(recommended.title),
                  );
                }
                if (hasItem) return FutureBuilder<Featured>(
                key: ValueKey('$online|$key'),
                future: online ? _features.putIfAbsent(key, () => _feature(package!, url!, title!, reason)) : null,
                builder: (context, snapshot) {
                  final item = (online ? snapshot.data : null) ?? Featured(
                    title: title!, overview: online ? 'Cargando información del título.' : 'Explora los detalles de este título.',
                    meta: const [], backdrop: '', reason: reason, match: null);
                  return FeaturedHero(
                    key: ValueKey('$key|${item.backdrop}'),
                    item: item,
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
