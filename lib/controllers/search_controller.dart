import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class SearchPageController extends GetxController {
  SearchPageController({
    bool Function()? adultPermission,
    Stream<dynamic>? permissionChanges,
    Iterable<ExtensionService> Function()? runtimes,
  }) : _readAdultPermission = adultPermission ?? SearchSourceAccess.adultAllowed,
       _permissionChanges = permissionChanges,
       _runtimes = runtimes ?? (() => ExtensionUtils.runtimes.values);

  final bool Function() _readAdultPermission;
  final Stream<dynamic>? _permissionChanges;
  final Iterable<ExtensionService> Function() _runtimes;
  final accessChanges = ValueNotifier<int>(0);
  StreamSubscription<dynamic>? _permissionSubscription;
  Worker? _searchWorker;
  bool _closed = false;

  bool _allowed(ExtensionService runtime) =>
      SearchSourceAccess.allows(runtime.extension, adultAllowed: _readAdultPermission());

  bool canOpenSource(String package) =>
      !_closed && _runtimes().any((runtime) =>
        runtime.extension.package == package && _allowed(runtime));

  void _permissionChanged() {
    if (_closed) return;
    // Invalidate BEFORE publishing a filtered list. An in-flight adult
    // response can never repopulate the list after the setting is revoked.
    ++_generation;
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
  int get finishCount =>
      searchResultList.where((element) => element.completed).length;
  bool needRefresh = true;
  bool isPageOpen = false;
  // 是否打开了这个页面

  @override
  void onInit() {
    _searchWorker = ever(search, (_) {
      if (!_closed) getResult(++_generation);
    });
    _permissionSubscription = (_permissionChanges ??
        JiruHubStorage.settings.watch(key: SettingKey.enableNSFW))
        .listen((_) => _permissionChanged());
    super.onInit();
  }

  @override
  void onClose() {
    _closed = true;
    ++_generation;
    _permissionSubscription?.cancel();
    _searchWorker?.dispose();
    accessChanges.dispose();
    super.onClose();
  }

  void getRuntime({ExtensionType? type}) {
    if (_closed) return;
    final generation = ++_generation;
    cuurentExtensionType.value = type;
    final exts = _runtimes().toList();
    if (type != null) {
      exts.removeWhere((element) => element.extension.type != type);
    }
    exts.removeWhere((element) => !_allowed(element));
    searchResultList.assignAll(exts.map((runtime) => SearchResult(runitme: runtime)));
    getResult(generation);
    needRefresh = false;
  }

  Future<void> getResult(int generation) async {
    if (_closed || generation != _generation) return;
    searchResultList.removeWhere((source) => !_allowed(source.runitme));
    final query = search.value.trim();
    final sources = searchResultList.toList();
    for (final source in sources) {
      source.page = 0;
      source.hasMore = true;
      source.result = null;
    }
    await _loadPage(sources, query, generation);
  }

  Future<void> loadMore() async {
    if (_closed) return;
    searchResultList.removeWhere((source) => !_allowed(source.runitme));
    if (searchResultList.any((s) => !s.completed)) return;
    await _loadPage(searchResultList.where((s) => s.hasMore).toList(),
        search.value.trim(), _generation);
  }

  Future<void> _loadPage(List<SearchResult> sources, String query, int generation) async {
    if (_closed || generation != _generation) return;
    bool current(SearchResult source) => !_closed && generation == _generation &&
        _allowed(source.runitme);
    for (final source in sources) {
      source.completed = false;
      source.error = null;
    }
    searchResultList.refresh();
    await Future.wait(sources.map((source) async {
      if (!current(source)) return;
      final next = source.page + 1;
      try {
        final request = query.isEmpty ? source.runitme.latest(next) : source.runitme.search(query, next);
        final batch = await request.timeout(const Duration(seconds: 15));
        if (!current(source)) return;
        final previous = source.result ?? <ExtensionListItem>[];
        final seen = previous.map((item) => item.url).toSet();
        final added = batch.where((item) => item.url.trim().isNotEmpty && seen.add(item.url)).toList();
        source.result = [...previous, ...added];
        source.page = next;
        source.hasMore = added.isNotEmpty;
      } catch (error) {
        if (current(source)) source.error = error.toString();
      } finally {
        if (current(source)) {
          source.completed = true;
          searchResultList.refresh();
        }
      }
    }));
  }

  String getPackgeByIndex(int index) {
    return searchResultList[index].runitme.extension.package;
  }

  void callRefresh() {
    if (isPageOpen) {
      getRuntime(type: cuurentExtensionType.value);
    } else {
      needRefresh = true;
    }
  }
}

class SearchResult {
  final ExtensionService runitme;
  List<ExtensionListItem>? result;
  String? error;
  bool completed;
  int page = 0;
  bool hasMore = true;
  SearchResult({
    required this.runitme,
    this.error,
    this.result,
    this.completed = false,
  });
}
