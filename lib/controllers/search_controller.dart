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

  getRuntime({ExtensionType? type}) {
    cuurentExtensionType.value = type;
    final exts = ExtensionUtils.runtimes.values.toList();
    if (type != null) {
      exts.removeWhere((element) => element.extension.type != type);
    }
    if (!JiruHubStorage.getSetting(SettingKey.enableNSFW)) {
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
      source.completed = false;
      source.error = null;
      source.result = null;
    }
    searchResultList.refresh();
    await Future.wait(sources.map((source) async {
      try {
        final result = query.isEmpty
            ? await source.runitme.latest(1)
            : await source.runitme.search(query, 1);
        if (generation == _generation) source.result = result;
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

  getPackgeByIndex(int index) {
    return searchResultList[index].runitme.extension.package;
  }

  callRefresh() {
    if (isPageOpen) {
      getRuntime();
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
  SearchResult({
    required this.runitme,
    this.error,
    this.result,
    this.completed = false,
  });
}
