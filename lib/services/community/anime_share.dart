import 'dart:convert';

import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/anime_synopsis.dart';
import 'package:jiruhub/utils/catalog_labels.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

import 'links.dart';

/// The wire format remains a normal Eri link. No friend-supplied host is
/// contacted to render a preview, and no stream or source is shared.
class SharedAnime {
  const SharedAnime(
    this.title, {
    this.overview = '',
    this.cover,
    this.release,
    this.metadata = const [],
  });
  final String title, overview;
  final List<String> metadata;
  final String? cover;
  final OfficialInstallment? release;

  static Future<SharedAnime> load(EriLink link, bool es) async {
    final id = link.animeId;
    if (id == null || link.kind != EriDestination.anime) {
      return SharedAnime(link.value);
    }
    final details = <ExtensionDetail>[];
    OfficialInstallment? release;
    try {
      final sources = UnifiedCatalogStore.sourcesForRelease(id)
          .where((s) {
            final runtime = ExtensionUtils.runtimes[s.package];
            return runtime != null &&
                runtime.isAvailable &&
                !runtime.extension.nsfw;
          })
          .take(4)
          .toList();
      for (final row in await DatabaseService.getCatalogDetailsForSources(
        sources,
      )) {
        final manual = int.tryParse(row.aniListID ?? '');
        if (manual != null && manual != id) continue;
        final data = jsonDecode(row.data);
        if (data is! Map<String, dynamic>) continue;
        final item = ExtensionDetail.fromJson(data);
        if (item.anilistId == null || item.anilistId == id) details.add(item);
      }
    } catch (_) {
      // Local data may not exist on the recipient's device.
    }
    try {
      if (AnimeDiscovery.metadataEnabled) {
        final row = await AnimeDiscovery.seriesInstallmentById(id);
        if (row?['id'] == id &&
            row?['isAdult'] == false &&
            AnimeDiscovery.metadataEnabled) {
          release = OfficialInstallment.decode(row);
        }
      }
    } catch (_) {
      // A failed catalog lookup must not disable navigation.
    }
    final local = details.firstOrNull;
    final count = release?.count ?? local?.episodeCount;
    return SharedAnime(
      release?.title ?? local?.title ?? link.value,
      cover:
          PublicCoverRequest.url(release?.cover) ??
          PublicCoverRequest.url(local?.cover),
      release: release,
      metadata: [
        if (link.episode != null)
          (es ? 'Episodio ' : 'Episode ') + link.episode.toString()
        else if (count != null)
          '$count ${es ? 'episodios' : 'episodes'}',
        if (release?.date case final date?) date.split('-').first,
        if (release?.studios.firstOrNull case final studio?) studio,
        if (release != null && release.genres.isNotEmpty)
          CatalogLabels.genres(release.genres.take(2), es),
      ],
      overview: AnimeSynopsis.select([
        if (!es) release?.description,
        for (final item in details) item.desc,
        if (es) release?.description,
      ], spanish: es),
    );
  }

  /// Keep existing biography text intact. The public route has a numeric ID,
  /// so a long URL-encoded title can be shortened to fit the 200-point field.
  static String? appendToBio(String bio, EriLink link) {
    if (link.kind != EriDestination.anime || link.animeId == null) return null;
    final text = bio.trim();
    if (text
        .split('\n')
        .any((s) => EriLink.parse(s.trim())?.topic == link.topic)) {
      return text;
    }
    final prefix = text.isEmpty ? '' : '$text\n';
    final remaining = 200 - prefix.runes.length;
    final letters = link.value.runes.take(130).toList();
    while (letters.isNotEmpty) {
      final candidate = EriLink.title(
        link.animeId,
        String.fromCharCodes(letters),
        link.episode,
      );
      if (candidate != null && candidate.shareUrl.length <= remaining) {
        return prefix + candidate.shareUrl;
      }
      letters.removeLast();
    }
    return null;
  }
}
