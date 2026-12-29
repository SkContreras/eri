import 'package:jiruhub/data/services/search_source_access.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'tv_catalog.dart';
import 'tv_navigation.dart';

class TvHome extends StatefulWidget {
  const TvHome({super.key, required this.library});
  final HomePageController library;
  @override
  State<TvHome> createState() => _TvHomeState();
}

class _TvHomeState extends State<TvHome> {
  HomeCatalogData? data;
  bool waiting = false, failed = false;
  int request = 0;
  StreamSubscription<dynamic>? permission;
  @override
  void initState() {
    super.initState();
    permission = JiruHubStorage.settings
        .watch(key: SettingKey.homeOnlineDiscovery)
        .listen((_) {
          if (!mounted) return;
          if (AnimeDiscovery.enabled) {
            load();
          } else {
            ++request;
            setState(() {
              data = null;
              waiting = failed = false;
            });
          }
        });
    if (AnimeDiscovery.enabled) load();
  }

  @override
  void dispose() {
    permission?.cancel();
    super.dispose();
  }

  Future<void> load({bool refresh = false}) async {
    if (!AnimeDiscovery.enabled) return;
    final ticket = ++request;
    setState(() {
      waiting = true;
      failed = false;
    });
    HomeCatalogData? result;
    try {
      result = await AnimeDiscovery.homeCatalog(refresh: refresh);
    } catch (_) {
      result = null;
    }
    if (!mounted || ticket != request || !AnimeDiscovery.enabled) return;
    setState(() {
      data = result ?? data;
      waiting = false;
      failed =
          result == null || result.trending.isEmpty && result.recent.isEmpty;
    });
  }

  Future<void> catalog() async {
    final active = AnimeDiscovery.enabled;
    final answer = await showDialog<bool>(
      context: context,
      builder: (ctx) => TvPad(
        child: AlertDialog(
          title: Text(
            active ? 'Desactivar el catálogo en línea' : 'Catálogo en línea',
          ),
          content: Text(
            active
                ? 'Se eliminarán las recomendaciones locales de Eri. Tu biblioteca y tu historial se conservan.'
                : 'Eri consultará los estrenos y tendencias de AniList. Esta consulta utiliza fechas. Puedes desactivarla desde Inicio.',
          ),
          actions: [
            TvButton(
              row: 0,
              autofocus: true,
              onTap: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            TvButton(
              row: 0,
              column: 1,
              onTap: () => Navigator.pop(ctx, true),
              child: Text(active ? 'Desactivar' : 'Activar'),
            ),
          ],
        ),
      ),
    );
    if (answer == true && mounted) await AnimeDiscovery.setEnabled(!active);
  }

  Widget action(
    int row,
    int column,
    IconData icon,
    String text,
    VoidCallback onTap, {
    bool selected = false,
  }) => TvButton(
    key: ValueKey((row, column)),
    row: row,
    column: column,
    onTap: onTap,
    selected: selected,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icon), const SizedBox(width: 7), Text(text)],
    ),
  );
  Widget sourceRow() {
    return ValueListenableBuilder<int>(
      valueListenable: ExtensionUtils.runtimeChanges,
      builder: (context, _, child) {
        final sources =
            ExtensionUtils.runtimes.values
                .map((e) => e.extension)
                .where(
                  (e) =>
                      e.type == ExtensionType.bangumi &&
                      SearchSourceAccess.canOpen(
                        e.package,
                        requireAvailable: true,
                      ),
                )
                .toList()
              ..sort((a, b) => a.name.compareTo(b.name));
        if (sources.isEmpty) return const SizedBox.shrink();
        return section(4, 'Fuentes disponibles', 88, sources.length, (context, i) {
          final entry = sources[i];
          return SizedBox(
            width: 182,
            child: TvButton(
              onTap: () {
                if (SearchSourceAccess.canOpen(
                  entry.package,
                  requireAvailable: true,
                )) {
                  Get.to<void>(() => TvCatalog(package: entry.package));
                }
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.play_circle_outline_rounded, size: 16),
                      const SizedBox(width: 6),
                      const Text(
                        'Video',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        });
      },
    );
  }

  Widget section(
    int row,
    String label,
    double height,
    int count,
    IndexedWidgetBuilder builder,
  ) {
    if (count == 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 17, 28, 4),
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 19),
          ),
        ),
        SizedBox(
          height: height,
          child: ListView.separated(
            key: PageStorageKey(label),
            // Build the adjacent card before the cursor reaches the edge.
            cacheExtent: 206,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 7),
            itemBuilder: (context, index) =>
                TvCell(row, index, child: builder(context, index)),
            itemCount: count,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
          ),
        ),
      ],
    );
  }

  Widget poster(
    String title,
    String? cover,
    VoidCallback open, {
    String? episode,
  }) {
    return SizedBox(
      width: 140,
      child: TvCover(
        title: title,
        subtitle: episode ?? '',
        cover: cover,
        onTap: open,
      ),
    );
  }

  Widget onlineRow(int row, String name, List<Map<dynamic, dynamic>> rows) {
    final visible = rows
        .where(
          (m) => m['isAdult'] != true && AnimeDiscovery.titles(m).isNotEmpty,
        )
        .toList();
    return section(row, name, 221, visible.length, (context, i) {
      final m = visible[i], art = m['coverImage'];
      final title = AnimeDiscovery.titles(m).first;
      return poster(
        title,
        art is Map ? art['large']?.toString() : null,
        () => Get.to<void>(() => TvCatalog(initialQuery: title)),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final active = AnimeDiscovery.enabled;
    final library = widget.library;
    return ListView(
      key: const PageStorageKey('tv-home'),
      // Include the next shelf's focus targets in both directions.
      cacheExtent: 320,
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(26, 5, 26, 0),
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: const LinearGradient(
              colors: [Color(0xff312d53), Color(0xff1e2138)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '¿Qué quieres ver?',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.6,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      failed
                          ? 'No se pudo cargar el catálogo. Puedes buscar en tus fuentes.'
                          : waiting
                          ? 'Cargando tendencias de AniList…'
                          : '← → Elige un título    ↑ ↓ Cambia de fila    OK Abre',
                      style: const TextStyle(
                        color: Color(0xffdcddf3),
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          action(
                            0, 0, Icons.search_rounded,
                            'Buscar títulos',
                            () => TvShell.open(context, 1),
                            selected: true,
                          ),
                          const SizedBox(width: 10),
                          action(
                            0, 1,
                            active ? Icons.tune_rounded : Icons.auto_awesome_rounded,
                            active ? 'Catálogo en línea' : 'Activar catálogo',
                            catalog,
                          ),
                          if (failed) ...[
                            const SizedBox(width: 10),
                            action(
                              0, 2, Icons.refresh_rounded,
                              'Reintentar',
                              () => load(refresh: true),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.live_tv_rounded, size: 72, color: tvAccent),
            ],
          ),
        ),
        Obx(() {
          final items = library.resents
              .where(
                (h) =>
                    h.type == ExtensionType.bangumi &&
                    !ExtensionUtils.internalPackage(h.package),
              )
              .toList();
          return section(1, 'Seguir viendo', 234, items.length, (context, i) {
            final h = items[i];
            return poster(
              h.title,
              h.cover,
              () => DetailPage.open(
                context,
                package: h.package,
                url: h.url,
                history: HistoryPlaybackIntent.fromHistory(h),
              ),
              episode: h.episodeTitle,
            );
          });
        }),
        if (active && data != null) ...[
          onlineRow(2, 'Tendencias', data!.trending),
          onlineRow(3, 'Estrenos recientes', data!.recent),
        ],
        sourceRow(),
        Obx(() {
          final items =
              library.favorites[ExtensionType.bangumi]
                  ?.where((f) => !ExtensionUtils.internalPackage(f.package))
                  .toList() ??
              const [];
          return section(5, 'Mi biblioteca', 221, items.length, (context, i) {
            final f = items[i];
            return poster(
              f.title,
              f.cover,
              () => DetailPage.open(context, package: f.package, url: f.url),
            );
          });
        }),
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 15, 28, 0),
          child: Row(
            children: [
              action(
                6, 0, Icons.extension_outlined,
                'Gestionar fuentes',
                () => TvShell.open(context, 2),
              ),
              const SizedBox(width: 10),
              action(
                6, 1, Icons.bookmark_outline_rounded,
                'Ver biblioteca',
                () => TvShell.open(context, 6),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
