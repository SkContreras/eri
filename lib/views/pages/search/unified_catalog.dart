import 'package:jiruhub/data/providers/anilist_catalog.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/utils/catalog_labels.dart';
import 'anilist_grid.dart';
import 'discover_selection.dart';
import 'package:jiruhub/views/widgets/anilist_retry.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/views/pages/extension/extension_web_page.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/data/services/discover_pagination.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/artwork_palette.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/widgets/search/search_all_extension.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'catalog_results.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'discover_grid_layout.dart';
import 'discover_glass_theme.dart';
import 'discover_lighting.dart';
import 'discover_motion.dart';
import 'discover_source_section.dart';
import 'discover_effects.dart';

const _muted = DiscoverGlassTheme.muted;

class UnifiedCatalog extends StatefulWidget {
  const UnifiedCatalog({super.key, required this.sources, required this.query, required this.type,
    required this.controller, required this.onSearch, required this.onType, required this.onMore,
    required this.onSource, this.cachedMedia = const [],
    this.view, this.onViewChanged, this.loadPage = AnimeDiscovery.browse,
    this.canOpenSource, this.accessChanges, this.onRetry,
    this.localEvidence = const {}, this.metadataEnabled = false,
    this.metadataLoading = false, this.metadataFailed = false,
    this.onMetadataChanged, this.onMetadataRetry,
    this.filterSelection, this.onFiltersChanged, this.onOpenDetail,this.onOpenVerifiedDetail,
    this.preferredAnimeId, this.preferredMangaId,
    this.episodeEngineEnabled=false,this.onEpisodeEngineChanged,
    this.performanceProfile = HomePerformanceProfile.balanced,
    this.animationsEnabled = true, this.onPerformanceProfileChanged})
    : assert(view == null || onViewChanged != null);
  final DiscoverView? view;
  final void Function(DiscoverView, AniListWork?)? onViewChanged;
  final AniListLoader loadPage;
  final HomePerformanceProfile performanceProfile;
  final bool animationsEnabled;
  final ValueChanged<HomePerformanceProfile>? onPerformanceProfileChanged;
  final List<SearchResult> sources;
  final Iterable<Map<dynamic, dynamic>> cachedMedia;
  final Map<CatalogDestination, CatalogEvidence> localEvidence;
  final bool metadataEnabled, metadataLoading, metadataFailed;
  final ValueChanged<bool>? onMetadataChanged;
  final DiscoverFilterSelection? filterSelection;
  final ValueChanged<DiscoverFilterSelection>? onFiltersChanged;
  final Future<void> Function(CatalogMatch)? onOpenDetail;
  final Future<void> Function(CatalogMatch,SearchCatalogHint)? onOpenVerifiedDetail;
  final int? preferredAnimeId;
  final int? preferredMangaId;
  final bool episodeEngineEnabled;
  final ValueChanged<bool>? onEpisodeEngineChanged;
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

class _UnifiedCatalogState extends State<UnifiedCatalog> with WidgetsBindingObserver {
  bool _foreground = true;
  bool _tickerActive = true;
  bool get _catalogActive => _foreground && _tickerActive;
  DiscoverEffects get _effects => DiscoverEffects.fromProfile(widget.performanceProfile);
  bool get _paletteEnabled => _catalogActive && _effects.dynamicLighting;
  String? tag;
  int? year;
  CatalogOrder order = CatalogOrder.relevance;
  bool _bySource = false, filtersOpen = false, preferencesOpen = false;
  bool get bySource => widget.view?.bySource ?? _bySource;
  bool get _online => !bySource && widget.view?.section.online == true;
  String? status, season;
  bool get _spanish => Localizations.localeOf(context).languageCode == 'es';
  AniListFilter get _filter => (
    section: widget.view!.section, query: widget.query, id: widget.preferredAnimeId,
    genre: tag, year: year, order: order.name, status: status, season: season,
  );

  void _toggleSource() {
    final view = widget.view;
    if (view == null) {
      setState(() => _bySource = !bySource);
      return;
    }
    widget.onViewChanged!((section: view.section, bySource: !bySource), null);
  }

  Future<void> _selectWork(AniListWork item) async {
    if (_opening || !_online || !widget.metadataEnabled) return;
    if (item['type'] == 'MANGA') {
      final target = item['format'] == 'NOVEL' ? DiscoverSection.novel : DiscoverSection.comic;
      widget.onViewChanged!((section: target, bySource: false), item);
      return;
    }
    final filter = _filter;
    final access = widget.accessChanges?.value;
    bool current() => mounted && _online && widget.metadataEnabled && _foreground &&
        _filter == filter && access == widget.accessChanges?.value;
    _opening = true;
    try {
      await openDiscoveredAnime(context, item, current: current,
        onOpen: widget.onOpenVerifiedDetail,
        manualSearch: () => widget.onViewChanged!(
          (section: DiscoverSection.anime, bySource: true), item));
    } catch (_) {
      if (current()) await _showUnavailable('search.detail-load-failed'.i18n);
    } finally {
      _opening = false;
    }
  }
  final _collapsedSources = <String>{};
  bool _opening = false;
  final scroll = ScrollController();
  final _catalogCache = CatalogResultsCache();
  final _paletteCache = DiscoverPaletteCache(shareArtwork: true);
  final _ambient = DiscoverAmbientController();
  final _tint = ArtworkTint();
  Object? _lightingSession;
  List<CatalogTitle>? _projectedRows;
  CatalogProjection? _projection;
  int _bindingGeneration=-1;
  int? _accessGeneration;
  List<CatalogMedia>? _seriesMedia;
  Map<int, ({int root, String title})> _series = const {};
  Map<CatalogDestination, ({int root, int release, String title})> _bindings = const {};
  bool get _hasMetadataPreferences => widget.onMetadataChanged != null &&
      (_online || widget.type == null || widget.type == ExtensionType.bangumi);
  bool get _hasPreferences => _hasMetadataPreferences || widget.onPerformanceProfileChanged != null;
  int get filterCount => (status == null ? 0 : 1) + (season == null ? 0 : 1) +
      (tag == null ? 0 : 1) + (year == null ? 0 : 1) + (order == CatalogOrder.relevance ? 0 : 1);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    tag = widget.filterSelection?.tag;
    year = widget.filterSelection?.year;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerActive = TickerMode.valuesOf(context).enabled;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    setState(() => _foreground = foreground);
    if (!foreground) {
      _paletteCache.configure(capacity: 0, maxPending: 0);
      _ambient.reset();
    }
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
    if (!_hasPreferences) preferencesOpen = false;
    if (oldWidget.view != widget.view) {
      status = season = null;
      filtersOpen = false;
      order = CatalogOrder.relevance;
    }
    if (oldWidget.view != widget.view || oldWidget.type != widget.type || oldWidget.query != widget.query) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) scroll.jumpTo(0);
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    scroll.dispose();
    _paletteCache.dispose();
    _ambient.dispose();
    _tint.dispose();
    super.dispose();
  }

  bool _allowed(Extension source) =>
      widget.canOpenSource?.call(source.package) ?? !source.nsfw;

  bool _available(CatalogMatch match) =>
      _allowed(match.source) && DiscoverNavigation.valid(match.item.url) &&
      widget.sources.any((source) =>
        source.runitme.extension.package == match.source.package &&
        (source.result?.any((item) => item.url == match.item.url) ?? false));

  /// Resolve the displayed release first. Source rankings cannot turn a
  /// series cover into another season, even with an empty or partial query.
  int? _displayRelease(CatalogDisplayGroup group) {
    if (group.matches.first.source.type != ExtensionType.bangumi) return null;
    final wanted = widget.preferredAnimeId;
    if (wanted != null && wanted > 0) return wanted;
    final exact = group.exactReleaseFor(widget.query);
    if (exact != null) return exact;
    if (!group.verified) return null;
    final ids = group.matches.map(group.releaseFor).whereType<int>().toSet();
    if (ids.contains(group.canonicalRoot)) return group.canonicalRoot;
    return ids.isEmpty ? null : ids.reduce((a, b) => a < b ? a : b);
  }

  /// Use one decision for the hover cache and for navigation. Only navigation
  /// needs to recheck membership in the live results after access changes.
  ({CatalogMatch? target, String? error}) _select(
      CatalogDisplayGroup group, Iterable<CatalogMatch> available, int? release) {
    final preference = UnifiedCatalogStore.preference(
      group.canonicalRoot ?? (group.verified ? release : null),
    );
    final manual = !bySource && group.matches.first.source.type == ExtensionType.bangumi &&
        preference.mode == SourceMode.manual;
    CatalogMatch? best;
    var bestScore = double.negativeInfinity;
    var matched = false;
    for (final match in available) {
      if (release != null && group.releaseFor(match) != release) continue;
      if (!DiscoverNavigation.valid(match.item.url)) continue;
      matched = true;
      final source = match.source;
      if (manual && source.package != preference.package) continue;
      final observation = UnifiedCatalogStore.observation(source.package, source.version);
      final preferred = source.package == preference.package &&
          preference.mode == SourceMode.favorite;
      final score = SourceScore.evaluate(observation).value(preference.mode) +
          (preferred ? 2 : 0);
      if (best == null || score > bestScore ||
          (score == bestScore && _compareDestination(match, best) < 0)) {
        best = match;
        bestScore = score;
      }
    }
    if (best != null) return (target: best, error: null);
    final error = matched && manual ? 'search.manual-source-unavailable'
        : widget.preferredAnimeId != null ? 'search.release-mismatch'
        : 'detail.catalog-unavailable';
    return (target: null, error: error);
  }

  int _compareDestination(CatalogMatch a, CatalogMatch b) {
    final package = a.source.package.compareTo(b.source.package);
    return package != 0 ? package : a.item.url.compareTo(b.item.url);
  }

  Future<void> _open(CatalogDisplayGroup group) async {
    if (_opening || !mounted) return;
    final projection = _projection;
    if (projection == null) return;
    final current = bySource
        ? projection.sections.values.any((groups) => groups.contains(group))
        : projection.groups.contains(group);
    if (!current) return;
    // Membership in the current projection already proves this row was
    // present when built. Check each live source once, including revocations.
    final byPackage = {
      for (final source in widget.sources) source.runitme.extension.package: source,
    };
    final available = group.matches.where((match) {
      final source = byPackage[match.source.package];
      return source != null && identical(source.runitme.extension, match.source) &&
          _allowed(match.source) && DiscoverNavigation.valid(match.item.url) &&
          (source.result?.any((item) => identical(item, match.item)) ?? false);
    }).toList();
    if (available.isEmpty) return;
    _opening = true;
    try {
      final choice = _select(group, available, _displayRelease(group));
      final selected = choice.target;
      if (selected == null) {
        await _showUnavailable(choice.error!.i18n);
        return;
      }
      if (!mounted || !_available(selected)) return;
      final location = DiscoverNavigation.detailLocation(
        selected.source.package,
        selected.item.url,
      );
      if (location == null) return;
      final release = group.releaseFor(selected);
      final verifiedGroup = group.verified;
      final hint = SearchCatalogHint(
              source: selected.source,
              item: selected.item,
              releaseId: release,
              sourceIdentityConfirmed: release != null,
              rootId: group.canonicalRoot,
              alternatives: [
                if (!bySource && verifiedGroup)
                  for (final match in available)
                    if (match != selected &&
                        group.releaseFor(match) != null)
                      SearchCatalogHint(
                        source: match.source,
                        item: match.item,
                        releaseId: group.releaseFor(match)!,
                        rootId: group.canonicalRoot,
                      ),
              ],
            );
      final open = widget.onOpenDetail;
      if (release != null && widget.onOpenVerifiedDetail != null) {
        await widget.onOpenVerifiedDetail!(selected, hint);
      } else if (open != null) {
        await open(selected);
      } else {
        await DetailPage.open(context, package: selected.source.package,
            url: selected.item.url, hint: hint);
      }
    } finally {
      _opening = false;
    }
  }

  Future<void> _showUnavailable(String message) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text('common.close'.i18n)),
      ],
    ),
  );

  Widget _pill(String label, bool selected, VoidCallback action, {IconData? icon}) =>
      DiscoverMotionPill(label: label, selected: selected, onTap: action, icon: icon);

  Widget _search(ColorScheme scheme) => DecoratedBox(
    decoration: DiscoverGlassTheme.searchSurface,
    child: TextField(
    controller: widget.controller, textInputAction: TextInputAction.search,
    cursorColor: scheme.primary,
    onSubmitted: (value) => widget.onSearch(value.trim()),
    onChanged: (value) { if (value.isEmpty && widget.query.isNotEmpty) widget.onSearch(''); },
    style: const TextStyle(color: Colors.white),
    decoration: InputDecoration(
      hintText: (_online ? 'search.catalog-hint' : 'search.unified-hint').i18n, hintStyle: const TextStyle(color: _muted),
      prefixIcon: IconButton(tooltip: 'search.submit-query'.i18n,
        icon: const Icon(Icons.search_rounded, color: _muted, size: 21),
        onPressed: () => widget.onSearch(widget.controller.text.trim())),
      suffixIcon: ValueListenableBuilder<TextEditingValue>(valueListenable: widget.controller,
        builder: (context, value, _) => value.text.isEmpty ? const SizedBox.shrink() : IconButton(
          tooltip: 'search.clear-query'.i18n, icon: const Icon(Icons.close, size: 16),
          onPressed: () { widget.controller.clear(); widget.onSearch(''); },
        )),
      isDense: true, filled: false,
      prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      enabledBorder: DiscoverGlassTheme.searchBorder(),
      focusedBorder: DiscoverGlassTheme.searchBorder(focused: true, focusColor: scheme.primary),
    ),
  ));

  Widget _preferencesButton(ColorScheme scheme) => IconButton(
    tooltip: 'search.preferences'.i18n,
    isSelected: preferencesOpen,
    style: IconButton.styleFrom(
      backgroundColor: preferencesOpen ? scheme.primary.withValues(alpha: .22) : Colors.white.withValues(alpha: .05),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: preferencesOpen ? scheme.primary : Colors.white12)),
      minimumSize: const Size.square(44),
    ),
    onPressed: () => setState(() {
      preferencesOpen = !preferencesOpen;
      if (preferencesOpen) filtersOpen = false;
    }),
    icon: const Icon(Icons.tune_rounded, color: _muted, size: 19),
  );

  // Recolor only the controls when the highlighted poster changes. Keep the
  // result grid and the current search field mounted.
  Widget _themedControls(Widget controls) => ValueListenableBuilder<DiscoverLight>(
    valueListenable: _ambient,
    child: controls,
    builder: (context, light, child) {
      final host = Theme.of(context);
      final palette = _paletteEnabled && light != DiscoverArtworkColors.fallback
          ? SameeriPalette.fromArtwork(light.accent, light.alternate)
          : host.brightness == Brightness.dark
              ? SameeriPalette.inherited(context)
              : SameeriPalette.fromArtwork(DiscoverGlassTheme.cyan, DiscoverGlassTheme.pink);
      return Theme(data: palette.materialTheme(host), child: child!);
    },
  );

  Widget _header(double width, ColorScheme scheme, List<SearchResult> sources) {
    final packages = sources.map((s) => s.runitme.extension.package);
    final allCollapsed = bySource && packages.every(_collapsedSources.contains);
    final narrow = width < 530;
    final types = Wrap(spacing: narrow ? 5 : 8, runSpacing: 6, children: [
      if (!bySource && widget.view != null)
        for (final section in DiscoverSection.values)
          _pill(switch (section) {
            DiscoverSection.all => 'search.all'.i18n,
            DiscoverSection.anime => 'Anime',
            DiscoverSection.manga => 'Manga',
            DiscoverSection.comic => 'extension-type.comic'.i18n,
            DiscoverSection.novel => 'extension-type.novel'.i18n,
            DiscoverSection.movies => 'search.movies'.i18n,
          }, section == widget.view!.section, () {
            if (section != widget.view!.section) {
              widget.onViewChanged!((section: section, bySource: false), null);
            }
          })
      else for (final choice in const <ExtensionType?, String>{
        null: 'search.all', ExtensionType.bangumi: 'extension-type.video',
        ExtensionType.manga: 'extension-type.comic', ExtensionType.fikushon: 'extension-type.novel',
      }.entries)
        _pill(choice.value.i18n, widget.type == choice.key, () {
          if (widget.type != choice.key) widget.onType(choice.key);
        }),
    ]);
    final actions = Wrap(spacing: 8, runSpacing: 6, children: [
      if (sources.isNotEmpty || _online)
        _pill('extension.add-source.title'.i18n, false,
          () => chooseFirstSource(context, type: widget.type, query: widget.query),
          icon: Icons.add_rounded),
      _pill('${(_online && !narrow ? 'search.advanced':'search.filter').i18n}${filterCount == 0 ? '' : ' ($filterCount)'}',
          filtersOpen || filterCount > 0, () => setState(() {
            filtersOpen = !filtersOpen;
            if (filtersOpen) preferencesOpen = false;
          }), icon: Icons.filter_alt_outlined),
      if (bySource && sources.length > 1)
        _pill((allCollapsed ? 'search.expand-all' : 'search.collapse-all').i18n, false, () {
          setState(() {
            if (allCollapsed) {
              _collapsedSources.removeAll(packages);
            } else {
              _collapsedSources.addAll(packages);
            }
          });
        }, icon: allCollapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded),
      _pill('search.by-source'.i18n, bySource, _toggleSource,
        icon: Icons.layers_outlined),
    ]);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final desktop = width >= 920 * scale;
    final heading = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionHeading('search.discover'.i18n, compact: !desktop),
      if (widget.view != null && !narrow) Padding(padding: const EdgeInsets.only(top: 4),
        child: Text((_online ? 'search.catalog-subtitle' : 'search.sources-subtitle').i18n,
          style: const TextStyle(fontSize: 13, color: _muted))),
    ]);
    return Column(key: const ValueKey('discover-toolbar'),
      crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (desktop)
        Row(children: [
          Expanded(child: heading),
          const SizedBox(width: 16),
          SizedBox(width: (width * .36).clamp(280, 520).toDouble(), child: _search(scheme)),
          if (_hasPreferences) ...[const SizedBox(width: 10), _preferencesButton(scheme)],
        ])
      else ...[
        Row(children: [Expanded(child: heading),
          if (_hasPreferences) ...[const SizedBox(width: 8), _preferencesButton(scheme)]]),
        const SizedBox(height: 10),
        _search(scheme),
      ],
      SizedBox(height: !desktop ? 10 : 16),
      // Let each group take its natural width before wrapping either group.
      // The extra "collapse all" action also fits when the rail is expanded.
      SizedBox(width: double.infinity, child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12, runSpacing: 8,
        children: [types, actions],
      )),
    ]);
  }

  Widget _preferencePanel() => _controlSurface(
    key: const ValueKey('discover-preferences-panel'),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('search.preferences'.i18n, style: const TextStyle(
        color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
      if (widget.onPerformanceProfileChanged != null) ...[
        const SizedBox(height: 8),
        Text('search.performance-profile'.i18n, style: const TextStyle(
          color: Colors.white, fontWeight: FontWeight.w600)),
        DropdownButton<HomePerformanceProfile>(
          key: const ValueKey('discover-performance-profile'),
          isExpanded: true, value: widget.performanceProfile,
          dropdownColor: const Color(0xFF22243C),
          style: const TextStyle(color: Colors.white, fontSize: 14),
          items: [for (final profile in HomePerformanceProfile.values)
            DropdownMenuItem(value: profile, child: Text(
              'search.performance-${profile.name}'.i18n))],
          onChanged: (value) {
            if (value != null && value != widget.performanceProfile) {
              widget.onPerformanceProfileChanged?.call(value);
            }
          },
        ),
        Text('search.performance-${widget.performanceProfile.name}-description'.i18n,
          style: const TextStyle(color: _muted, fontSize: 12, height: 1.4)),
        Text('search.performance-shared'.i18n,
          style: const TextStyle(color: _muted, fontSize: 12)),
      ],
      if (widget.onEpisodeEngineChanged!=null&&(widget.type==null||widget.type==ExtensionType.bangumi)) ...[
        const SizedBox(height:4),
        Row(children:[
          Expanded(child:Text('search.unified-engine'.i18n,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w600))),
          Switch(key:const ValueKey('discover-episode-engine'),value:widget.episodeEngineEnabled,
            onChanged:widget.onEpisodeEngineChanged),
        ]),
        Text('search.unified-engine-explanation'.i18n,style:const TextStyle(color:_muted,fontSize:12,height:1.4)),
      ],
      if (_hasMetadataPreferences) ...[
        const SizedBox(height: 4),
        Row(children: [
          Expanded(child: Text('search.metadata-opt-in'.i18n,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
          Switch(value: widget.metadataEnabled, onChanged: widget.onMetadataChanged),
        ]),
        Text('search.metadata-explanation'.i18n,
          style: const TextStyle(color: _muted, fontSize: 12, height: 1.4)),
      ],
    ]),
  );

  Widget _controlSurface({Key? key, required Widget child}) => Container(
    key: key, margin: const EdgeInsets.only(top: 10),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Color(0x773B3457), Color(0x99202B40)]),
      border: Border.all(color: const Color(0x668F95BA)),
    ),
    child: child,
  );

  Widget _metadataStatus() => Padding(padding: const EdgeInsets.only(top: 6),
    child: Row(children: [
      if (widget.metadataLoading) ...[
        const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 8),
      ] else ...[
        const Icon(Icons.info_outline, color: _muted, size: 16), const SizedBox(width: 8),
      ],
      Expanded(child: widget.metadataFailed && !widget.metadataLoading
          ? AniListRetry(
              metadata: true, onRetry: widget.onMetadataRetry,
              message: 'search.metadata-unavailable', action: 'search.retry',
            )
          : Text('search.metadata-loading'.i18n,
              style: const TextStyle(color: _muted, fontSize: 12))),
    ]),
  );

  Widget _menu<T>(String label, T selected, Map<T, String> options, ValueChanged<T> change) =>
      PopupMenuButton<T>(
        tooltip: label, initialValue: selected, onSelected: change,
        itemBuilder: (_) => [for (final o in options.entries) CheckedPopupMenuItem<T>(
          value: o.key, checked: o.key == selected, child: Text(o.value))],
        color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF22243C) : null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0x19DDD4FE),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: Colors.white12),
          ),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (selected is CatalogOrder) ...[
                const Icon(Icons.swap_vert_rounded, size: 16, color: _muted),
                const SizedBox(width: 6),
              ],
              Flexible(child: !_online
                ? Text('$label · ${options[selected] ?? selected}', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white))
                : Text.rich(TextSpan(children: [
                TextSpan(text: '$label  ', style: const TextStyle(color: _muted)),
                TextSpan(text: options[selected] ?? '$selected',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ]), style: const TextStyle(color: Colors.white, fontSize: 13),
                  maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 7),
              const Icon(Icons.expand_more, size: 16, color: _muted),
            ]),
          )),
      );

  Widget _permission() => SliverToBoxAdapter(child: Center(child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 480),
    child: Padding(padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(children: [
        const Icon(Icons.auto_stories_outlined, size: 36),
        const SizedBox(height: 15),
        Text('search.metadata-explanation'.i18n, textAlign: TextAlign.center),
        const SizedBox(height: 14),
        Wrap(spacing: 10, alignment: WrapAlignment.center, children: [
          FilledButton(onPressed: () => widget.onMetadataChanged?.call(true),
            child: Text('search.enable-catalog'.i18n)),
          OutlinedButton(onPressed: _toggleSource, child: Text('search.by-source'.i18n)),
        ]),
      ]),
    ),
  )));

  Widget _catalogFilters() {
    final lastYear = DateTime.now().year + 2;
    final genres = [...AniListCatalog.genres]..sort((a,b) =>
      CatalogLabels.genre(a,_spanish).compareTo(CatalogLabels.genre(b,_spanish)));
    final any = 'search.any'.i18n;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Divider(height: 26, thickness: 1, color: Colors.white12),
      Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _menu<String>('search.tag'.i18n, tag ?? '', {
            '': any, for (final genre in genres) genre: CatalogLabels.genre(genre, _spanish),
          }, (v) => _setFilters(v.isEmpty ? null : v, year)),
          _menu<int>('search.year'.i18n, year ?? 0, {
            0: any, for (int y = lastYear; y >= 1900; y--) y: '$y',
          }, (v) => _setFilters(tag, v == 0 ? null : v)),
          _menu<CatalogOrder>('search.sort'.i18n, order, {
            for (final value in CatalogOrder.values) value: 'search.${value.name}'.i18n,
          }, (v) => setState(() => order = v)),
          if (filtersOpen || status != null)
            _menu<String>('search.status'.i18n, status ?? '', {
              '': any,
              for (final v in ['RELEASING', 'FINISHED', 'NOT_YET_RELEASED', 'HIATUS'])
                v: _spanish ? CatalogLabels.status(v, true) : 'search.$v'.i18n,
            }, (v) => setState(() => status = v.isEmpty ? null : v)),
          if (widget.view?.section != DiscoverSection.manga && (filtersOpen || season != null))
            _menu<String>('search.season'.i18n, season ?? '', {
              '': any, for (final v in ['WINTER','SPRING','SUMMER','FALL']) v: 'search.$v'.i18n,
            }, (v) => setState(() => season = v.isEmpty ? null : v)),
          if (filterCount > 0) TextButton(onPressed: _reset, child: Text('search.reset'.i18n)),
        ]),
    ]);
  }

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
    return _controlSurface(key: const ValueKey('discover-filters-panel'), child: Wrap(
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

  Widget _activeFilterSummary(CatalogResults catalog) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Wrap(spacing: 6, runSpacing: 4, children: [
      if (tag != null) _filterChip(catalog.tags[tag] ?? tag!, () => _setFilters(null, year)),
      if (year != null) _filterChip('$year', () => _setFilters(tag, null)),
      if (order != CatalogOrder.relevance)
        _filterChip('search.${order.name}'.i18n, () => setState(() => order = CatalogOrder.relevance)),
    ]),
  );

  Widget _filterChip(String text, VoidCallback remove) => InputChip(
    backgroundColor: const Color(0x882B3048),
    side: const BorderSide(color: Color(0x668F95BA)),
    label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white, fontSize: 12)),
    deleteIconColor: _muted, deleteButtonTooltipMessage: 'search.remove-filter'.i18n,
    onDeleted: remove,
  );

  void _reset() {
    setState(() {
      order = CatalogOrder.relevance;
      status = season = null;
    });
    _setFilters(null, null);
  }

  Widget _grid(List<CatalogDisplayGroup> groups, SliverGridDelegate delegate) => SliverGrid(
    gridDelegate: delegate,
    delegate: SliverChildBuilderDelegate((context, index) {
      final group = groups[index];
      final release = _displayRelease(group);
      final choice = _select(group, group.matches, release);
      final target = choice.target;
      final displayed = release == null
          ? group.matches
          : group.matches.where((row) => group.releaseFor(row) == release).toList();
      final matches = displayed.isEmpty ? group.matches : displayed;
      final first = target ?? matches.first;
      final art = matches.firstWhere((m) => PublicCoverRequest.url(m.item.cover) != null,
          orElse: () => first);
      final count = matches.map((m) => m.source.package).toSet().length;
      final title = release == group.canonicalRoot && displayed.isNotEmpty
          ? group.canonicalTitle ?? first.item.title : first.item.title;
      return MediaPoster(key: ValueKey((first.source.package, first.item.url)),
        detailTarget: target == null ? null : (target.source.package, target.item.url),
        title: title, cover: art.item.cover, headers: art.item.headers,
        paletteCache: _paletteEnabled ? _paletteCache : null,
        ambient: _paletteEnabled ? _ambient : null, lightingSession: _lightingSession,
        subtitle: count > 1
          ? '$count ${(group.verified ? 'search.sources' : 'search.possible-sources').i18n}'
          : first.source.name, onTap: () => _open(group));
    }, childCount: groups.length, addAutomaticKeepAlives: false),
  );

  Widget _sourceSection(SearchResult source, List<CatalogDisplayGroup>? groups,
      SliverGridDelegate delegate, double inset) {
    final extension = source.runitme.extension;
    final package = extension.package;
    return DiscoverSourceSection(
      key: ValueKey(package),
      package: package,
      name: extension.name,
      count: groups?.length ?? 0,
      inset: inset,
      expanded: !_collapsedSources.contains(package),
      toggle: () => setState(() {
        if (!_collapsedSources.remove(package)) _collapsedSources.add(package);
      }),
      open: () {
        if (_allowed(extension)) widget.onSource(package);
      },
      body: groups != null && groups.isNotEmpty
          ? SliverPadding(padding: EdgeInsets.fromLTRB(inset, 0, inset, 12), sliver: _grid(groups, delegate))
          : source.completed && source.error == null
              ? SliverToBoxAdapter(child: Padding(
                  padding: EdgeInsets.fromLTRB(inset + 12, 0, inset, 12),
                  child: Text('common.no-result'.i18n, style: const TextStyle(color: _muted))))
              : const SliverToBoxAdapter(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final changes = widget.accessChanges;
    // Route transitions and highlight changes update only the shell. The
    // potentially large catalog stays mounted as the listenable's child.
    return ValueListenableBuilder<DiscoverLight>(
      valueListenable: _ambient,
      builder: (context, light, child) {
        final current = ModalRoute.isCurrentOf(context) ?? true;
        _tint.show(current && _paletteEnabled && light != DiscoverArtworkColors.fallback
            ? SameeriPalette.fromArtwork(light.accent, light.alternate)
            : null);
        return child!;
      },
      child: ValueListenableBuilder<int>(
        valueListenable: UnifiedCatalogStore.changes,
        builder: (context, _, child) => changes == null ? _buildCatalog(context) :
          ValueListenableBuilder<int>(valueListenable: changes,
            builder: (context, _, child) => _buildCatalog(context)),
      ),
    );
  }

  Widget _buildCatalog(BuildContext context) {
    _paletteCache.configure(capacity: _paletteEnabled ? _effects.paletteCapacity : 0,
      maxPending: _paletteEnabled ? _effects.maxPendingPalettes : 0);
    final session = (widget.view, widget.query, widget.type, tag, year, order, status, season, widget.accessChanges?.value,
      widget.performanceProfile);
    if (_lightingSession != session) {
      _lightingSession = session;
      _paletteCache.cancelPending();
      _ambient.reset();
    }
    final sources = _online ? <SearchResult>[] : widget.sources.where((source) => _allowed(source.runitme.extension)).toList();
    final catalog = _catalogCache.resolve(sources, widget.query, media: widget.cachedMedia,
      evidence: widget.localEvidence, preferredAnimeId: widget.preferredAnimeId,
      preferredMangaId: widget.preferredMangaId);
    final rows = catalog.select(tag: tag, year: year, order: order);
    final bindingGeneration=UnifiedCatalogStore.changes.value;
    final access = widget.accessChanges?.value;
    final changed = _bindingGeneration != bindingGeneration || _accessGeneration != access;
    if (!identical(_projectedRows, rows) || changed) {
      final media = widget.cachedMedia.toList(growable: false);
      if (changed || !listEquals(_seriesMedia, media)) {
        _seriesMedia = media;
        _series = UnifiedCatalogStore.seriesIndex(media);
      }
      if (changed) _bindings = UnifiedCatalogStore.destinationIndex();
      _projectedRows = rows;
      _bindingGeneration = bindingGeneration;
      _accessGeneration = access;
      _projection = CatalogProjection(rows, allTitles: catalog.titles,
          series: _series, bindings: _bindings, localEvidence: widget.localEvidence);
    }
    final projection = _projection!;
    final activeFilters = tag != null || year != null;
    final nativeCount = sources.where((source) => source.nativeApplied.isNotEmpty &&
        (tag == null || source.nativeApplied.containsKey('genre')) &&
        (year == null || source.nativeApplied.containsKey('year'))).length;
    final hasMore = sources.any((source) => source.hasMore && source.error == null);
    final canLoadMore = sources.any((source) => source.canLoadMore);
    final canRetry = sources.any((source) => source.canRetry);
    final limited = sources.any((source) => source.endReason == DiscoverPageEnd.memoryLimit);
    final stalled = sources.where((source) => source.endReason == DiscoverPageEnd.repeatedPages)
        .map((source) => source.runitme.extension.name).toList();
    final busy = sources.any((s) => !s.completed);
    final failed = sources.where((s) => s.error != null).map((s) => s.runitme.extension.name);
    final sections = bySource ? projection.sections : const <String, List<CatalogDisplayGroup>>{};
    return DiscoverEffectsScope(effects: _effects, active: _catalogActive,
      animations: widget.animationsEnabled,
      child: DiscoverGlassPanel(ambient: _ambient, child: Padding(
        padding: _online ? EdgeInsets.zero : DiscoverGridLayout.panelPadding,
        child: LayoutBuilder(
        builder: (context, box) {
          final layout = DiscoverGridLayout.resolve(box.maxWidth,
            preferredColumns: CatalogDensity.of(context), textScaler: MediaQuery.textScalerOf(context));
          final inset = layout.inset;
          final width = layout.contentWidth;
          final delegate = layout.delegate;
          return CustomScrollView(controller: scroll, scrollCacheExtent: ScrollCacheExtent.pixels(_effects.cacheExtent), slivers: [
            SliverPadding(padding: EdgeInsets.fromLTRB(inset, 15, inset, 15), sliver: SliverToBoxAdapter(
              child: _themedControls(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Builder(builder: (context) => _header(width, Theme.of(context).colorScheme, sources)),
                if (_hasPreferences && preferencesOpen) _preferencePanel(),
                if (widget.onEpisodeEngineChanged!=null&&!widget.episodeEngineEnabled&&
                    (widget.type==null||widget.type==ExtensionType.bangumi))
                  Padding(padding:const EdgeInsets.only(top:6),child:Row(children:[
                    Expanded(child:Text('search.unified-engine-disabled'.i18n,style:const TextStyle(color:_muted,fontSize:12))),
                    TextButton(onPressed:()=>widget.onEpisodeEngineChanged!(true),child:Text('search.unified-engine-enable'.i18n)),
                  ])),
                if (!_online && _hasMetadataPreferences && widget.metadataEnabled &&
                    (widget.metadataLoading || widget.metadataFailed)) _metadataStatus(),
                if (_online) _catalogFilters()
                else if (filtersOpen) _filters(catalog, sources)
                else if (filterCount > 0) _activeFilterSummary(catalog),
                if (!_online && activeFilters)
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                    nativeCount == 0 ? 'search.local-filter-scope'.i18n :
                      '$nativeCount/${sources.length} · ${'search.native-filter-scope'.i18n}',
                    style: const TextStyle(color: _muted, fontSize: 12))),
                if (!_online && order == CatalogOrder.popular)
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                    'search.relative-popularity'.i18n,
                    style: const TextStyle(color: _muted, fontSize: 12))),
                if (busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(minHeight: 2)),
                if (failed.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8),
                  child: Row(children: [
                    Expanded(child: Text("${'search.unavailable'.i18n}: ${failed.join(', ')}",
                      style: const TextStyle(color: _muted))),
                    TextButton(onPressed: canRetry ? (widget.onRetry ?? widget.onMore) : null,
                      child: Text('search.retry'.i18n)),
                  ])),
                if (failed.isNotEmpty && EpisodeEngines.supported)
                  Wrap(spacing: 8, children: [
                    for (final source in sources)
                      if (source.error != null && _allowed(source.runitme.extension) &&
                          extensionDocument(source.runitme.extension.webSite) != null)
                        TextButton.icon(icon: const Icon(Icons.public, size: 16),
                          label: Text('${source.runitme.extension.name} · Web'),
                          onPressed: () {
                            if (_allowed(source.runitme.extension)) {
                              openExtensionWeb(context, source.runitme.extension.package, query: widget.query);
                            }
                          }),
                  ]),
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
              ])),
            )),
            if (_online)
              SliverPadding(padding: EdgeInsets.symmetric(horizontal: inset),
                sliver: !widget.metadataEnabled ? _permission() : AniListGrid(
                  filter: _filter, load: widget.loadPage, onSelect: _selectWork,
                  delegate: delegate, active: _catalogActive && (ModalRoute.isCurrentOf(context) ?? true),
                  palette: _paletteEnabled ? _paletteCache : null,
                  ambient: _paletteEnabled ? _ambient : null, session: _lightingSession,
                ))
            else if (sources.isEmpty)
              SliverToBoxAdapter(child: SearchAllExtSearch(kw: widget.query, type: widget.type, runtimeList: const [], onClickMore: (_) {}))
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
              for (final source in sources)
                _sourceSection(source, sections[source.runitme.extension.package], delegate, inset),
            if (hasMore)
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(16),
                child: Center(child: OutlinedButton(onPressed: canLoadMore ? widget.onMore : null,
                  child: Text((activeFilters && rows.isEmpty ? 'search.more-filtered' : 'search.more').i18n))))),
          ]);
        },
      ))),
    );
  }
}
