import 'package:jiruhub/edition.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/providers/anilist_catalog.dart';
import 'package:jiruhub/data/services/discover_metadata_controller.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/router/catalog_navigation.dart';
import 'package:jiruhub/router/router.dart';
import 'extension_searcher_page.dart';
import 'unified_catalog.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initialQuery, this.initialType, this.initialMediaId, this.searchRevision = 0});
  final int searchRevision;
  final String? initialQuery;
  final ExtensionType? initialType;
  final int? initialMediaId;

  static Future<void> openWork(String title, {required ExtensionType type, int? mediaId}) async {
    if (Platform.isAndroid) {
      await Get.to<void>(() => SearchPage(initialQuery: title,
        initialType: type, initialMediaId: mediaId));
    } else {
      await pushCatalogPage(router,
          DiscoverNavigation.searchLocation(title, type: type, mediaId: mediaId));
    }
  }

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final SearchPageController c;
  late final TextEditingController _query;
  late final DiscoverMetadataController _metadata;
  final _workers = <Worker>[];
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _openingSource = false;
  int? _preferredMediaId;
  late DiscoverView _view;

  void _changeView(DiscoverView next, AniListWork? work) {
    setState(() {
      _view = next;
      // An explicit manual search must allow inspection of unverified results.
      _preferredMediaId = next.bySource ? null : work?['id'] as int?;
      if (work != null) _query.text = AniListCatalog.title(work);
      c.deferSources = !next.bySource && next.section.online;
      c.getRuntime(type: next.section.type, resetFilters: true,
          query: work == null ? null : _query.text);
    });
  }

  void _setRouteMode() {
    // Keep incoming title searches usable without AniList permission.
    final localSearch = widget.initialQuery?.trim().isNotEmpty == true &&
        !AnimeDiscovery.discoverMetadataEnabled;
    _view = (section: DiscoverSection.forType(widget.initialType), bySource: localSearch);
    c.deferSources = !isTvEdition && !_view.bySource && _view.section.online;
  }
  late HomePerformanceProfile _performanceProfile;
  late bool _animationsEnabled;

  void _readPerformance() {
    _performanceProfile = HomePerformanceProfile.parse(
      JiruHubStorage.settings.get(SettingKey.homePerformanceProfile));
    _animationsEnabled = JiruHubStorage.settings.get(SettingKey.homeAnimations) != false;
  }

  bool _pendingMetadata = false;

  void _syncMetadata() {
    // Query, category and results often change synchronously. Inspect the
    // final snapshot once. Permission changes still cancel immediately.
    if (_pendingMetadata) return;
    _pendingMetadata = true;
    scheduleMicrotask(() {
      _pendingMetadata = false;
      _updateMetadata();
    });
  }

  void _updateMetadata({bool permissionsChanged = false}) {
    if (!mounted) return;
    _metadata.update(c.searchResultList.toList(),
      (c.search.value, c.cuurentExtensionType.value, c.filterSelection), permissionsChanged: permissionsChanged);
  }

  @override
  void initState() {
    super.initState();
    c = SearchPageController();
    _metadata = DiscoverMetadataController();
    _readPerformance();
    for (final key in [SettingKey.homePerformanceProfile, SettingKey.homeAnimations]) {
      _subscriptions.add(JiruHubStorage.settings.watch(key: key).listen((_) {
        if (mounted) setState(_readPerformance);
      }));
    }
    _preferredMediaId = widget.initialMediaId;
    _query = TextEditingController(text: widget.initialQuery ?? c.search.value);
    if (widget.initialQuery != null) c.search.value = _query.text;
    _setRouteMode();
    c.isPageOpen = true;
    c.onStart();
    c.getRuntime(type: widget.initialType);
    ExtensionUtils.runtimeChanges.addListener(c.callRefresh);
    _workers.add(ever(c.searchResultList, (_) => _syncMetadata()));
    _workers.add(ever(c.search, (_) => _syncMetadata()));
    _workers.add(ever(c.cuurentExtensionType, (_) => _syncMetadata()));
    AnimeDiscovery.catalogChanges.addListener(_syncMetadata);
    _subscriptions.add(JiruHubStorage.settings.watch(key:SettingKey.homeMetadata).listen((_) {
      if(mounted)setState((){});
    }));
    for (final key in [SettingKey.discoverOnlineMetadata, SettingKey.homeOnlineDiscovery]) {
      _subscriptions.add(JiruHubStorage.settings.watch(key: key).listen((_) {
        if (!mounted) return;
        _updateMetadata(permissionsChanged: true);
        if (key == SettingKey.discoverOnlineMetadata) setState(() {});
      }));
    }
    _syncMetadata();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);
    if (active == c.isPageOpen) return;
    c.isPageOpen = active;
    _metadata.setVisible(active);
    if (active && c.needRefresh) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && c.isPageOpen && c.needRefresh) {
          c.getRuntime(type: c.cuurentExtensionType.value);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchRevision != oldWidget.searchRevision ||
        widget.initialMediaId != oldWidget.initialMediaId ||
        widget.initialQuery != oldWidget.initialQuery ||
        widget.initialType != oldWidget.initialType) {
      _setRouteMode();
      _preferredMediaId = widget.initialMediaId;
      _query.text = widget.initialQuery ?? '';
      c.getRuntime(type: widget.initialType, resetFilters: true, query: _query.text);
    }
  }

  @override
  void dispose() {
    for (final worker in _workers) { worker.dispose(); }
    for (final subscription in _subscriptions) { unawaited(subscription.cancel()); }
    AnimeDiscovery.catalogChanges.removeListener(_syncMetadata);
    ExtensionUtils.runtimeChanges.removeListener(c.callRefresh);
    _metadata.dispose();
    _query.dispose();
    c.onDelete();
    super.dispose();
  }

  Future<void> _openSource(String package) async {
    if (!mounted || _openingSource || !c.canOpenSource(package)) return;
    final source = c.searchResultList.where((row) => row.runitme.extension.package == package).firstOrNull;
    if (source == null) return;
    final filters = DiscoverFilters.copy(source.nativeApplied);
    final location = DiscoverNavigation.sourceLocation(package, c.search.value, filters: filters);
    if (location == null) return;
    _openingSource = true;
    try {
      if (Platform.isAndroid) {
        await Get.to<void>(ExtensionSearcherPage(package: package,
          keyWord: c.search.value, initialFilters: filters));
      } else {
        await pushCatalogPage(router, location);
      }
    } finally {
      _openingSource = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = Obx(() {
      final sources = c.searchResultList.toList();
      final query = c.search.value;
      final type = c.cuurentExtensionType.value;
      return AnimatedBuilder(animation: _metadata, builder: (context, child) => UnifiedCatalog(
      view: isTvEdition ? null : _view,
      onViewChanged: _changeView,
      sources: sources,
      query: query,
      type: type,
      controller: _query,
      filterSelection: c.filterSelection,
      onFiltersChanged: c.setFilters,
      cachedMedia: _metadata.media,
      localEvidence: _metadata.localEvidence,
      performanceProfile: _performanceProfile,
      animationsEnabled: _animationsEnabled,
      onPerformanceProfileChanged: (profile) => unawaited(JiruHubStorage.setSetting(
        SettingKey.homePerformanceProfile, profile.name)),
      preferredAnimeId: type == ExtensionType.bangumi ? _preferredMediaId : null,
      preferredMangaId: type == ExtensionType.manga ? _preferredMediaId : null,
      episodeEngineEnabled:AnimeDiscovery.metadataEnabled,
      onEpisodeEngineChanged:(value)=>unawaited(AnimeDiscovery.setMetadataEnabled(value)),
      metadataEnabled: _metadata.enabled,
      metadataLoading: _metadata.loading,
      metadataFailed: _metadata.failed,
      onMetadataChanged: (value) => unawaited(JiruHubStorage.setSetting(SettingKey.discoverOnlineMetadata, value)),
      onMetadataRetry: _metadata.retry,
      onSearch: (value) {
        final query=value.trim();
        if (query != c.search.value && _preferredMediaId != null) {
          setState(() => _preferredMediaId = null);
        }
        c.search.value=query;
      },
      onType: (selection) {
        if (selection.type != widget.initialType && _preferredMediaId != null) {
          setState(() => _preferredMediaId = null);
        }
        // A type picked in the source filter dialog is always a local search.
        if (!isTvEdition) {
          setState(() => _view = (section: DiscoverSection.forType(selection.type), bySource: true));
        }
        c.deferSources = false;
        c.getRuntime(type: selection.type, filters: selection.filters);
      },
      onMore: c.loadMore,
      onRetry: c.retryFailed,
      canOpenSource: c.canOpenSource,
      accessChanges: c.accessChanges,
      onSource: _openSource,
    ));
    });
    return Platform.isAndroid ? Scaffold(body: SafeArea(child: catalog)) : catalog;
  }
}
