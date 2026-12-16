import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_playback.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/anime_theme.dart';

/// Resolve only the selected anime release and, if requested, its exact
/// episode. The extension revalidates the playlist when the detail opens.
Future<ScenePlaybackDestination?> resolveMusicAnime(
  AnimeTheme track,
  int? episode,
  DiscoverCancellation cancellation, {
  required bool Function() current,
}) async {
  final title = track.displayAnimeTitle;
  if (title == null ||
      !current() ||
      cancellation.cancelled ||
      episode != null && episode != track.specificEpisode) {
    return null;
  }
  int? id = track.aniListId;
  if (id == null && AnimeDiscovery.metadataEnabled) {
    final date = track.animeYear?.toString();
    final row = await AnimeDiscovery.seriesInstallmentByTitle(
      title,
      date: date,
      current: current,
    );
    final release = OfficialInstallment.decode(row);
    if (release != null &&
        release.exactTitle(title) &&
        release.agreesWithDate(date)) {
      id = release.id;
    }
  }
  if (id == null || id <= 0 || !current() || cancellation.cancelled) {
    return null;
  }
  return AnimeScenePlayback.resolve(
    SceneMatch(
      anilistId: id,
      title: title,
      romaji: title,
      episode: episode?.toString(),
      from: 0,
      to: 0,
      similarity: 1,
    ),
    current: current,
    cancellation: cancellation,
  );
}
