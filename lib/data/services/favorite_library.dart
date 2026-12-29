import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/offline_anime_index.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'package:jiruhub/models/index.dart';

/// A display group is never a binding. Only confirmed releases may change
/// the user's progress, upload a favorite or remove it from an account.
class LibraryGroup {
  final sources = <Favorite>[];
  AniListLibraryEntry? remote;
  bool linked = false;

  Favorite get primary => sources.firstWhere(
    (item) => SearchSourceAccess.canOpen(item.package, requireAvailable: true),
    orElse: () => sources.first,
  );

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
    Map<String, int> aliases,
  ) {
    final identities = <String, Set<int>>{};
    final groups = <Object, LibraryGroup>{};
    String key(String title) => OfflineAnimeIdentity.key(title);
    void identify(String title, int? id) {
      if (id != null && title.trim().isNotEmpty) {
        (identities[key(title)] ??= {}).add(id);
      }
    }

    for (final e in entries) {
      identify(e.title, e.id);
    }
    for (final f in items) {
      if (f.type == ExtensionType.bangumi) {
        identify(f.title, releases.release(f) ?? aliases[f.title]);
      }
    }
    for (final f in items) {
      final id = releases.release(f);
      if (id != null && !AniListLibrarySync.shared.isSaved(id, locally: true)) {
        continue;
      }
      Object groupKey = f;
      if (f.type == ExtensionType.bangumi) {
        final title = key(f.title);
        final matches = identities[title];
        if (id != null) {
          groupKey = id;
        } else if (title.isNotEmpty && (matches?.length ?? 0) <= 1) {
          groupKey = matches?.single ?? title;
        }
      }
      final group = groups.putIfAbsent(groupKey, LibraryGroup.new);
      group.sources.add(f);
      if (id != null) group.linked = true;
    }
    for (final e in entries) {
      groups.putIfAbsent(e.id, LibraryGroup.new).remote = e;
    }
    return groups.values.toList(growable: false);
  }
}
