import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_candidate.dart';

abstract class TrailerProvider {
  Future<TrailerAsset?> resolve(Map media, {required bool recommendation});
}

/// Providers that can return multiple already identity-verified references.
abstract class MultiTrailerProvider implements TrailerProvider {
  Future<List<TrailerCandidate>> candidates(Map media, {required bool recommendation});
}
