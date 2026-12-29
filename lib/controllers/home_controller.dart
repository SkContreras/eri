import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show protected, ValueNotifier, setEquals;
import 'package:flutter/services.dart' show rootBundle;
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/home_playback_history.dart';
import 'package:jiruhub/data/services/history_anime_index.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class HomePageController extends GetxController {
  // Both Home layouts and the full history route subscribe to this projection.
  // Keep original rows out of the UI, including restored episode progress.
  final RxList<History> resents = <History>[].obs;
  List<History> _allHistory = const [];
  final historyAnime = ValueNotifier(const HistoryAnimeIndex());
  StreamSubscription<({String package, String url, int? id})>? _links;
  Set<(String, String, String)>? _indexedSources;
  int _indexGeneration = 0;
  final _adultPackages = <String>{};
  late final Future<void> _bundledSources = _readBundledSources();
  final RxMap<ExtensionType, List<Favorite>> favorites =
      <ExtensionType, List<Favorite>>{}.obs;
  StreamSubscription<BoxEvent>? _progressChanges;
  StreamSubscription<BoxEvent>? _permissionChanges;
  Timer? _historyRefreshTimer;

  @override
  void onInit() {
    _links = DatabaseService.bindingChanges.listen((change) {
      if (!isClosed && _allHistory.any((h) =>
          h.package == change.package && h.url == change.url)) {
        _invalidateIndex();
      }
    });
    OfflineAnimeDatabase.status.addListener(_invalidateIndex);
    _permissionChanges = JiruHubStorage.settings
        .watch(key: SettingKey.enableNSFW)
        .listen((_) => _publishHistory());
    ExtensionUtils.runtimeChanges.addListener(_sourcesChanged);
    _sourcesChanged();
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

  // A disabled or removed provider may have no runtime. The packaged index
  // still identifies its history without requiring a network request.
  Future<void> _readBundledSources() async {
    if (isStoreEdition) return;
    try {
      final data = jsonDecode(await rootBundle.loadString('index.json'));
      if (data is! List) return;
      for (final row in data.whereType<Map<String, dynamic>>()) {
        if (row['nsfw']?.toString().toLowerCase() == 'true' && row['package'] is String) {
          _rememberAdult(row['package'] as String, row['webSite']?.toString());
        }
      }
    } catch (_) {
      // Installed and active source metadata remain available independently.
    }
  }

  void _rememberAdult(String package, String? site) {
    _adultPackages.add(package.toLowerCase());
    final host = Uri.tryParse(site ?? '')?.host;
    if (host != null && host.isNotEmpty) _adultPackages.add(host);
  }

  void _sourcesChanged() {
    for (final source in ExtensionUtils.installedExtensions.values.followedBy(
        ExtensionUtils.runtimes.values.map((runtime) => runtime.extension))) {
      if (source.nsfw) _rememberAdult(source.package, source.webSite);
    }
    if (_allHistory.isNotEmpty) _publishHistory();
  }

  void _publishHistory() {
    if (isClosed) return;
    final allowed = SearchSourceAccess.adultAllowed();
    resents.assignAll(allowed ? _allHistory : _allHistory.where(
      (row) => !_adultPackages.contains(row.package.toLowerCase()) &&
          ExtensionUtils.savedSourceIsAdult(row.package) == false,
    ));
  }

  int _historyGeneration = 0, _favoritesGeneration = 0;
  Future<void> refreshHistory({Future<void>? favoritesReady}) async {
    // An explicit refresh after the Isar write also observes the progress
    // snapshot. Don't repeat both queries when its Hive debounce fires.
    _historyRefreshTimer?.cancel();
    _historyRefreshTimer = null;
    final generation = ++_historyGeneration;
    final (rows, _) = await (loadHistory(favoritesReady), _bundledSources).wait;
    if (isClosed || generation != _historyGeneration) return;
    _allHistory = rows;
    // Read the permission at publication time, even for an older in-flight load.
    _publishHistory();
    await _indexHistory();
  }

  void _invalidateIndex() {
    if (isClosed || _allHistory.isEmpty) return;
    _indexedSources = null;
    unawaited(_indexHistory());
  }

  // Keep native reads in the controller's refresh lifecycle. The rail and
  // View all can be mounted, filtered and dismissed without opening queries.
  Future<void> _indexHistory() async {
    final sources = {
      for (final h in _allHistory)
        if (h.type == ExtensionType.bangumi) (h.package, h.url, h.title),
    };
    if (setEquals(sources, _indexedSources)) return;
    _indexedSources = sources;
    final generation = ++_indexGeneration;
    bool current() => !isClosed && generation == _indexGeneration;
    final next = await HistoryAnimeIndex.load(_allHistory, current: current);
    if (current()) historyAnime.value = next;
  }

  @protected
  Future<List<History>> loadHistory(Future<void>? favoritesReady) async {
    final progress = JiruHubStorage.getSetting(SettingKey.episodeProgress);
    final (histories, details) = await (
      DatabaseService.getHistorysByType().catchError(
        (Object _) => List<History>.of(_allHistory),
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
    if (isClosed) return const [];
    return HomePlaybackHistory.restore(
      histories: histories,
      progressSnapshot: progress,
      details: details,
      favorites: favorites.values.expand((rows) => rows),
    );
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
    ++_indexGeneration;
    unawaited(_links?.cancel());
    OfflineAnimeDatabase.status.removeListener(_invalidateIndex);
    historyAnime.dispose();
    ++_historyGeneration;
    ++_favoritesGeneration;
    _historyRefreshTimer?.cancel();
    ExtensionUtils.runtimeChanges.removeListener(_sourcesChanged);
    unawaited(_permissionChanges?.cancel());
    unawaited(_progressChanges?.cancel());
    super.onClose();
  }
}
