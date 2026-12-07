import 'package:jiruhub/models/trailer_asset.dart';

class DirectTrailerProvider {
  /// Only accept URLs supplied by a trusted, authorized provider.
  TrailerAsset? resolveAuthorized(
    String? url, {
    String provider = 'direct',
    String? language,
    bool official = false,
    Duration? duration,
    int? resolution,
  }) => TrailerAsset.direct(
    url, provider: provider, language: language, official: official,
    duration: duration, resolution: resolution,
  );
}
