import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/history_anime_index.dart';
import 'package:jiruhub/data/services/history_shelf.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

import 'home_collapsed_rows.dart';

/// The rail and its full history route share the same presentation rules.
mixin HistoryRowsState<W extends StatefulWidget>
    on State<W>, HomeCatalogRowsState<W> {
  List<History> get histories;
  HistoryAnimeIndex _index = const HistoryAnimeIndex();
  StreamSubscription<BoxEvent>? _account;
  StreamSubscription<({String package, String url, int? id})>? _links;
  var _sources = <(String, String, String)>{};
  int _generation = 0;

  List<HistoryEntry> groupHistory(Iterable<History> rows) {
    List<AniListLibraryEntry> library = const [];
    if (_account != null) library = AniListLibrarySync.shared.entries;
    return HistoryEntry.group(rows, anime: _index, library: library);
  }

  @override
  void initState() {
    super.initState();
    try {
      _account = JiruHubStorage.settings.watch().listen((event) {
        if (mounted &&
            const {
              AniListLibrarySync.libraryKey,
              AniListLibrarySync.pendingKey,
              SettingKey.aniListToken,
              SettingKey.aniListUserId,
              SettingKey.enableNSFW,
            }.contains(event.key)) {
          setState(() => refreshRows(force: true));
        }
      });
      if (!JiruHubStorage.database.isOpen) return;
    } catch (_) {
      // Rendering with no local profile still supports the catalog bindings.
      return;
    }
    _links = DatabaseService.bindingChanges.listen((change) {
      if (mounted &&
          histories.any(
            (h) => h.package == change.package && h.url == change.url,
          )) {
        _reload();
      }
    });
    OfflineAnimeDatabase.status.addListener(_reload);
    _readSources();
    refreshRows(force: true);
  }

  @override
  void didUpdateWidget(covariant W oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_links != null) _readSources();
  }

  void _readSources() {
    final sources = {
      for (final h in histories)
        if (h.type == ExtensionType.bangumi) (h.package, h.url, h.title),
    };
    if (setEquals(sources, _sources)) return;
    _sources = sources;
    _reload();
  }

  void _reload() async {
    final generation = ++_generation;
    bool current() => mounted && generation == _generation;
    final next = await HistoryAnimeIndex.load(histories, current: current);
    if (!current()) return;
    setState(() {
      _index = next;
      refreshRows(force: true);
    });
  }

  @override
  void dispose() {
    _account?.cancel();
    _links?.cancel();
    OfflineAnimeDatabase.status.removeListener(_reload);
    super.dispose();
  }
}
