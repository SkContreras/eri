import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/data/services/discover_preconnect.dart';
import 'package:jiruhub/utils/extension_transport.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/data/services/discover_pagination.dart';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class SearchPageController extends GetxController {
  SearchPageController({
    this.waitForQuery = isTvEdition,
    bool Function()? adultPermission,
    Stream<dynamic>? permissionChanges,
    Iterable<ExtensionService> Function()? runtimes,
    DiscoverRequestScheduler? scheduler,
  }) : _readAdultPermission = adultPermission ?? SearchSourceAccess.adultAllowed,
       _permissionChanges = permissionChanges,
       _runtimes = runtimes ?? (() => ExtensionUtils.runtimes.values),
       _scheduler = scheduler ?? DiscoverRequestScheduler.shared,
       _pageCache = runtimes==null?CatalogPageCache.shared:CatalogPageCache();

  final bool waitForQuery;
  final bool Function() _readAdultPermission;
  final Stream<dynamic>? _permissionChanges;
  final Iterable<ExtensionService> Function() _runtimes;
  final accessChanges = ValueNotifier<int>(0);
  StreamSubscription<dynamic>? _permissionSubscription;
  Worker? _searchWorker;
  bool _closed = false;
  final DiscoverRequestScheduler _scheduler;
  final CatalogPageCache _pageCache;
  DiscoverCancellation _request = DiscoverCancellation();
  DiscoverFilterSelection filterSelection = DiscoverFilters.empty;

  void setFilters(DiscoverFilterSelection selection) {
    if (_closed || filterSelection == selection) return;
    filterSelection = selection;
    // Filtering a local list must not discard later pages or interrupt a
    // pending request. Only restart sources whose native query changes.
    if (!searchResultList.any(_needsNativeUpdate)) {
      searchResultList.refresh();
      return;
    }
    unawaited(getResult(_nextGeneration(), filtersOnly: true));
  }

  bool _needsNativeUpdate(SearchResult source) {
    if (!source.runitme.extension.discoverFilters) return false;
    final schema = source.nativeSchema;
    if (schema == null) {
      return DiscoverFilters.active(filterSelection) || !source.completed;
    }
    final next = DiscoverFilters.native(schema, filterSelection);
    return source.nativeSelection != (
      tag: next.containsKey('genre') ? filterSelection.tag : null,
      year: next.containsKey('year') ? filterSelection.year : null,
    );
  }

  final _preconnect = DiscoverPreconnect();

  int _nextGeneration() {
    _preconnect.cancel();
    ++_generation;
    _request.cancel();
    _request = DiscoverCancellation();
    return _generation;
  }

  void pause() {
    isPageOpen = false;
    _nextGeneration();
    searchResultList.clear();
    needRefresh = true;
  }

  bool _allowed(ExtensionService runtime) =>
      SearchSourceAccess.allows(runtime.extension, adultAllowed: _readAdultPermission());

  bool canOpenSource(String package) =>
      !_closed && _runtimes().any((runtime) =>
        runtime.extension.package == package && _allowed(runtime));

  void _permissionChanged() {
    if (_closed) return;
    _pageCache.clear();
    CatalogDetailCache.shared.clear();
    // Invalidate BEFORE publishing a filtered list. An in-flight adult
    // response can never repopulate the list after the setting is revoked.
    _nextGeneration();
    searchResultList.removeWhere((source) => !_allowed(source.runitme));
    accessChanges.value++;
    if (isPageOpen) {
      getRuntime(type: cuurentExtensionType.value);
    } else {
      needRefresh = true;
    }
  }
  Rx<ExtensionType?> cuurentExtensionType = Rx(null);
  final search = ''.obs;
  final searchResultList = <SearchResult>[].obs;
  int _generation = 0;
  // Retain the mode across runtime refreshes and permission changes.
  bool deferSources = false;
  bool needRefresh = true;
  bool _isPageOpen = false;
  bool get isPageOpen => _isPageOpen;
  set isPageOpen(bool value) {
    _isPageOpen = value;
    if (!value) _preconnect.cancel();
    if ((waitForQuery || isTvEdition) && !value && !_closed) {
      // A retained TV tab may be hidden while other sources are still loading.
      // Stop consuming the CPU and network until the user comes back.
      if (searchResultList.any((source) => !source.completed)) needRefresh = true;
      _nextGeneration();
    }
  }
  String? _submittedQuery;
  // 是否打开了这个页面

  @override
  void onInit() {
    _searchWorker = ever(search, (_) {
      if (!_closed && search.value.trim() != _submittedQuery) {
        unawaited(getResult(_nextGeneration()));
      }
    });
    _permissionSubscription = (_permissionChanges ??
        JiruHubStorage.settings.watch(key: SettingKey.enableNSFW))
        .listen((_) => _permissionChanged());
    super.onInit();
  }

  @override
  void onClose() {
    _closed = true;
    _preconnect.cancel();
    ++_generation;
    _request.cancel();
    _permissionSubscription?.cancel();
    _searchWorker?.dispose();
    accessChanges.dispose();
    super.onClose();
  }

  // A deep link supplies its type and text together. Do not run a first
  // query against the old category while switching to the requested one.
  void getRuntime({ExtensionType? type, bool resetFilters = false, String? query,
      DiscoverFilterSelection? filters}) {
    if (_closed) return;
    final generation = _nextGeneration();
    if (query != null) {
      _submittedQuery = query.trim();
      search.value = query;
    }
    // The filter panel commits the type and both facets in one request.
    // A deep link without explicit facets still clears incompatible filters.
    if (filters != null || resetFilters || cuurentExtensionType.value != type) {
      filterSelection = filters ?? DiscoverFilters.empty;
    }
    cuurentExtensionType.value = type;
    if (deferSources) {
      searchResultList.clear();
      needRefresh = false;
      return;
    }
    final exts = _runtimes().toList();
    _pageCache.retainRuntimes(exts);
    if (type != null) {
      exts.removeWhere((element) => element.extension.type != type);
    }
    exts.removeWhere((element) => !_allowed(element));
    searchResultList.assignAll([
      for (var i = 0; i < exts.length; i++)
        SearchResult(runitme: exts[i], resultLimit: DiscoverPagination.quota(i, exts.length)),
    ]);
    getResult(generation);
    if (waitForQuery || isTvEdition) {
      needRefresh = false;
      return;
    }
    _preconnect.start(
      sources: exts.where((runtime) => runtime.isAvailable).map((runtime) => runtime.extension),
      scheduler: _scheduler,
      enabled: () => !_closed && isPageOpen && MiruRequest.canPreconnect,
      allowed: (source) => _runtimes().any((runtime) =>
          identical(runtime.extension, source) && runtime.isAvailable && _allowed(runtime)),
      head: (origin, token) => warmOrigin(dio.httpClientAdapter, origin, token),
    );
    needRefresh = false;
  }

  Future<void> getResult(int generation, {bool filtersOnly = false}) async {
    if (_closed || generation != _generation) return;
    if (deferSources) {
      _submittedQuery = search.value.trim();
      return;
    }
    searchResultList.removeWhere((source) => !_allowed(source.runitme));
    final query = search.value.trim();
    _submittedQuery = query;
    final sources = searchResultList.where((source) =>
        !filtersOnly || !source.completed || _needsNativeUpdate(source)).toList();
    final idle = waitForQuery && query.isEmpty;
    for (final source in sources) {
      source.page = 0;
      source.hasMore = !idle && source.resultLimit > 0;
      source.noProgress = 0;
      source.endReason = idle || source.hasMore ? null : DiscoverPageEnd.memoryLimit;
      source.completed = !source.hasMore;
      source.error = null;
      source.result = null;
      source.nativeApplied = const {};
      source.nativeSelection = DiscoverFilters.empty;
    }
    if (idle) {
      searchResultList.refresh();
      return;
    }
    await _loadPage(sources.where((source) => source.hasMore).toList(), query, generation);
  }

  Future<void> retryFailed() async {
    if (_closed) return;
    await _loadPage(searchResultList.where((source) => source.canRetry &&
      _allowed(source.runitme)).toList(), search.value.trim(), _generation);
  }

  Future<void> loadMore() async {
    if (_closed) return;
    searchResultList.removeWhere((source) => !_allowed(source.runitme));
    await _loadPage(searchResultList.where((s) => s.canLoadMore).toList(),
        search.value.trim(), _generation);
  }

  Future<void> _loadPage(List<SearchResult> sources, String query, int generation) async {
    if (_closed || generation != _generation || sources.isEmpty) return;
    final request = _request;
    final selection = filterSelection;
    bool current(SearchResult source) => !_closed && generation == _generation &&
        !request.cancelled && _allowed(source.runitme) &&
        _runtimes().any((r)=>identical(r,source.runitme));
    for (final source in sources) {
      source.completed = false;
      source.error = null;
    }
    searchResultList.refresh();
    Future<void> loadSchema(SearchResult source,{bool optional=false}) async {
      if (!source.runitme.extension.discoverFilters || source.nativeSchema != null ||
          !current(source)) return;
      try {
        final schema = await _scheduler.schedule(source.runitme, request,
          () => source.runitme.createFilter(), background:optional);
        if (current(source)) {
          source.nativeSchema = DiscoverFilters.compatible(schema);
          if(optional)searchResultList.refresh();
        }
      } catch (_) {
        // A failed capability probe must not block the catalog.
      }
    }
    final firstPages=sources.where((source)=>source.page==0).toList();
    await Future.wait(sources.map((source) async {
      if (!current(source)) return;
      final next = source.page + 1;
      try {
        if (next == 1 && DiscoverFilters.active(selection)) {
          await loadSchema(source);
          if (!current(source)) return;
          source.nativeApplied = DiscoverFilters.native(source.nativeSchema ?? const {}, selection);
          source.nativeSelection = (
            tag: source.nativeApplied.containsKey('genre') ? selection.tag : null,
            year: source.nativeApplied.containsKey('year') ? selection.year : null,
          );
        }
        final filters = source.nativeApplied;
        // Keep only successful, unfiltered first pages in the short-lived
        // session cache. Pagination and explicit retries always hit the source.
        final cacheable = next == 1 && filters.isEmpty &&
            !source.runitme.extension.nsfw;
        final cacheRevision=_pageCache.revision;
        final hit=cacheable?_pageCache.read(source.runitme,query):null;
        final batch = hit ?? await _scheduler.schedule<List<ExtensionListItem>>(source.runitme, request, () =>
          query.isEmpty && filters.isEmpty ? source.runitme.latest(next) :
            source.runitme.search(query, next, filter: filters.isEmpty ? null : DiscoverFilters.copy(filters)));
        if (!current(source)) return;
        if(cacheable&&hit==null&&cacheRevision==_pageCache.revision)_pageCache.put(source.runitme,query,batch);
        final advance = DiscoverPagination.advance(source.result ?? const [], batch,
          page: next, noProgress: source.noProgress, limit: source.resultLimit);
        source.result = advance.items;
        source.page = advance.page;
        source.noProgress = advance.noProgress;
        source.endReason = advance.end;
        source.hasMore = advance.hasMore;
        // The finally block publishes data and completion together. Optional
        // filters must never occupy slots ahead of the other first pages.
      } catch (error) {
        if (current(source)) source.error = error is TimeoutException
            ? 'Timeout' : error.runtimeType.toString();
      } finally {
        if (current(source)) {
          source.completed = true;
          searchResultList.refresh();
        }
      }
    }));
    if(!isTvEdition&&!waitForQuery&&!DiscoverFilters.active(selection)&&!request.cancelled){
      for(final source in firstPages){
        if(source.error==null&&current(source))unawaited(loadSchema(source,optional:true));
      }
    }
  }

  void callRefresh() {
    if (_closed) return;
    _pageCache.clear();
    _nextGeneration();
    final runtimes = _runtimes().toSet();
    CatalogDetailCache.shared.retainRuntimes(runtimes);
    searchResultList.removeWhere((s) => !runtimes.contains(s.runitme) || !_allowed(s.runitme));
    accessChanges.value++;
    if (isPageOpen) {
      getRuntime(type: cuurentExtensionType.value);
    } else {
      needRefresh = true;
    }
  }
}

class SearchResult {
  final ExtensionService runitme;
  final int resultLimit;
  List<ExtensionListItem>? result;
  String? error;
  bool completed;
  int page = 0;
  bool hasMore = true;
  int noProgress = 0;
  DiscoverPageEnd? endReason;
  Map<String, ExtensionFilter>? nativeSchema;
  Map<String, List<String>> nativeApplied = const {};
  DiscoverFilterSelection nativeSelection = DiscoverFilters.empty;
  bool get canLoadMore => completed && hasMore && error == null;
  bool get canRetry => completed && hasMore && error != null;
  SearchResult({
    required this.runitme,
    this.resultLimit = DiscoverPagination.maxSourceItems,
    this.error,
    this.result,
    this.completed = false,
  });
}
