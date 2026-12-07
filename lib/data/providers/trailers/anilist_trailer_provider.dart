import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'trailer_provider.dart';

class AniListTrailerProvider implements TrailerProvider {
  @override
  Future<TrailerAsset?> resolve(Map<dynamic, dynamic> media, {required bool recommendation}) async {
    if (!(recommendation ? AnimeDiscovery.enabled : AnimeDiscovery.metadataEnabled)) return null;
    final anilistId = media['anilistId'];
    final malId = media['idMal'];
    if (!(anilistId is int && anilistId > 0) && !(malId is int && malId > 0)) return null;
    return TrailerAsset.youtube(AnimeDiscovery.trailer(media), provider: 'anilist');
  }
}
