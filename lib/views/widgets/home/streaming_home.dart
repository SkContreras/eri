import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart';
import 'package:jiruhub/views/widgets/home/home_favorites.dart';
import 'package:jiruhub/views/widgets/home/home_recent.dart';

class StreamingHome extends StatefulWidget {
  const StreamingHome({super.key});

  @override
  State<StreamingHome> createState() => _StreamingHomeState();
}

class _StreamingHomeState extends State<StreamingHome> {
  final _home = Get.find<HomePageController>();
  final _features = <String, Future<Featured>>{};
  bool _saving = false;

  Future<Featured> _feature(String package, String url, String title, String reason) async {
    final fallback = Featured(title: title, overview: 'Explora los detalles de este título.',
      meta: const [], backdrop: '', reason: reason, match: null);
    try {
      final stored = await DatabaseService.getJiruHubDetail(package, url);
      final id = stored?.tmdbID;
      final tmdb = (id != null && id >= 0 ? await DatabaseService.getTMDBDetail(id) : null)
          ?? await TmdbApi.getDetailBySearch(title);
      if (tmdb == null) return fallback;
      final backdrop = tmdb.backdrop ?? (tmdb.images.isEmpty ? null : tmdb.images.first);
      return Featured(
        title: title,
        overview: tmdb.overview ?? fallback.overview,
        meta: [
          if (tmdb.releaseDate.length >= 4) tmdb.releaseDate.substring(0, 4),
          if (tmdb.runtime > 0) '${tmdb.runtime} min',
        ],
        backdrop: backdrop == null ? '' : TmdbApi.getImageUrl(backdrop) ?? '',
        reason: reason, match: null,
      );
    } catch (_) {
      return fallback;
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
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('No se pudo actualizar Mi lista.')));
        debugPrint('Favorite update failed: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Obx(() {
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
    return LayoutBuilder(builder: (context, constraints) {
      final horizontalPadding = constraints.maxWidth < 1050 ? 20.0 : 34.0;
      return SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.fromLTRB(horizontalPadding, 18, horizontalPadding, 30),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (hasItem)
              FutureBuilder<Featured>(
                key: ValueKey(key),
                future: _features.putIfAbsent(key, () => _feature(package!, url!, title!, reason)),
                builder: (context, snapshot) {
                  final item = snapshot.data ?? Featured(
                    title: title!, overview: 'Cargando información del título.',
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
              )
            else
              FeaturedHero(
                item: const Featured(
                  title: 'サメeri', overview: 'Encuentra un título para comenzar tu biblioteca.',
                  meta: [], backdrop: '', reason: 'Tu espacio de entretenimiento', match: null),
                onView: () => router.go('/search'),
              ),
            const SizedBox(height: 23),
            if (histories.isNotEmpty) HomeRecent(data: histories),
            for (final entry in favorites.entries)
              if (entry.value.isNotEmpty) ...[
                const SizedBox(height: 22),
                HomeFavorites(type: entry.key, data: entry.value),
              ],
          ]),
        ),
      );
    });
  });
}
