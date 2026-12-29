import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/history_playback.dart';
import 'package:jiruhub/data/services/history_shelf.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/pages/search/discover_motion.dart';
import 'history_tile.dart';
import 'history_rows.dart';
import 'home_collapsed_rows.dart';
import 'home_media_poster.dart';

Future<void> resumeHistory(BuildContext context, History history) async {
  // The setting can change while the history route closes or a cached season
  // is being read. Do not open a replacement or expose the old title.
  bool hidden() => ExtensionUtils.savedSourceIsAdult(history.package) == true &&
      !SearchSourceAccess.adultAllowed();
  if (hidden()) return;
  final origin = (package: history.package, url: history.url);
  CatalogSourceKey destination() => history.type != ExtensionType.bangumi
      ? origin
      : UnifiedCatalogStore.playableDestination(
    origin.package, origin.url, sameReleaseOnly: true,
  );
  var target = destination();
  ExtensionDetail? originalDetail;
  if (target != origin) {
    try {
      final saved = await DatabaseService.getJiruHubDetail(origin.package, origin.url);
      if (saved != null) {
        originalDetail = ExtensionDetail.fromJson(
          jsonDecode(saved.data) as Map<String, dynamic>,
        );
      }
    } catch (_) {
      // An unavailable cache leaves the exact season open for manual selection.
    }
    if (!context.mounted || ModalRoute.of(context)?.isCurrent == false || hidden()) return;
    target = destination();
  }
  if (!SearchSourceAccess.canOpen(target.package, requireAvailable: true)) {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(history.title),
        content: Text('home.saved-season-unavailable'.i18n),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('common.close'.i18n)),
        ],
      ),
    );
    return;
  }
  final releaseId = target == origin ? null : UnifiedCatalogStore.releaseFor(
    target.package, target.url,
  );
  final intent = HistoryPlaybackIntent.fromHistory(history, replacement: releaseId == null
      ? null
      : (source: target, releaseId: releaseId, originalDetail: originalDetail));
  await DetailPage.open(context, package: target.package, url: target.url,
      history: intent);
}

Future<void> openWatchingHistory(BuildContext context, List<History> fallback) async {
  final navigator = Navigator.of(context);
  final home = Get.isRegistered<HomePageController>() ? Get.find<HomePageController>() : null;
  final accent = Get.isRegistered<PaletteController>()
      ? Get.find<PaletteController>().palette.value.accent
      : const Color(0xff57e1da);
  var leaving = false;
  Widget page(List<History> rows) => WatchingHistory(
    histories: rows, accent: accent,
    onResume: (history) {
      if (leaving) return;
      leaving = true;
      navigator.pop(history);
    },
    onChange: (entry, remove) async {
      try {
        if (remove) {
          await entry.remove();
        } else {
          await entry.complete();
        }
      } finally {
        await home?.refreshHistory();
      }
    },
  );
  final child = HomePosterScope.dialog(context,
      home == null ? page(fallback) : Obx(() => page(home.resents.toList())));
  final route = PageRouteBuilder<History>(
    transitionDuration: DiscoverMotion.duration(context, DiscoverMotion.enter),
    reverseTransitionDuration: DiscoverMotion.duration(context, DiscoverMotion.leave),
    pageBuilder: (_, animation, secondary) => child,
    transitionsBuilder: (_, animation, secondary, child) =>
        FadeTransition(opacity: animation, child: child),
  );
  final selected = await navigator.push<History>(route);
  if (selected == null) return;
  // Wait until the underlying tab is active again. DetailPage.open rejects
  // offstage requests while the foreground route is still transitioning.
  await route.completed;
  if (navigator.mounted) {
    await resumeHistory(context.mounted ? context : navigator.context, selected);
  }
}

class WatchingHistory extends StatefulWidget {
  const WatchingHistory({
    super.key, required this.histories, required this.accent,
    required this.onResume, required this.onChange,
  });
  final List<History> histories;
  final Color accent;
  final ValueChanged<History> onResume;
  final Future<void> Function(HistoryEntry entry, bool remove) onChange;

  @override
  State<WatchingHistory> createState() => _WatchingHistoryState();
}

class _WatchingHistoryState extends State<WatchingHistory>
    with HomeCatalogRowsState<WatchingHistory>, HistoryRowsState<WatchingHistory> {
  @override
  List<History> get histories => widget.histories;
  final _query = TextEditingController();
  final _searchFocus = FocusNode();
  final _scroll = ScrollController();
  ExtensionType? _type;
  HistoryFilter? _filter;
  bool _progress = false;
  bool _busy = false;
  static const _batch = 48;
  int _limit = _batch;
  late List<HistoryEntry> _all, _results;

  @override
  void refreshRows({bool force = false}) {
    _all = groupHistory(widget.histories);
    _apply();
  }

  void _apply() {
    _results = HistoryEntry.select(_all, type: _type, filter: _filter,
        query: _query.text, byProgress: _progress);
  }

  void _change(VoidCallback change) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      change();
      _limit = _batch;
      _apply();
    });
  }

  void _clearFilters() {
    _type = null;
    _filter = null;
    _query.clear();
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_more);
  }

  void _focusSearch() {
    _scroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _more() {
    if (mounted && _scroll.hasClients && _limit < _results.length &&
        _scroll.position.extentAfter < 640) {
      setState(() => _limit += _batch);
    }
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _update(HistoryEntry entry, bool remove) async {
    if (_busy) return;
    final es = Localizations.localeOf(context).languageCode == 'es';
    final count = entry.sources.length;
    if (remove) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(entry.title),
          content: Text(es
              ? 'Se eliminarán el historial y el progreso de este título '
                'en $count ${count == 1 ? "entrada" : "entradas"} de origen. Esta acción no se puede deshacer.'
              : 'This will permanently remove history and progress for this '
                'title across $count saved ${count == 1 ? "entry" : "entries"}.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false),
                child: Text(es ? 'Cancelar' : 'Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true),
                child: Text(es ? 'Eliminar' : 'Remove')),
          ],
        ),
      );
      if (approved != true || !mounted) return;
    }
    if (!_results.contains(entry)) return;
    setState(() => _busy = true);
    try {
      await widget.onChange(entry, remove);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(es
            ? 'No se pudo actualizar el historial. Vuelve a intentarlo.'
            : 'Could not update history. Please try again.')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _chip(String label, bool active, VoidCallback action) => ChoiceChip(
    label: Text(label),
    selected: active,
    showCheckmark: false,
    onSelected: (_) => _change(action),
    labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
    backgroundColor: Colors.white.withValues(alpha: .045),
    selectedColor: widget.accent.withValues(alpha: .22),
    side: BorderSide(color: active ? widget.accent : Colors.white24),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
  );

  Widget _controls(bool es) {
    final filters = <HistoryFilter, String>{
      HistoryFilter.pending: es ? 'En curso' : 'In progress',
      HistoryFilter.finished: es ? 'Finalizados' : 'Completed',
      HistoryFilter.halfway: es ? 'Más del 50%' : 'Over 50%',
      HistoryFilter.short: es ? 'Menos de 10 min' : 'Under 10 min',
    };
    final clear = _type == null && _filter == null && _query.text.isEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 450),
        child: TextField(
          controller: _query,
          focusNode: _searchFocus,
          onChanged: (_) => _change(() {}),
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: es ? 'Buscar en tu historial' : 'Search your history',
            hintStyle: const TextStyle(color: Colors.white60),
            prefixIcon: const Icon(Icons.search_rounded, color: Colors.white70),
            suffixIcon: _query.text.isEmpty ? null : IconButton(
              tooltip: es ? 'Borrar búsqueda' : 'Clear search',
              onPressed: () => _change(_query.clear),
              icon: const Icon(Icons.close, color: Colors.white70)),
            filled: true, fillColor: Colors.white.withValues(alpha: .06),
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _chip(es ? 'Todos' : 'All', clear, _clearFilters),
          for (final item in ExtensionType.values)
            _chip(switch (item) {
              ExtensionType.bangumi => 'Anime',
              ExtensionType.manga => 'Manga',
              ExtensionType.fikushon => es ? 'Novela' : 'Novel',
            }, _type == item, () => _type = _type == item ? null : item),
          for (final item in filters.entries)
            _chip(item.value, _filter == item.key,
                () => _filter = _filter == item.key ? null : item.key),
        ],
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final scaler = MediaQuery.textScalerOf(context);
    final sort = _progress ? (es ? 'Mayor progreso' : 'Most progress')
        : (es ? 'Más recientes' : 'Most recent');
    return Scaffold(
      backgroundColor: const Color(0xff10131d),
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [widget.accent.withValues(alpha: .16), Colors.transparent,
            const Color(0x161e285a)],
        )),
        child: SafeArea(child: LayoutBuilder(builder: (context, box) {
          final padding = box.maxWidth < 640 ? 14.0 : 32.0;
          final width = box.maxWidth - 2 * padding;
          const gap = 16.0;
          final columns = ((width + gap) / (260 + gap)).floor().clamp(1, 12).toInt();
          final tileWidth = (width - (columns - 1) * gap) / columns;
          final height = tileWidth * .5 + 40 + scaler.scale(16) * 2.6 +
              scaler.scale(13) * 2.8;
          return Column(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(padding - 8, 8, padding, 6),
              child: Row(children: [
                const BackButton(color: Colors.white),
                Expanded(child: Text(es ? 'Continuar viendo' : 'Continue watching',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: width < 480 ? 20 : 27,
                    fontWeight: FontWeight.w800, color: Colors.white))),
                Text('${_results.length}', style: const TextStyle(
                  color: Colors.white70, fontWeight: FontWeight.bold)),
                IconButton(
                  tooltip: es ? 'Buscar en el historial' : 'Search history',
                  onPressed: _focusSearch,
                  icon: const Icon(Icons.search_rounded, color: Colors.white),
                ),
                TextButton(
                  onPressed: () => _change(() => _progress = !_progress),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Tooltip(message: sort, child: Icon(
                      _progress ? Icons.percent : Icons.sort_rounded, color: widget.accent)),
                    if (width > 620 && scaler.scale(14) <= 20) ...[
                      const SizedBox(width: 8),
                      Text(sort, style: const TextStyle(color: Colors.white)),
                    ],
                  ]),
                ),
              ]),
            ),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (event) {
                if (event.depth == 0 && event.metrics.extentAfter < 640 &&
                    _limit < _results.length) {
                  WidgetsBinding.instance.addPostFrameCallback((_) => _more());
                }
                return false;
              },
              child: CustomScrollView(
                controller: _scroll,
                cacheExtent: 240,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(padding, 8, padding, 18),
                    sliver: SliverToBoxAdapter(child: _controls(es)),
                  ),
                  if (_results.isEmpty)
                    SliverFillRemaining(hasScrollBody: false, child: Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.history_rounded, color: widget.accent, size: 44),
                        const SizedBox(height: 12),
                        Text(_all.isEmpty
                            ? (es ? 'El historial está vacío' : 'Your history is empty')
                            : (es ? 'Sin coincidencias' : 'No matches'),
                          style: const TextStyle(color: Colors.white70)),
                        if (_all.isNotEmpty) TextButton(onPressed: () => _change(_clearFilters),
                            child: Text(es ? 'Quitar filtros' : 'Clear filters')),
                      ]),
                    ))
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(padding, 0, padding, 32),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns, mainAxisExtent: height,
                          crossAxisSpacing: gap, mainAxisSpacing: gap),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final entry = _results[index], h = entry.history;
                            return HistoryTile(
                              key: ValueKey((h.type, h.package, h.url)),
                              entry: entry, accent: widget.accent,
                              onResume: () { if (!_busy) widget.onResume(h); },
                              onChange: (remove) => _update(entry, remove),
                            );
                          },
                          addAutomaticKeepAlives: false,
                          childCount: _results.length < _limit ? _results.length : _limit,
                        ),
                      ),
                    ),
                ],
              ),
            )),
          ]);
        })),
      ),
    );
  }
}
