import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';

/// All lookups are local. An alias is only evidence for presentation, never
/// permission to replace a playback locator or remove a second source.
class HistoryAnimeIndex {
  const HistoryAnimeIndex({this.links = const {}, this.offline = const {}});

  final Map<CatalogSourceKey, int> links;
  final Map<String, int> offline;

  static Future<HistoryAnimeIndex> load(
    Iterable<History> rows, {
    required bool Function() current,
  }) async {
    final sources = <CatalogSourceKey, String>{};
    for (final h in rows) {
      if (h.type == ExtensionType.bangumi) {
        sources.putIfAbsent((package: h.package, url: h.url), () => h.title);
      }
    }
    var releases = const FavoriteReleases();
    try {
      releases = await FavoriteReleases.loadSources(sources.keys);
    } catch (_) {
      // Local aliases remain useful while linked details are unavailable.
    }
    final offline = <String, int>{};
    final titles = {
      for (final row in sources.entries)
        if (!releases.links.containsKey(row.key)) row.value,
    };
    for (final title in titles) {
      if (!current()) break;
      if (title.trim().isEmpty) continue;
      try {
        final match = await OfflineAnimeDatabase.resolve(title);
        final id = match?.identity.anilist;
        if (id != null) offline[title] = id;
      } catch (_) {
        break;
      }
    }
    return HistoryAnimeIndex(links: releases.links, offline: offline);
  }
}

/// Matches the active account's cached library without adding unwatched shows.
class HistoryAnimeNames {
  HistoryAnimeNames(Iterable<AniListLibraryEntry> entries) {
    for (final entry in entries) {
      media[entry.id] = entry;
      _remember(entry.title, entry.id);
      for (final alias in entry.aliases) {
        _remember(alias, entry.id);
      }
    }
  }

  final media = <int, AniListLibraryEntry>{};
  final _ids = <String, int?>{};

  void _remember(String title, int id) {
    final key = AnimeTitleEvidence.libraryKey(title);
    if (key.isEmpty) return;
    _ids.update(key, (old) => old == id ? id : null, ifAbsent: () => id);
  }

  int? unique(String title) =>
      _ids.isEmpty ? null : _ids[AnimeTitleEvidence.libraryKey(title)];
}
