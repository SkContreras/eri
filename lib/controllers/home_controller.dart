import 'dart:async';

import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class HomePageController extends GetxController {
  final RxList<History> resents = <History>[].obs;
  List<History> _allHistory = const [];
  final RxMap<ExtensionType, List<Favorite>> favorites =
      <ExtensionType, List<Favorite>>{}.obs;
  StreamSubscription<BoxEvent>? _progressChanges;
  StreamSubscription<BoxEvent>? _visibilityChanges;
  Timer? _historyRefreshTimer;

  @override
  void onInit() {
    _visibilityChanges = JiruHubStorage.settings
        .watch(key: SettingKey.enableNSFW)
        .listen((_) => _publishHistory());
    ExtensionUtils.runtimeChanges.addListener(_publishHistory);
    _progressChanges = JiruHubStorage.settings
        .watch(key: SettingKey.episodeProgress)
        .listen((_) {
          ++_historyGeneration;
          _historyRefreshTimer?.cancel();
          _historyRefreshTimer = Timer(const Duration(milliseconds: 250), () {
            if (!isClosed) unawaited(refreshHistory());
          });
        });
    onRefresh();
    super.onInit();
  }

  // Filter before grouping, cover loading and the expanded history route.
  // Keep the original rows so toggling the setting needs no database reload.
  void _publishHistory() {
    if (isClosed) return;
    final allowed = SearchSourceAccess.adultAllowed();
    resents.assignAll(
      allowed
          ? _allHistory
          : _allHistory.where(
              (row) => ExtensionUtils.savedSourceIsAdult(row.package) == false,
            ),
    );
  }

  int _historyGeneration = 0, _favoritesGeneration = 0;
  Future<void> refreshHistory({Future<void>? favoritesReady}) async {
    // An explicit refresh after the Isar write also observes the progress
    // snapshot. Don't repeat both queries when its Hive debounce fires.
    _historyRefreshTimer?.cancel();
    _historyRefreshTimer = null;
    final generation = ++_historyGeneration;
    final progress = JiruHubStorage.getSetting(SettingKey.episodeProgress);
    final (histories, details) = await (
      DatabaseService.getHistorysByType().catchError((Object _) => _allHistory),
      progress is! Map || progress.isEmpty
          ? Future.value(<JiruHubDetail>[])
          : DatabaseService.getRecentCatalogDetails().catchError(
              (Object _) => <JiruHubDetail>[],
            ),
    ).wait;
    if (favoritesReady != null) {
      // Reuse the initial library read for metadata, without a second query.
      await favoritesReady.catchError((Object _) {});
    }
    if (isClosed || generation != _historyGeneration) return;
    _allHistory = HomePlaybackHistory.restore(
      histories: histories,
      progressSnapshot: progress,
      details: details,
      favorites: favorites.values.expand((rows) => rows),
    );
    _publishHistory();
  }

  Future<void> onRefresh() async {
    final generation = ++_favoritesGeneration;
    // Keep the previous rows visible while independent local reads settle.
    final types = [
      ExtensionType.bangumi,
      ExtensionType.manga,
      ExtensionType.fikushon,
    ];
    final library =
        Future.wait(
          types.map(
            (type) => DatabaseService.getFavoritesByType(type: type, limit: 20),
          ),
        ).then((rows) {
          if (!isClosed && generation == _favoritesGeneration) {
            favorites.assignAll({
              for (var i = 0; i < types.length; i++) types[i]: rows[i],
            });
          }
        });
    final history = refreshHistory(favoritesReady: library);
    await Future.wait([history, library]);
  }

  @override
  void onClose() {
    ++_historyGeneration;
    ++_favoritesGeneration;
    _historyRefreshTimer?.cancel();
    unawaited(_progressChanges?.cancel());
    unawaited(_visibilityChanges?.cancel());
    ExtensionUtils.runtimeChanges.removeListener(_publishHistory);
    super.onClose();
  }
}
