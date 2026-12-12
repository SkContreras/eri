import 'dart:async';

import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class HomePageController extends GetxController {
  final RxList<History> resents = <History>[].obs;
  final RxMap<ExtensionType, List<Favorite>> favorites =
      <ExtensionType, List<Favorite>>{}.obs;
  StreamSubscription<BoxEvent>? _progressChanges;
  Timer? _historyRefreshTimer;

  @override
  void onInit() {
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

  int _historyGeneration = 0, _favoritesGeneration = 0;
  Future<void> refreshHistory({Future<void>? favoritesReady}) async {
    // An explicit refresh after the Isar write also observes the progress
    // snapshot. Don't repeat both queries when its Hive debounce fires.
    _historyRefreshTimer?.cancel();
    _historyRefreshTimer = null;
    final generation = ++_historyGeneration;
    final progress = JiruHubStorage.getSetting(SettingKey.episodeProgress);
    final (histories, details) = await (
      DatabaseService.getHistorysByType().catchError(
        (Object _) => resents.toList(),
      ),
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
    final rows = HomePlaybackHistory.restore(
      histories: histories,
      progressSnapshot: progress,
      details: details,
      favorites: favorites.values.expand((rows) => rows),
    );
    if (!isClosed && generation == _historyGeneration) resents.assignAll(rows);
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
    super.onClose();
  }
}
