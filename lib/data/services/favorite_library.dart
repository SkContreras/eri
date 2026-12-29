import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/index.dart';

/// A display group is never a binding. Only confirmed releases may change
/// the user's progress, upload a favorite or remove it from an account.
class LibraryGroup {
  final sources = <Favorite>[];
  AniListLibraryEntry? remote;
  final _confirmed = <Favorite>{};
  bool get linked => _confirmed.isNotEmpty;

  Favorite get primary {
    bool available(Favorite item) =>
        SearchSourceAccess.canOpen(item.package, requireAvailable: true);
    return _confirmed.where(available).firstOrNull ??
        sources.where(available).firstOrNull ??
        _confirmed.firstOrNull ??
        sources.first;
  }

  String get title => remote?.title ?? primary.title;
  String? get cover {
    final image = remote?.cover?.trim();
    if (image != null && image.isNotEmpty) return image;
    return sources.isEmpty ? null : primary.cover;
  }

  static Future<Map<String, int>> aliases(
    List<Favorite> items,
    FavoriteReleases releases, {
    required bool Function() current,
  }) async {
    final result = <String, int>{};
    final titles = items
        .where(
          (f) => f.type == ExtensionType.bangumi && releases.release(f) == null,
        )
        .map((f) => f.title)
        .toSet();
    for (final title in titles) {
      if (!current()) break;
      try {
        // The offline index rejects ambiguous aliases and conflicting years.
        final match = await OfflineAnimeDatabase.resolve(title);
        final id = match?.identity.anilist;
        if (id != null) result[title] = id;
      } catch (_) {
        // Local browsing remains available without a readable offline index.
        break;
      }
    }
    return result;
  }

  static List<LibraryGroup> build(
    List<Favorite> items,
    FavoriteReleases releases,
    List<AniListLibraryEntry> entries,
    Map<String, int> aliases, {
    bool includeRemoteOnly = true,
  }) {
    final identities = <String, Set<int>>{};
    final groups = <Object, LibraryGroup>{};
    // Use Discover's presentation rules, preserving season, part, year
    // and meaningful punctuation such as K-ON! vs K-ON!!.
    final keys = <String, String>{};
    String key(String title) => keys.putIfAbsent(title, () {
      final folded = AnimeTitleEvidence.displayKey(title).trim();
      if (folded.isEmpty) return '';
      return '$folded|${AnimeTitleEvidence.emphasis(title)}';
    });
    void identify(String title, int? id) {
      if (id != null && title.trim().isNotEmpty) {
        (identities[key(title)] ??= {}).add(id);
      }
    }

    // Explicit release IDs already group directly. Avoid processing every
    // translated title on Home when all of its local sources are linked.
    final needsNames = items.any(
      (item) =>
          item.type == ExtensionType.bangumi && releases.release(item) == null,
    );
    if (needsNames) {
      for (final e in entries) {
        identify(e.title, e.id);
        for (final alias in e.aliases) {
          identify(alias, e.id);
        }
      }
      for (final f in items) {
        if (f.type == ExtensionType.bangumi) {
          identify(f.title, releases.release(f) ?? aliases[f.title]);
        }
      }
    }
    for (final f in items) {
      final id = releases.release(f);
      if (id != null && !AniListLibrarySync.shared.isSaved(id, locally: true)) {
        continue;
      }
      Object groupKey = f;
      if (id != null) {
        groupKey = id;
      } else if (f.type == ExtensionType.bangumi) {
        final title = key(f.title);
        final matches = identities[title];
        if (title.isNotEmpty && (matches?.length ?? 0) <= 1) {
          groupKey = matches?.single ?? title;
        }
      }
      final group = groups.putIfAbsent(groupKey, LibraryGroup.new);
      group.sources.add(f);
      if (id != null) group._confirmed.add(f);
    }
    for (final e in entries) {
      if (includeRemoteOnly || groups.containsKey(e.id)) {
        groups.putIfAbsent(e.id, LibraryGroup.new).remote = e;
      }
    }
    return groups.values.toList(growable: false);
  }
}
