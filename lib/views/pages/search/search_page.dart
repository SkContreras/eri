import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/search_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/discover_metadata_controller.dart';
import 'package:jiruhub/data/services/discover_navigation.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/router/router.dart';
import 'extension_searcher_page.dart';
import 'unified_catalog.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initialQuery, this.initialType,this.initialAnimeId});
  final String? initialQuery;
  final ExtensionType? initialType;
  final int? initialAnimeId;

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
  int? _preferredAnimeId;
  late HomePerformanceProfile _performanceProfile;
  late bool _animationsEnabled;

  void _readPerformance() {
    _performanceProfile = HomePerformanceProfile.parse(
      JiruHubStorage.settings.get(SettingKey.homePerformanceProfile));
    _animationsEnabled = JiruHubStorage.settings.get(SettingKey.homeAnimations) != false;
  }

  void _syncMetadata() => _updateMetadata();

  void _updateMetadata({bool permissionsChanged = false}) {
    if (!mounted) return;
    _metadata.update(c.searchResultList.toList(),
      (c.search.value, c.cuurentExtensionType.value, c.filterSelection), permissionsChanged: permissionsChanged);
  }

  @override
  void initState() {
    super.initState();
    c = Get.put(SearchPageController());
    _metadata = DiscoverMetadataController();
    _readPerformance();
    for (final key in [SettingKey.homePerformanceProfile, SettingKey.homeAnimations]) {
      _subscriptions.add(JiruHubStorage.settings.watch(key: key).listen((_) {
        if (mounted) setState(_readPerformance);
      }));
    }
    _preferredAnimeId=widget.initialAnimeId;
    _query = TextEditingController(text: widget.initialQuery ?? c.search.value);
    if (widget.initialQuery != null) c.search.value = _query.text;
    c.isPageOpen = true;
    if (widget.initialType != null) {
      c.getRuntime(type: widget.initialType, resetFilters: true);
    } else if (c.needRefresh) c.getRuntime(type: c.cuurentExtensionType.value);
    _workers.add(ever(c.searchResultList, (_) => _syncMetadata()));
    _workers.add(ever(c.search, (_) => _syncMetadata()));
    _workers.add(ever(c.cuurentExtensionType, (_) => _syncMetadata()));
    AnimeDiscovery.catalogChanges.addListener(_syncMetadata);
    _subscriptions.add(JiruHubStorage.settings.watch(key:SettingKey.homeMetadata).listen((_) {
      if(mounted)setState((){});
    }));
    for (final key in [SettingKey.discoverOnlineMetadata, SettingKey.homeOnlineDiscovery]) {
      _subscriptions.add(JiruHubStorage.settings.watch(key: key).listen((_) =>
        _updateMetadata(permissionsChanged: true)));
    }
    _syncMetadata();
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if(widget.initialAnimeId!=oldWidget.initialAnimeId||widget.initialQuery!=oldWidget.initialQuery){
      _preferredAnimeId=widget.initialAnimeId;
    }
    if (widget.initialQuery != oldWidget.initialQuery && widget.initialQuery != null) {
      _query.text = widget.initialQuery!;
      c.search.value = _query.text;
    }
    if (widget.initialType != null && (widget.initialType != oldWidget.initialType ||
        widget.initialQuery != oldWidget.initialQuery)) {
      c.getRuntime(type:widget.initialType,resetFilters:true);
    }
  }

  @override
  void dispose() {
    for (final worker in _workers) { worker.dispose(); }
    for (final subscription in _subscriptions) { unawaited(subscription.cancel()); }
    AnimeDiscovery.catalogChanges.removeListener(_syncMetadata);
    _metadata.dispose();
    _query.dispose();
    c.pause();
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
        await router.push<void>(location);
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
      preferredAnimeId:_preferredAnimeId,
      episodeEngineEnabled:AnimeDiscovery.metadataEnabled,
      onEpisodeEngineChanged:(value)=>unawaited(AnimeDiscovery.setMetadataEnabled(value)),
      metadataEnabled: _metadata.enabled,
      metadataLoading: _metadata.loading,
      metadataFailed: _metadata.failed,
      onMetadataChanged: (value) => unawaited(JiruHubStorage.setSetting(SettingKey.discoverOnlineMetadata, value)),
      onMetadataRetry: _metadata.retry,
      onSearch: (value) {
        final query=value.trim();
        if(query!=c.search.value&&_preferredAnimeId!=null)setState(()=>_preferredAnimeId=null);
        c.search.value=query;
      },
      onType: (type) {
        if(type!=null&&type!=ExtensionType.bangumi&&_preferredAnimeId!=null)setState(()=>_preferredAnimeId=null);
        c.getRuntime(type:type);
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
