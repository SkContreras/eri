import 'trailer_asset.dart';

enum TrailerProviderKind { anilist, jikan, tmdb, direct }

/// A candidate wraps a validated asset; its provider has one source of truth.
class TrailerCandidate {
  const TrailerCandidate({required this.asset});
  final TrailerAsset asset;

  TrailerProviderKind? get provider {
    for (final kind in TrailerProviderKind.values) {
      if (kind.name == asset.provider) return kind;
    }
    return null;
  }
}
