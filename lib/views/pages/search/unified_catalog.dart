import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/data/services/discover_pagination.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/widgets/search/search_all_extension.dart';
import 'catalog_results.dart';
import 'discover_poster.dart';
import 'discover_grid_layout.dart';
import 'discover_glass_theme.dart';
import 'discover_lighting.dart';

const _muted = DiscoverGlassTheme.muted;

class UnifiedCatalog extends StatefulWidget {
  const UnifiedCatalog({super.key, required this.sources, required this.query, required this.type,
    required this.controller, required this.onSearch, required this.onType, required this.onMore,
    required this.onSource, this.cachedMedia = const [],
    this.canOpenSource, this.accessChanges, this.onRetry,
    this.localEvidence = const {}, this.metadataEnabled = false,
    this.metadataLoading = false, this.metadataFailed = false,
    this.onMetadataChanged, this.onMetadataRetry,
    this.filterSelection, this.onFiltersChanged, this.onOpenDetail});
  final List<SearchResult> sources;
  final Iterable<Map<dynamic, dynamic>> cachedMedia;
  final Map<CatalogDestination, CatalogEvidence> localEvidence;
  final bool metadataEnabled, metadataLoading, metadataFailed;
  final ValueChanged<bool>? onMetadataChanged;
  final DiscoverFilterSelection? filterSelection;
  final ValueChanged<DiscoverFilterSelection>? onFiltersChanged;
  final Future<void> Function(CatalogMatch)? onOpenDetail;
  final VoidCallback? onMetadataRetry;
  final String query;
  final ExtensionType? type;
  final TextEditingController controller;
  final ValueChanged<String> onSearch, onSource;
  final ValueChanged<ExtensionType?> onType;
  final VoidCallback onMore;
  final VoidCallback? onRetry;
  final bool Function(String package)? canOpenSource;
  final ValueListenable<int>? accessChanges;

  @override
  State<UnifiedCatalog> createState() => _UnifiedCatalogState();
}

class _UnifiedCatalogState extends State<UnifiedCatalog> {
  String? tag;
  int? year;
  CatalogOrder order = CatalogOrder.relevance;
  bool bySource = false, filtersOpen = false;
  bool _opening = false;
  final scroll = ScrollController();
  final _catalogCache = CatalogResultsCache();
  final _paletteCache = DiscoverPaletteCache();
  final _ambient = DiscoverAmbientController();
  Object? _lightingSession;
  List<CatalogTitle>? _projectedRows;
  CatalogProjection? _projection;
  int get filterCount => (tag == null ? 0 : 1) + (year == null ? 0 : 1) + (order == CatalogOrder.relevance ? 0 : 1);

  @override
  void initState() {
    super.initState();
    tag = widget.filterSelection?.tag;
    year = widget.filterSelection?.year;
  }

  @override
  void didUpdateWidget(covariant UnifiedCatalog oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selection = widget.filterSelection;
    if (selection != null) {
      tag = selection.tag;
      year = selection.year;
    } else if (oldWidget.type != widget.type) {
      tag = null;
      year = null;
    }
    if (oldWidget.type != widget.type || oldWidget.query != widget.query) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) scroll.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    scroll.dispose();
    _paletteCache.dispose();
    _ambient.dispose();
    super.dispose();
  }

  bool _allowed(Extension source) =>
      widget.canOpenSource?.call(source.package) ?? !source.nsfw;

  bool _available(CatalogMatch match) =>
      _allowed(match.source) && DiscoverNavigation.valid(match.item.url) &&
      widget.sources.any((source) =>
        source.runitme.extension.package == match.source.package &&
        (source.result?.any((item) => item.url == match.item.url) ?? false));

  Future<void> _open(CatalogDisplayGroup group) async {
    if (_opening || !mounted) return;
    final projection = _projection;
    if (projection == null) return;
    final current = bySource
      ? projection.sections.values.any((groups) => groups.contains(group))
      : projection.groups.contains(group);
    if (!current) return;
    final available = group.matches.where(_available).toList();
    if (available.isEmpty) return;
    _opening = true;
    try {
      Widget dialog(BuildContext context) {
        final visible = available.where(_available).toList();
        if (visible.isEmpty) return SimpleDialog(title: Text('common.no-result'.i18n));
        return SimpleDialog(
          title: Text(visible.first.item.title),
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('search.available'.i18n)),
            if (group.possible || group.artwork)
              Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: Text((group.possible ? 'search.possible-matches-explanation'
                    : 'search.artwork-matches-explanation').i18n)),
            for (final match in visible)
              SimpleDialogOption(onPressed: () {
                if (_available(match)) Navigator.pop(context, match);
              }, child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min, children: [
                    Text(match.source.name),
                    if (group.possible || group.artwork)
                      Text([
                        match.item.title,
                        if (DiscoverIdentityIndex.itemYear(match.item) case final year?) '$year',
                      ].join(' · '), style: Theme.of(context).textTheme.bodySmall),
                  ])), const Icon(Icons.chevron_right, size: 18),
              ])),
          ],
        );
      }
      final selected = available.length == 1 ? available.first : await showDialog<CatalogMatch>(
        context: context, builder: (context) {
          final changes = widget.accessChanges;
          return changes == null ? dialog(context) : ValueListenableBuilder<int>(
            valueListenable: changes, builder: (context, _, child) => dialog(context));
        },
      );
      if (selected == null || !mounted || !_available(selected)) return;
      final location = DiscoverNavigation.detailLocation(selected.source.package, selected.item.url);
      if (location == null) return;
      final open = widget.onOpenDetail;
      if (open != null) {
        await open(selected);
      } else if (Platform.isAndroid) {
        await Get.to<void>(DetailPage(package: selected.source.package, url: selected.item.url,
          tag: DiscoverNavigation.detailTag(selected.source.package, selected.item.url)));
      } else {
        await router.push<void>(location);
      }
    } finally {
      _opening = false;
    }
  }

  Widget _pill(String label, bool selected, VoidCallback action, {IconData? icon}) {
    return Semantics(selected: selected, child: DecoratedBox(
      decoration: DiscoverGlassTheme.pillHalo(selected),
      child: Material(
      color: Colors.transparent, shape: const StadiumBorder(), clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: DiscoverGlassTheme.pill(selected),
        child: InkWell(onTap: action, child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 16, color: selected ? const Color(0xFF191828) : _muted), const SizedBox(width: 6)],
            Flexible(child: Text(label, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14,
                color: selected ? const Color(0xFF191828) : Colors.white))),
          ]),
        )),
      ),
    )));
  }

  Widget _search() => DecoratedBox(
    decoration: DiscoverGlassTheme.searchSurface,
    child: TextField(
    controller: widget.controller, textInputAction: TextInputAction.search,
    onSubmitted: widget.onSearch,
    onChanged: (value) { if (value.isEmpty && widget.query.isNotEmpty) widget.onSearch(''); },
    style: const TextStyle(color: Colors.white),
    decoration: InputDecoration(
      hintText: 'search.unified-hint'.i18n, hintStyle: const TextStyle(color: _muted),
      prefixIcon: const Icon(Icons.search_rounded, color: _muted, size: 21),
      suffixIcon: ValueListenableBuilder<TextEditingValue>(valueListenable: widget.controller,
        builder: (context, value, _) => value.text.isEmpty ? const SizedBox.shrink() : IconButton(
          tooltip: 'search.clear-query'.i18n, icon: const Icon(Icons.close, size: 16),
          onPressed: () { widget.controller.clear(); widget.onSearch(''); },
        )),
      isDense: true, filled: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      enabledBorder: DiscoverGlassTheme.searchBorder(),
      focusedBorder: DiscoverGlassTheme.searchBorder(focused: true),
    ),
  ));

  Widget _header(double width) {
    final types = Wrap(spacing: 7, runSpacing: 6, children: [
      for (final choice in const <ExtensionType?, String>{
        null: 'search.all', ExtensionType.bangumi: 'extension-type.video',
        ExtensionType.manga: 'extension-type.comic', ExtensionType.fikushon: 'extension-type.novel',
      }.entries)
        _pill(choice.value.i18n, widget.type == choice.key, () {
          if (widget.type != choice.key) widget.onType(choice.key);
        }),
    ]);
    final actions = Wrap(spacing: 8, runSpacing: 6, children: [
      _pill('${'search.filter'.i18n}${filterCount == 0 ? '' : ' ($filterCount)'}',
          filtersOpen || filterCount > 0, () => setState(() => filtersOpen = !filtersOpen), icon: Icons.tune_rounded),
      _pill('search.by-source'.i18n, bySource, () => setState(() => bySource = !bySource)),
    ]);
    final heading = Text('search.discover'.i18n, style: const TextStyle(
        color: Colors.white, fontSize: 32, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: -.8));
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (width > 580 * scale)
        Row(children: [Expanded(child: heading), actions])
      else ...[heading, const SizedBox(height: 10), actions],
      const SizedBox(height: 14),
      if (width >= 740 * scale)
        Row(children: [Expanded(child: types), const SizedBox(width: 12),
          SizedBox(width: (width * .30).clamp(235, 410).toDouble(), child: _search())])
      else ...[types, const SizedBox(height: 10), _search()],
    ]);
  }

  Widget _menu<T>(String label, T selected, Map<T, String> options, ValueChanged<T> change) =>
      PopupMenuButton<T>(
        tooltip: label, initialValue: selected, onSelected: change,
        itemBuilder: (_) => [for (final o in options.entries) CheckedPopupMenuItem<T>(
          value: o.key, checked: o.key == selected, child: Text(o.value))],
        child: Chip(label: Text('$label · ${options[selected] ?? selected}'),
            avatar: const Icon(Icons.expand_more, size: 16)),
      );

  void _setFilters(String? nextTag, int? nextYear) {
    if (tag == nextTag && year == nextYear) return;
    setState(() { tag = nextTag; year = nextYear; });
    widget.onFiltersChanged?.call((tag: nextTag, year: nextYear));
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Widget _filters(CatalogResults catalog, List<SearchResult> sources) {
    final choices = <String, String>{...catalog.tags};
    final years = <int>{...catalog.years};
    for (final source in sources) {
      final schema = source.nativeSchema;
      if (schema == null) continue;
      choices.addAll(DiscoverFilters.tags(schema));
      years.addAll(DiscoverFilters.years(schema));
    }
    final tags = choices.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    final orderedYears = years.toList()..sort((a,b) => b.compareTo(a));
    return Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(
      spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _menu<String>('search.tag'.i18n, tag ?? '', {
          '': 'search.any'.i18n, if (tag != null) tag!: choices[tag] ?? tag!,
          for (final item in tags) item.key: item.value,
        }, (v) => _setFilters(v.isEmpty ? null : v, year)),
        _menu<int>('search.year'.i18n, year ?? 0, {
          0: 'search.any'.i18n, if (year != null) year!: '$year',
          for (final y in orderedYears) y: '$y',
        }, (v) => _setFilters(tag, v == 0 ? null : v)),
        _menu<CatalogOrder>('search.sort'.i18n, order, {
          for (final value in CatalogOrder.values) value: 'search.${value.name}'.i18n,
        }, (v) => setState(() => order = v)),
        if (filterCount > 0) TextButton(onPressed: _reset, child: Text('search.reset'.i18n)),
      ],
    ));
  }

  void _reset() {
    setState(() => order = CatalogOrder.relevance);
    _setFilters(null, null);
  }

  Widget _grid(List<CatalogDisplayGroup> groups, SliverGridDelegate delegate) => SliverGrid(
    gridDelegate: delegate,
    delegate: SliverChildBuilderDelegate((context, index) {
      final group = groups[index];
      final first = group.matches.first;
      final art = group.matches.firstWhere((m) => PublicCoverRequest.url(m.item.cover) != null, orElse: () => first);
      final count = group.sourceCount;
      return DiscoverPoster(key: ValueKey((first.source.package, first.item.url)),
        title: first.item.title, cover: art.item.cover, headers: art.item.headers,
        paletteCache: _paletteCache, ambient: _ambient, lightingSession: _lightingSession,
        subtitle: count > 1
          ? '$count ${(group.possible ? 'search.possible-sources' : 'search.sources').i18n}'
          : first.source.name, onTap: () => _open(group));
    }, childCount: groups.length, addAutomaticKeepAlives: false),
  );

  @override
  Widget build(BuildContext context) {
    final changes = widget.accessChanges;
    if (changes == null) return _buildCatalog(context);
    return ValueListenableBuilder<int>(
      valueListenable: changes,
      builder: (context, _, child) => _buildCatalog(context),
    );
  }

  Widget _buildCatalog(BuildContext context) {
    final session = (widget.query, widget.type, tag, year, widget.accessChanges?.value);
    if (_lightingSession != session) {
      _lightingSession = session;
      _paletteCache.cancelPending();
      _ambient.reset();
    }
    final sources = widget.sources.where((source) => _allowed(source.runitme.extension)).toList();
    final catalog = _catalogCache.resolve(sources, widget.query, media: widget.cachedMedia,
      evidence: widget.localEvidence);
    final rows = catalog.select(tag: tag, year: year, order: order);
    if (!identical(_projectedRows, rows)) {
      _projectedRows = rows;
      _projection = CatalogProjection(rows, allTitles: catalog.titles);
    }
    final projection = _projection!;
    final activeFilters = tag != null || year != null;
    final nativeCount = sources.where((source) => source.nativeApplied.isNotEmpty &&
        (tag == null || source.nativeApplied.containsKey('genre')) &&
        (year == null || source.nativeApplied.containsKey('year'))).length;
    final hasMore = sources.any((source) => source.hasMore && source.error == null);
    final limited = sources.any((source) => source.endReason == DiscoverPageEnd.memoryLimit);
    final stalled = sources.where((source) => source.endReason == DiscoverPageEnd.repeatedPages)
        .map((source) => source.runitme.extension.name).toList();
    final busy = sources.any((s) => !s.completed);
    final failed = sources.where((s) => s.error != null).map((s) => s.runitme.extension.name);
    final sections = bySource ? projection.sections : const <String, List<CatalogDisplayGroup>>{};
    return Padding(
      padding: DiscoverGridLayout.panelPadding,
      child: DiscoverGlassPanel(ambient: _ambient, child: LayoutBuilder(
        builder: (context, box) {
          final layout = DiscoverGridLayout.resolve(box.maxWidth,
            textScaler: MediaQuery.textScalerOf(context));
          final inset = layout.inset;
          final width = layout.contentWidth;
          final delegate = layout.delegate;
          return CustomScrollView(controller: scroll, cacheExtent: DiscoverGridLayout.cacheExtent, slivers: [
            SliverPadding(padding: EdgeInsets.fromLTRB(inset, 18, inset, 16), sliver: SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _header(width),
                if (widget.onMetadataChanged != null &&
                    (widget.type == null || widget.type == ExtensionType.bangumi))
                  Padding(padding: const EdgeInsets.only(top: 8), child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Switch(value: widget.metadataEnabled, onChanged: widget.onMetadataChanged),
                      const SizedBox(width: 8),
                      Expanded(child: Text('search.metadata-opt-in'.i18n,
                        style: const TextStyle(color: _muted))),
                      if (widget.metadataLoading) const SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    ]),
                    Text('search.metadata-explanation'.i18n,
                      style: const TextStyle(color: _muted, fontSize: 12)),
                    if (widget.metadataFailed)
                      Row(children: [
                        Expanded(child: Text('search.metadata-unavailable'.i18n,
                          style: const TextStyle(color: _muted))),
                        TextButton(onPressed: widget.metadataLoading ? null : widget.onMetadataRetry,
                          child: Text('search.retry'.i18n)),
                      ]),
                  ])),
                if (filtersOpen || filterCount > 0) _filters(catalog, sources),
                if (activeFilters)
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                    nativeCount == 0 ? 'search.local-filter-scope'.i18n :
                      '$nativeCount/${sources.length} · ${'search.native-filter-scope'.i18n}',
                    style: const TextStyle(color: _muted, fontSize: 12))),
                if (order == CatalogOrder.popular)
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                    'search.relative-popularity'.i18n,
                    style: const TextStyle(color: _muted, fontSize: 12))),
                if (busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(minHeight: 2)),
                if (failed.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    Expanded(child: Text("${'search.unavailable'.i18n}: ${failed.join(', ')}",
                      style: const TextStyle(color: _muted))),
                    TextButton(onPressed: busy ? null : (widget.onRetry ?? widget.onMore),
                      child: Text('search.retry'.i18n)),
                  ])),
                if (limited)
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(
                    'search.result-limit'.i18n, style: const TextStyle(color: _muted))),
                if (stalled.isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(
                    "${'search.repeat-page-limit'.i18n}: ${stalled.join(', ')}",
                    style: const TextStyle(color: _muted))),
                if (rows.isNotEmpty && (order == CatalogOrder.popular && rows.every((r) => r.relativePopularity == null) ||
                    (order == CatalogOrder.newest || order == CatalogOrder.oldest) && rows.every((r) => r.releaseDate == null)))
                  Text('search.missing-sort'.i18n, style: const TextStyle(color: _muted)),
              ]),
            )),
            if (sources.isEmpty)
              SliverToBoxAdapter(child: SearchAllExtSearch(kw: widget.query, runtimeList: const [], onClickMore: (_) {}))
            else if (rows.isEmpty && !busy && !bySource)
              SliverToBoxAdapter(child: Center(child: Column(children: [
                Text((failed.isNotEmpty ? 'search.incomplete-results' :
                  activeFilters && (hasMore || limited) ? 'search.no-loaded-matches' : 'common.no-result').i18n,
                  style: const TextStyle(color: Colors.white)),
                if (filterCount > 0) TextButton(onPressed: _reset, child: Text('search.reset'.i18n)),
              ])))
            else if (!bySource)
              SliverPadding(padding: EdgeInsets.symmetric(horizontal: inset),
                sliver: _grid(projection.groups, delegate))
            else
              for (final source in sources) ...[
                  SliverPadding(padding: EdgeInsets.symmetric(horizontal: inset), sliver: SliverToBoxAdapter(
                    child: Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                      onPressed: () {
                         if (_allowed(source.runitme.extension)) widget.onSource(source.runitme.extension.package);
                       },
                      label: Text(source.runitme.extension.name), icon: const Icon(Icons.chevron_right))))),
                  if (sections[source.runitme.extension.package] case final groups?)
                    SliverPadding(padding: EdgeInsets.fromLTRB(inset, 0, inset, 12), sliver: _grid(groups, delegate))
                  else if (source.completed && source.error == null)
                    SliverPadding(padding: EdgeInsets.fromLTRB(inset + 12, 0, inset, 12),
                      sliver: SliverToBoxAdapter(child: Text('common.no-result'.i18n, style: const TextStyle(color: _muted)))),
                ],
            if (hasMore)
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(16),
                child: Center(child: OutlinedButton(onPressed: busy ? null : widget.onMore,
                  child: Text((activeFilters && rows.isEmpty ? 'search.more-filtered' : 'search.more').i18n))))),
          ]);
        },
      )),
    );
  }
}
