import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'trailer_provider.dart';

class JikanTrailerProvider implements TrailerProvider {
  @override
  Future<TrailerAsset?> resolve(Map media, {required bool recommendation}) async =>
    TrailerAsset.youtube(await AnimeDiscovery.trailerFor(media, recommendation: recommendation));
}
