import 'trailer_asset.dart';

enum TrailerProviderKind { anilist, jikan, tmdb, direct }

/// Provenance is independent of the playback transport.
class TrailerCandidate {
  const TrailerCandidate({required this.asset, required this.provider});
  final TrailerAsset asset;
  final TrailerProviderKind provider;
}
