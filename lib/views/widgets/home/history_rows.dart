import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/history_anime_index.dart';
import 'package:jiruhub/data/services/history_shelf.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

import 'home_collapsed_rows.dart';

/// Both views observe the same local index, independently of the active account.
mixin HistoryRowsState<W extends StatefulWidget>
    on State<W>, HomeCatalogRowsState<W> {
  final _home = Get.isRegistered<HomePageController>()
      ? Get.find<HomePageController>()
      : null;
  StreamSubscription<BoxEvent>? _account;

  List<HistoryEntry> groupHistory(Iterable<History> rows) {
    return HistoryEntry.group(
      rows,
      anime: _home?.historyAnime.value ?? const HistoryAnimeIndex(),
      library: _account == null ? const [] : AniListLibrarySync.shared.entries,
    );
  }

  void _refresh() {
    if (mounted) setState(() => refreshRows(force: true));
  }

  @override
  void initState() {
    _home?.historyAnime.addListener(_refresh);
    try {
      _account = JiruHubStorage.settings.watch().listen((event) {
        if (const {
          AniListLibrarySync.libraryKey,
          AniListLibrarySync.pendingKey,
          SettingKey.aniListToken,
          SettingKey.aniListUserId,
          SettingKey.enableNSFW,
        }.contains(event.key)) {
          _refresh();
        }
      });
    } catch (_) {
      // A local history can render before profile storage is available.
    }
    super.initState();
  }

  @override
  void dispose() {
    _account?.cancel();
    _home?.historyAnime.removeListener(_refresh);
    super.dispose();
  }
}
