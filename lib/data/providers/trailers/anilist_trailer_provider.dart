import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'trailer_provider.dart';

class AniListTrailerProvider implements TrailerProvider {
  @override
  Future<TrailerAsset?> resolve(Map media, {required bool recommendation}) async {
    if (!(recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled)) return null;
    return TrailerAsset.youtube(AnimeDiscovery.trailer(media), provider: 'anilist');
  }
}
