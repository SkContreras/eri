import 'dart:async';

import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/offline_anime_index.dart';

/// Alternate spellings can improve a catalog search. They are not proof of a
/// particular season or episode. Keep punctuation such as ? vs ?? distinct.
abstract final class AnimeSceneTitles {
  static String? fromScenes(String work, Iterable<SceneMatch> matches) {
    final key = OfflineAnimeIdentity.key(work);
    final candidates = <int, String>{
      for (final match in matches)
        if (match.searchAliases.any(
          (alias) => OfflineAnimeIdentity.key(alias) == key,
        ))
          match.anilistId: match.searchTitle,
    };
    return candidates.length == 1 ? candidates.values.single : null;
  }

  static String? fromMetadata(
    String work,
    Iterable<Map<dynamic, dynamic>> rows,
  ) {
    final key = OfflineAnimeIdentity.key(work);
    final candidates = rows.where(
      (row) =>
          row['isAdult'] == false &&
          AnimeDiscovery.titles(
            row,
          ).any((alias) => OfflineAnimeIdentity.key(alias) == key),
    );
    if (candidates.length != 1) return null;
    final titles = candidates.single['title'];
    if (titles is! Map) return null;
    for (final text in [titles['romaji'], titles['english']]) {
      if (text is String && text.trim().isNotEmpty && text.length <= 180) {
        return text.trim();
      }
    }
    return null;
  }

  /// Only call this for the public work name returned by the character
  /// provider, after a catalog tap. Never pass user-entered queries to AniList.
  static Future<String> forCharacter(
    String work,
    Iterable<SceneMatch> matches,
    CancelToken token,
  ) async {
    final alias = fromScenes(work, matches);
    if (alias != null) return alias;
    if (!RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]').hasMatch(work)) {
      return work;
    }
    try {
      final local = await OfflineAnimeDatabase.resolve(work);
      if (local != null &&
          local.strong &&
          local.identity.aliases.any(
            (a) =>
                OfflineAnimeIdentity.key(a) == OfflineAnimeIdentity.key(work),
          )) {
        return local.identity.title;
      }
      if (token.isCancelled || !AnimeDiscovery.discoverMetadataEnabled) {
        return work;
      }
      final request = CancelToken();
      unawaited(token.whenCancel.then((_) => request.cancel()));
      try {
        final rows = await AnimeDiscovery.discoverMetadataCandidates([
          work,
        ], request).timeout(const Duration(seconds: 4));
        if (!token.isCancelled && AnimeDiscovery.discoverMetadataEnabled) {
          return fromMetadata(work, rows) ?? work;
        }
      } finally {
        request.cancel();
      }
    } catch (_) {
      // Alias enrichment is optional. A network failure can't block search.
    }
    return work;
  }
}
