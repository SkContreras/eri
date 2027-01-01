import 'package:jiruhub/services/reader/reader_union.dart';
import 'package:jiruhub/data/providers/anilist_catalog.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/services/reader/reader_discovery.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/utils/catalog_labels.dart';
import 'anilist_grid.dart';
import 'discover_selection.dart';
import 'package:jiruhub/views/widgets/anilist_retry.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/views/tv/tv_search.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/pages/extension/extension_web_page.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/views/widgets/shell/section_heading.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/data/services/discover_cover.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/data/services/search_catalog_hint.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/data/services/discover_pagination.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/artwork_palette.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/pages/detail_page.dart';
import 'package:jiruhub/views/widgets/search/search_all_extension.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'catalog_results.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';
import 'discover_grid_layout.dart';
import 'discover_filter_panel.dart';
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
  final ValueChanged<({ExtensionType? type, DiscoverFilterSelection filters})> onType;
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

  DiscoverCancellation? _animeLookup;
  Future<void> _selectWork(AniListWork item) async {
    if ((_opening && _animeLookup == null) || !_online || !widget.metadataEnabled) return;
    _animeLookup?.cancel();
    final lookup = DiscoverCancellation();
    setState(() => _animeLookup = item['type'] == 'MANGA' ? null : lookup);
    final filter = _filter;
    final access = widget.accessChanges?.value;
    bool current() => mounted && !lookup.cancelled && _online && widget.metadataEnabled && _foreground &&
        _filter == filter && access == widget.accessChanges?.value;
    _opening = true;
    try {
      if (item['type'] == 'MANGA') {
        await _openReader(item, current);
        return;
      }
      await openDiscoveredAnime(context, item, current: current,
        lookup: lookup,
        onResolved: () {
          if (mounted && identical(lookup, _animeLookup)) setState(() => _animeLookup = null);
        },
        onOpen: widget.onOpenVerifiedDetail,
        manualSearch: () => widget.onViewChanged!(
          (section: DiscoverSection.anime, bySource: true), item));
    } catch (_) {
      if (current()) await _showUnavailable('search.detail-load-failed'.i18n);
    } finally {
      if (!lookup.cancelled) {
        _opening = false;
        if (mounted && _animeLookup != null) setState(() => _animeLookup = null);
      }
    }
  }
  bool _findingBook = false;
  final _bookCache = <String,({DateTime until,ReaderPlan plan,List<Extension> sources})>{};

  Future<void> _openReader(AniListWork work, bool Function() current) async {
    final novel = work['format'] == 'NOVEL';
    final type = novel ? ExtensionType.fikushon : ExtensionType.manga;
    final title = AniListCatalog.title(work);
    final sources = ExtensionUtils.runtimes.values.where((r) =>
        r.isAvailable && r.extension.type == type && !r.extension.nsfw &&
        _allowed(r.extension)).toList();
    bool live(Extension source) {
      final runtime = ExtensionUtils.runtimes[source.package];
      return runtime != null && runtime.isAvailable &&
          identical(runtime.extension, source) && _allowed(source);
    }
    final options = <CatalogMatch>[];
    final language = Localizations.localeOf(context).languageCode;
    final variants = <String>{title,
      if(work['title'] is Map)...(work['title'] as Map).values.whereType<String>(),
      if(work['synonyms'] is List)...(work['synonyms'] as List).whereType<String>(),
    }.where((v)=>v.trim().isNotEmpty).take(6).toList();
    final key='${work['id']}:$language';
    final cached=_bookCache[key];
    final active=sources.map((r)=>r.extension).toList();
    ReaderPlan? plan;
    if(cached!=null && cached.until.isAfter(DateTime.now()) &&
       active.length==cached.sources.length && cached.sources.every(live)){
      plan=cached.plan;
    }
    if(plan==null){
    setState(() => _findingBook = true);
    try {
      final race=ReadingRace(language);
      var navigated=false;
      bool allowed(Extension e)=>mounted && _online && widget.metadataEnabled && (navigated||current()) && live(e);
      final matched=<String>{};
      Future<void> search(Extension ext,List<String> terms,AniListWork target)async{
        final runtime=ExtensionUtils.runtimes[ext.package];
        if(runtime==null)return;
        final until=DateTime.now().add(const Duration(seconds:7));
        for(final term in terms){
          if(!allowed(ext)||matched.contains(ext.package))return;
          final left=until.difference(DateTime.now());
          if(left.isNegative)return;
          try{
            final rows=await runtime.search(term,1).timeout(left);
            if(!allowed(ext))return;
            final found=readerMatches(target,rows);
            if(found.isEmpty)continue;
            if(!matched.add(ext.package))return;
            final hits=[for(final row in found)(source:ext,item:row)];
            if(!navigated)options.addAll(hits);
            if(!novel && hits.length==1){
              await inspectEditions(hits,language,allowed,workId:work['id'] as int?,ready:race.add);
            }
            return;
          }catch(_){return;}
        }
      }
      Future<void> lookup(Extension ext)async{
        await search(ext,variants,work);
        if (isStoreEdition) return;
        if(novel||language!='es'||ext.package!='mangadex.org'||!allowed(ext))return;
        final dex=options.where((m)=>m.source==ext&&m.item.anilistId==work['id']).firstOrNull;
        if(dex==null||work['id'] is! int)return;
        final extra=await AnimeDiscovery.readerSpanishNames(dex.item.url,work['id'] as int);
        final aliases=extra.where((v)=>!variants.contains(v)).toList();
        if(aliases.isEmpty||!allowed(ext))return;
        final enriched={...work,'synonyms':[...?work['synonyms'] as List?,...aliases]};
        await Future.wait(active.where((s)=>s.lang.startsWith('es')&&!matched.contains(s.package)).map((s)=>search(s,aliases,enriched)));
      }
      final all=Future.wait(active.map(lookup)).then<void>((_){});
      plan=await race.run(all,live);
      navigated=plan!=null;
      if(!current())return;
      if(plan!=null){
        if(_bookCache.length>=8)_bookCache.remove(_bookCache.keys.first);
        _bookCache[key]=(until:DateTime.now().add(const Duration(minutes:2)),plan:plan,sources:active);
      }
    } finally {
      if(mounted)setState(()=>_findingBook=false);
    }
    }
    if(!mounted||!current()||ModalRoute.of(context)?.isCurrent==false)return;
    options.removeWhere((m)=>!live(m.source));
    options.sort((a,b)=>a.source.name.compareTo(b.source.name));
    CatalogMatch? chosen;
    if(plan!=null){
      chosen=plan.primary.hit;
    }else if(options.length==1){
      chosen=options.single;
    }else{
      final choice = await showDialog<int>(context: context, builder: (ctx) =>
        SimpleDialog(title: Text(title), children: [
          Padding(padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Text(options.isNotEmpty ? 'Elige una edición' :
              sources.isEmpty ? 'Falta una extensión de lectura compatible.' :
              'No se encontró una coincidencia segura en tus fuentes.')),
          for (var i=0; i<options.length; i++)
            ListTile(title: Text(options[i].item.title),
              subtitle: Text([options[i].source.name, if (options[i].item.releaseDate != null) options[i].item.releaseDate!].join(' · ')),
              onTap: () => Navigator.pop(ctx, i)),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, -1),
            child: const Text('Buscar por título en mis fuentes')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx),
            child: const Text('Cerrar')),
        ]));
      if (!current() || choice == null) return;
      if (choice == -1) {
        widget.onViewChanged!((section: novel ? DiscoverSection.novel : DiscoverSection.comic,
            bySource: true), work);
        return;
      }
      chosen = options[choice];
    }
    if (!mounted || !live(chosen.source)) return;
    final hint = SearchCatalogHint(source: chosen.source, item: chosen.item,
        readerPlan:plan,readerMal:work['idMal'] as int?,
        readerCover:work['coverImage'] is Map ? ExtensionDetail.readOptionalText(work['coverImage']['extraLarge']??work['coverImage']['large']):null,
        readerBanner: ExtensionDetail.readOptionalText(work['bannerImage']));
    if (widget.onOpenVerifiedDetail != null) {
      await widget.onOpenVerifiedDetail!(chosen, hint);
    } else if (widget.onOpenDetail != null) {
      await widget.onOpenDetail!(chosen);
    } else {
      await DetailPage.open(context, package: chosen.source.package, url: chosen.item.url, hint: hint);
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
  CatalogFilters get _currentFilters => (type: widget.type, tag: tag, year: year, order: order);
  int get filterCount => (_online ? ((status == null ? 0 : 1) + (season == null ? 0 : 1)) : (widget.type == null ? 0 : 1)) + (tag == null ? 0 : 1) +
      (year == null ? 0 : 1) + (order == CatalogOrder.relevance ? 0 : 1);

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
    _animeLookup?.cancel();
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
      if(!bySource && widget.metadataEnabled && available.every((m)=>m.source.type==ExtensionType.manga&&!m.source.nsfw)){
        final first=available.first.item;
        final art=await AnimeDiscovery.readerArt(first.title,first.anilistId).catchError((_)=>null);
        if(!mounted||!_online||!_foreground)return;
        if(art!=null && readerMatches(art,[first]).isNotEmpty){
          await _openReader(art,()=>mounted&&_online&&_foreground&&widget.metadataEnabled&&_available(available.first));
          return;
        }
      }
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

  Widget _pill(String label, bool selected, VoidCallback action) =>
      DiscoverMotionPill(label: label, selected: selected, onTap: action);

  Widget _search(ColorScheme scheme) => isTvEdition
      ? TvSearch(controller:widget.controller,onSearch:widget.onSearch)
      : DecoratedBox(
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

  Widget _header(BuildContext context, double width, CatalogResults catalog,
      List<SearchResult> sources) {
    final scheme = Theme.of(context).colorScheme;
    final packages = sources.map((s) => s.runitme.extension.package);
    final allCollapsed = bySource && packages.every(_collapsedSources.contains);
    final narrow = width < 530;
    final types = Wrap(spacing: narrow ? 5 : 8, runSpacing: 6, children: [
      if (widget.view != null && !bySource)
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
    ]);
    final addSource = DiscoverMotionPill(
      label: 'extension.add-source.title'.i18n, selected: false,
      onTap: () => chooseFirstSource(context, type: widget.type, query: widget.query),
      icon: Icons.add_rounded,
    );
    final filter = DiscoverMotionPill(
      label: '${(_online && !narrow ? 'search.advanced' : 'search.filter').i18n}${filterCount == 0 ? '' : ' ($filterCount)'}',
      selected: filtersOpen || filterCount > 0, onTap: () {
        if (!_online) {
          _showFilters(context, catalog, sources);
          return;
        }
        setState(() {
          filtersOpen = !filtersOpen;
          if (filtersOpen) preferencesOpen = false;
        });
      },
      accent: true,
      icon: Icons.tune_rounded,
    );
    final grouping = DiscoverMotionPill(
      label: 'search.by-source'.i18n, selected: bySource,
      onTap: _toggleSource, icon: Icons.layers_outlined);
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(.84, double.infinity);
    final desktop = width >= 1120 * scale;
    final heading = SectionHeading('search.discover'.i18n, compact: !desktop);
    // Bound long translations and let each pill wrap its own label. The search
    // field takes all the remaining space, including when there are no sources.
    Widget action(Widget child, double fraction) => ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width * fraction),
      child: child,
    );
    final actions = <Widget>[
      if (sources.isNotEmpty || _online) ...[action(addSource, .22), const SizedBox(width: 8)],
      action(filter, .15),
      const SizedBox(width: 8),
      action(grouping, .17),
    ];
    return Column(key: const ValueKey('discover-toolbar'),
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (desktop)
          Row(children: [
            SizedBox(width: width * .18, child: heading),
            const SizedBox(width: 16),
            Expanded(child: _search(scheme)),
            const SizedBox(width: 12),
            ...actions,
            if (_hasPreferences) ...[const SizedBox(width: 8), _preferencesButton(scheme)],
          ])
        else ...[
          Row(children: [Expanded(child: heading),
            if (_hasPreferences) ...[const SizedBox(width: 8), _preferencesButton(scheme)]]),
          const SizedBox(height: 10),
          if (width >= 860 * scale)
            Row(children: [Expanded(child: _search(scheme)), const SizedBox(width: 10),
              ...actions])
          else ...[
            _search(scheme),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 6, children: [if (sources.isNotEmpty || _online) addSource, filter, grouping]),
          ],
        ],
        if (widget.view != null && !bySource) ...[
          if (!narrow) Padding(padding: const EdgeInsets.only(top: 6),
            child: Text((_online ? 'search.catalog-subtitle' : 'search.sources-subtitle').i18n,
              style: const TextStyle(fontSize: 13, color: _muted))),
          const SizedBox(height: 10),
          types,
        ],
        if (bySource && sources.length > 1)
          Align(alignment: Alignment.centerRight, child: TextButton.icon(
            onPressed: () => setState(() {
              if (allCollapsed) {
                _collapsedSources.removeAll(packages);
              } else {
                _collapsedSources.addAll(packages);
              }
            }),
            icon: Icon(allCollapsed ? Icons.unfold_more_rounded : Icons.unfold_less_rounded, size: 17),
            label: Text((allCollapsed ? 'search.expand-all' : 'search.collapse-all').i18n),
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

  Future<void> _showFilters(BuildContext context, CatalogResults catalog,
      List<SearchResult> sources) async {
    if (preferencesOpen) setState(() => preferencesOpen = false);
    final tags = <String, String>{...catalog.tags};
    final years = <int>{...catalog.years};
    for (final source in sources) {
      final schema = source.nativeSchema;
      if (schema == null) continue;
      tags.addAll(DiscoverFilters.tags(schema));
      years.addAll(DiscoverFilters.years(schema));
    }
    final initial = _currentFilters;
    final query = widget.query;
    final access = widget.accessChanges?.value;
    final selection = await showDialog<CatalogFilters>(
      context: context,
      barrierColor: const Color(0x99070812),
      animationStyle: DiscoverMotion.enabled(context) ? null : AnimationStyle.noAnimation,
      builder: (_) => DiscoverFilterPanel(
        key: const ValueKey('discover-filters-panel'),
        initial: initial, tags: tags, years: years,
      ),
    );
    if (!mounted || _online || selection == null || _currentFilters != initial ||
        widget.query != query || widget.accessChanges?.value != access) {
      return;
    }
    _apply(selection);
  }

  void _apply(CatalogFilters next) {
    if (next == _currentFilters) return;
    final changedType = widget.type != next.type;
    final changedFacets = tag != next.tag || year != next.year;
    setState(() {
      tag = next.tag;
      year = next.year;
      order = next.order;
    });
    final selection = (tag: tag, year: year);
    if (changedType) {
      widget.onType((type: next.type, filters: selection));
    } else if (changedFacets) {
      widget.onFiltersChanged?.call(selection);
    }
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void _reset() {
    if (!_online) {
      _apply(defaultCatalogFilters);
      return;
    }
    setState(() {
      status = season = null;
      order = CatalogOrder.relevance;
    });
    _setFilters(null, null);
  }

  Widget _activeFilterSummary(CatalogResults catalog, String scope) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (widget.type != null)
        _filterChip(contentTypeLabel(widget.type),
          () => _apply((type: null, tag: tag, year: year, order: order))),
      if (tag != null) _filterChip(catalog.tags[tag] ?? tag!,
        () => _apply((type: widget.type, tag: null, year: year, order: order))),
      if (year != null) _filterChip('$year',
        () => _apply((type: widget.type, tag: tag, year: null, order: order))),
      if (order != CatalogOrder.relevance)
        _filterChip('search.${order.name}'.i18n,
          () => _apply((type: widget.type, tag: tag, year: year, order: CatalogOrder.relevance))),
      if (filterCount > 1) TextButton(onPressed: _reset, child: Text('search.reset'.i18n)),
      if (scope.isNotEmpty)
        Tooltip(message: scope, triggerMode: TooltipTriggerMode.tap,
          child: Builder(builder: (context) => IconButton(
            onPressed: () => context.findAncestorStateOfType<TooltipState>()?.ensureTooltipVisible(),
            icon: const Icon(Icons.info_outline_rounded, size: 18, color: _muted)))),
    ]),
  );

  Widget _filterChip(String text, VoidCallback remove) => InputChip(
    backgroundColor: const Color(0x5511182C),
    side: const BorderSide(color: Colors.white24),
    label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white, fontSize: 13)),
    deleteIcon: const Icon(Icons.close_rounded, size: 16),
    deleteIconColor: _muted, deleteButtonTooltipMessage: 'search.remove-filter'.i18n,
    onDeleted: remove,
  );

  Widget _grid(List<CatalogDisplayGroup> groups, DiscoverGridLayout layout) {
    const frame = 2 * DiscoverGlassTheme.posterInset;
    final pixels = DiscoverThumbnail.decodeSize(
      Size(layout.cardWidth - frame, layout.cardHeight - frame),
      MediaQuery.devicePixelRatioOf(context), effects: _effects,
    );
    return SliverGrid(
      gridDelegate: layout.delegate,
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
        final verified = group.releaseFor(first);
        // A visual group can contain different seasons or possible matches.
        // Only share alternatives between verified copies of this release.
        final art = DiscoverCover.select(
          [
            first.item,
            if (verified != null)
              for (final match in matches)
                if (match != first && group.releaseFor(match) == verified) match.item,
          ],
          pixelWidth: pixels.width,
          economy: _effects == DiscoverEffects.economy,
          verifiedCover: widget.metadataEnabled && verified != null
              ? _catalogCache.coverFor(verified) : null,
        );
        final count = matches.map((m) => m.source.package).toSet().length;
        final title = release == group.canonicalRoot && displayed.isNotEmpty
            ? group.canonicalTitle ?? first.item.title : first.item.title;
        return MediaPoster(key: ValueKey((first.source.package, first.item.url)),
          detailTarget: target == null ? null : (target.source.package, target.item.url),
          title: title, cover: art?.primary.url, headers: art?.primary.headers,
          fallbackCover: art?.fallback,
          paletteCache: _paletteEnabled ? _paletteCache : null,
          ambient: _paletteEnabled ? _ambient : null, lightingSession: _lightingSession,
          subtitle: count > 1
            ? '$count ${(group.verified ? 'search.sources' : 'search.possible-sources').i18n}'
            : first.source.name, onTap: () => _open(group));
      }, childCount: groups.length, addAutomaticKeepAlives: false),
    );
  }

  Widget _sourceSection(SearchResult source, List<CatalogDisplayGroup>? groups,
      DiscoverGridLayout layout) {
    final inset = layout.inset;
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
          ? SliverPadding(padding: EdgeInsets.fromLTRB(inset, 0, inset, 12), sliver: _grid(groups, layout))
          : source.completed && source.error == null
              ? SliverToBoxAdapter(child: Padding(
                  padding: EdgeInsets.fromLTRB(inset + 12, 0, inset, 12),
                  child: Text('common.no-result'.i18n, style: const TextStyle(color: _muted))))
              : source.error != null && EpisodeEngines.supported &&
                  extensionDocument(extension.webSite) != null
                ? SliverToBoxAdapter(child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset + 12),
                    child: Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                      icon: const Icon(Icons.public, size: 16),
                      label: Text('${extension.name} · Web'),
                      onPressed: () {
                        if (_allowed(extension)) openExtensionWeb(context, package, query: widget.query);
                      },
                    )),
                  ))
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
        return Stack(fit: StackFit.expand, children: [
          child!,
          if (_findingBook || _animeLookup != null)
            Positioned(top: 0, left: 0, right: 0,
              child: IgnorePointer(child: LinearProgressIndicator(minHeight: 2,
                color: light.accent, backgroundColor: light.accent.withValues(alpha: .14),
                semanticsLabel: _findingBook ? 'Buscando la edición en tus fuentes' : 'search.verifying'.i18n))),
        ]);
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
    final allFailed = sources.isNotEmpty && sources.every((s) => s.error != null);
    final scope = [
      if (activeFilters)
        nativeCount == 0 ? 'search.local-filter-scope'.i18n :
          '$nativeCount/${sources.length} · ${'search.native-filter-scope'.i18n}',
      if (order == CatalogOrder.popular) 'search.relative-popularity'.i18n,
    ].join('\n');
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
          return CustomScrollView(controller: scroll, scrollCacheExtent: ScrollCacheExtent.pixels(_effects.cacheExtent), slivers: [
            SliverPadding(padding: EdgeInsets.fromLTRB(inset, 15, inset, 15), sliver: SliverToBoxAdapter(
              child: _themedControls(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Builder(builder: (context) => _header(context, width, catalog, sources)),
                if (_hasPreferences && preferencesOpen) _preferencePanel(),
                if (widget.onEpisodeEngineChanged!=null&&!widget.episodeEngineEnabled&&
                    (widget.type==null||widget.type==ExtensionType.bangumi))
                  Padding(padding:const EdgeInsets.only(top:6),child:Row(children:[
                    Expanded(child:Text('search.unified-engine-disabled'.i18n,style:const TextStyle(color:_muted,fontSize:12))),
                    TextButton(onPressed:()=>widget.onEpisodeEngineChanged!(true),child:Text('search.unified-engine-enable'.i18n)),
                  ])),
                if (!_online && preferencesOpen && _hasMetadataPreferences && widget.metadataEnabled &&
                    (widget.metadataLoading || widget.metadataFailed)) _metadataStatus(),
                if (_online) _catalogFilters()
                else if (filterCount > 0) _activeFilterSummary(catalog, scope),
                if (busy) const Padding(padding: EdgeInsets.only(top: 10),
                  child: LinearProgressIndicator(minHeight: 2)),
                if (bySource && canRetry)
                  TextButton.icon(onPressed: widget.onRetry ?? widget.onMore,
                    icon: const Icon(Icons.refresh_rounded, size: 17), label: Text('search.retry'.i18n)),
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
                  delegate: layout.delegate, active: _catalogActive && (ModalRoute.isCurrentOf(context) ?? true),
                  palette: _paletteEnabled ? _paletteCache : null,
                  ambient: _paletteEnabled ? _ambient : null, session: _lightingSession,
                ))
            else if (sources.isEmpty)
              SliverToBoxAdapter(child: SearchAllExtSearch(kw: widget.query, type: widget.type, runtimeList: const [], onClickMore: (_) {}))
            else if (rows.isEmpty && !busy && !bySource)
              SliverToBoxAdapter(child: Center(child: Column(children: [
                Text((allFailed ? 'search.incomplete-results' :
                  activeFilters && (hasMore || limited) ? 'search.no-loaded-matches' : 'common.no-result').i18n,
                  style: const TextStyle(color: Colors.white)),
                if (canRetry) TextButton.icon(onPressed: widget.onRetry ?? widget.onMore,
                  icon: const Icon(Icons.refresh_rounded, size: 17), label: Text('search.retry'.i18n)),
                if (filterCount == 1) TextButton(onPressed: _reset, child: Text('search.reset'.i18n)),
              ])))
            else if (!bySource)
              SliverPadding(padding: EdgeInsets.symmetric(horizontal: inset),
                sliver: _grid(projection.groups, layout))
            else
              for (final source in sources)
                _sourceSection(source, sections[source.runitme.extension.package], layout),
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
