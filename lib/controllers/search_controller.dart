import 'package:get/get.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class SearchPageController extends GetxController {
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
    ever(search, (callback) {
      getResult(++_generation);
    });
    super.onInit();
  }

  void getRuntime({ExtensionType? type}) {
    cuurentExtensionType.value = type;
    final exts = ExtensionUtils.runtimes.values.toList();
    if (type != null) {
      exts.removeWhere((element) => element.extension.type != type);
    }
    if (JiruHubStorage.getSetting(SettingKey.enableNSFW) != true) {
      exts.removeWhere((element) => element.extension.nsfw);
    }
    searchResultList.clear();
    for (var element in exts) {
      searchResultList.add(SearchResult(runitme: element));
    }
    getResult(++_generation);
    needRefresh = false;
  }

  Future<void> getResult(int generation) async {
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
    if (searchResultList.any((s) => !s.completed)) return;
    await _loadPage(searchResultList.where((s) => s.hasMore).toList(),
        search.value.trim(), _generation);
  }

  Future<void> _loadPage(List<SearchResult> sources, String query, int generation) async {
    for (final source in sources) {
      source.completed = false;
      source.error = null;
    }
    searchResultList.refresh();
    await Future.wait(sources.map((source) async {
      final next = source.page + 1;
      try {
        final request = query.isEmpty ? source.runitme.latest(next) : source.runitme.search(query, next);
        final batch = await request.timeout(const Duration(seconds: 15));
        if (generation != _generation) return;
        final previous = source.result ?? <ExtensionListItem>[];
        final seen = previous.map((item) => item.url).toSet();
        final added = batch.where((item) => item.url.trim().isNotEmpty && seen.add(item.url)).toList();
        source.result = [...previous, ...added];
        source.page = next;
        source.hasMore = added.isNotEmpty;
      } catch (error) {
        if (generation == _generation) source.error = error.toString();
      } finally {
        if (generation == _generation) {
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
