import 'package:jiruhub/models/trailer_asset.dart';

class DirectTrailerProvider {
  /// Only accept URLs supplied by a trusted, authorized provider.
  TrailerAsset? resolveAuthorized(String? url) => TrailerAsset.direct(url);
}
