import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/pages/detail_page.dart';

import 'tv_navigation.dart';
import 'tv_search.dart';

/// The TV has a small CPU and works without a mouse. Keep the query visible,
/// render only visible covers and keep previously published results stable as
/// slower sources arrive. An empty query never contacts every extension.
class TvCatalog extends StatefulWidget {
  const TvCatalog({super.key, this.package, this.initialQuery = ''});
  final String? package;
  final String initialQuery;
  @override
  State<TvCatalog> createState() => _TvCatalogState();
}

typedef _Entry = ({SearchResult source, ExtensionListItem item});

class _TvCatalogState extends State<TvCatalog> {
  late final field = TextEditingController(text: widget.initialQuery);
  late final controller = SearchPageController(
    waitForQuery: widget.package == null,
    runtimes: () => ExtensionUtils.runtimes.values.where(
      (r) =>
          r.isAvailable &&
          (widget.package == null || r.extension.package == widget.package),
    ),
  );
  final _order = <(String, String), int>{};
  final _scroll = ScrollController();
  bool get pushed => widget.package != null || widget.initialQuery.isNotEmpty;

  @override
  void initState() {
    super.initState();
    controller.isPageOpen = true;
    controller.onStart();
    controller.getRuntime(type: ExtensionType.bangumi, query: field.text);
    ExtensionUtils.runtimeChanges.addListener(controller.callRefresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (active == controller.isPageOpen) return;
    controller.isPageOpen = active;
    if (active && controller.needRefresh) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && controller.isPageOpen && controller.needRefresh) {
          controller.getRuntime(type: ExtensionType.bangumi);
        }
      });
    }
  }

  @override
  void dispose() {
    ExtensionUtils.runtimeChanges.removeListener(controller.callRefresh);
    controller.onDelete();
    field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void search(String query) {
    _order.clear();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    controller.getRuntime(type: ExtensionType.bangumi, query: query);
  }

  Future<void> open(_Entry entry) async {
    final runtime = entry.source.runitme;
    final package = runtime.extension.package;
    if (!identical(ExtensionUtils.runtimes[package], runtime) ||
        !SearchSourceAccess.canOpen(package, requireAvailable: true))
      return;
    await DetailPage.open(
      context,
      package: package,
      url: entry.item.url,
      hint: SearchCatalogHint.fromSource(
        source: runtime.extension,
        item: entry.item,
      ),
    );
  }

  Widget sourceButton(Extension source) => TvButton(
    key: ValueKey(source.package),
    onTap: () {
      if (SearchSourceAccess.canOpen(source.package, requireAvailable: true)) {
        Get.to<void>(
          () => TvCatalog(package: source.package),
          preventDuplicates: false,
        );
      }
    },
    child: Row(
      children: [
        const Icon(Icons.video_library_outlined),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            source.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const Icon(Icons.chevron_right_rounded),
      ],
    ),
  );

  Widget body(double width) {
    final list = controller.searchResultList.toList();
    final query = controller.search.value;
    final idle = query.isEmpty && widget.package == null;
    final columns = idle ? (width >= 810 ? 4 : 3)
        : (width / 164).floor().clamp(3, 8).toInt();
    final sources = list.map((r) => r.runitme.extension).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final busy = list.where((r) => !r.completed).length;
    final failed = list.where((r) => r.canRetry).length;
    final canLoad = list.any((r) => r.canLoadMore);
    final results = <_Entry>[];
    int orderOf(_Entry row) => _order.putIfAbsent((
      row.source.runitme.extension.package,
      row.item.url,
    ), () => _order.length);
    for (final result in list) {
      for (final item in result.result ?? const <ExtensionListItem>[]) {
        final entry = (source: result, item: item);
        orderOf(entry);
        results.add(entry);
      }
    }
    results.sort((a, b) => orderOf(a).compareTo(orderOf(b)));
    final count = idle ? sources.length : results.length;
    final footerRow = 2 + (count + columns - 1) ~/ columns;
    final title = sources.isEmpty
        ? 'No hay fuentes de video disponibles'
        : idle
        ? 'Explorar una fuente'
        : busy > 0
        ? 'Buscando en ${list.length - busy} de ${list.length} fuentes…'
        : results.isEmpty
        ? (failed > 0 ? 'No se recibieron resultados' : 'Sin resultados')
        : results.length == 1
        ? '1 resultado'
        : '${results.length} resultados';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 10, 26, 12),
          child: Row(
            children: [
              if (pushed) ...[
                TvButton(
                  row: 0,
                  column: -1,
                  onTap: () => Navigator.maybePop(context),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.arrow_back_rounded),
                      SizedBox(width: 5),
                      Text('Volver'),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  widget.package == null
                      ? 'Buscar videos'
                      : (sources.firstOrNull?.name ?? 'Fuente'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              SizedBox(
                width: width * .55,
                child: TvSearch(
                  autofocus: pushed,
                  controller: field,
                  onSearch: search,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 10,
          child: busy > 0 && !idle
              ? const Padding(
                  padding: EdgeInsets.fromLTRB(28, 8, 28, 0),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              : null,
        ),
        const SizedBox(height: 8),
        Expanded(
          child: sources.isEmpty
              ? Center(
                  child: Text(
                    widget.package == null
                        ? 'Puedes activar una fuente en Fuentes.'
                        : 'Esta fuente ya no está activa.',
                  ),
                )
              : !idle && results.isEmpty
              ? Center(
                  child: Text(
                    busy > 0
                        ? 'Consultando las fuentes…'
                        : failed > 0
                        ? 'Prueba otra fuente o vuelve a intentarlo.'
                        : 'Prueba con otro título.',
                  ),
                )
              : GridView.builder(
                  controller: _scroll,
                  cacheExtent: idle ? 94 : 240,
                  padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 7),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                    mainAxisExtent: idle ? 63 : 211,
                  ),
                  itemCount: count,
                  itemBuilder: (context, index) {
                    final row = 2 + index ~/ columns;
                    final column = index % columns;
                    if (idle) {
                      return TvCell(row, column, child: sourceButton(sources[index]));
                    }
                    final entry = results[index];
                    final source = entry.source.runitme.extension;
                    return TvCell(
                      row, column,
                      key: ValueKey((source.package, entry.item.url)),
                      child: TvCover(
                        title: entry.item.title,
                        subtitle: source.name,
                        cover: entry.item.cover,
                        headers: entry.item.headers,
                        onTap: () => unawaited(open(entry)),
                      ),
                    );
                  },
                ),
        ),
        SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xffded8fc),
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (failed > 0 && busy == 0)
                  TvButton(
                    row: footerRow,
                    onTap: controller.retryFailed,
                    child: Text('Reintentar ($failed)'),
                  ),
                if (canLoad && busy == 0) ...[
                  const SizedBox(width: 8),
                  TvButton(
                    row: footerRow,
                    column: failed > 0 ? 1 : 0,
                    onTap: controller.loadMore,
                    child: const Text('Más resultados'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = Scaffold(
      backgroundColor: tvCanvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (_, bounds) => Obx(() => body(bounds.maxWidth)),
        ),
      ),
    );
    if (!pushed) return view;
    return TvPad(
      onMove: (pad, row, column, direction) {
        if (row >= 2 && column == 0 && direction == TvDirection.left) {
          return pad.go(0, -1);
        }
        return false;
      },
      child: view,
    );
  }
}

class TvCover extends StatelessWidget {
  const TvCover({
    super.key,
    required this.title,
    required this.subtitle,
    required this.cover,
    this.headers,
    required this.onTap,
  });
  final String title, subtitle;
  final String? cover;
  final Map<String, String>? headers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // A retained tab or a route behind the player must not pin a decoded
    // cover after the shared image cache has evicted it.
    final image = TickerMode.valuesOf(context).enabled
        ? PublicCoverRequest.url(cover)
        : null;
    const placeholder = ColoredBox(
      color: Color(0xff34324b),
      child: Center(child: Icon(Icons.movie_outlined, size: 34)),
    );
    return TvButton(
      onTap: onTap,
      label: title,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: image == null
                ? placeholder
                : Image.network(
                    image,
                    headers: PublicCoverRequest.headers(image, headers),
                    cacheWidth: 240,
                    filterQuality: FilterQuality.low,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => placeholder,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w400,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
