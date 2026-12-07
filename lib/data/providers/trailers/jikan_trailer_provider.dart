import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'trailer_provider.dart';

class JikanTrailerProvider implements TrailerProvider {
  @override
  Future<TrailerAsset?> resolve(Map media, {required bool recommendation}) async {
    // trailerFor also accepts AniList data; pass only the MAL identifier
    // here so the provider never mislabels an AniList result as Jikan.
    final id = await AnimeDiscovery.trailerFor(
      {'idMal': media['idMal']}, recommendation: recommendation);
    return TrailerAsset.youtube(id, provider: 'jikan');
  }
}
