import 'package:jiruhub/models/trailer_asset.dart';

abstract class TrailerProvider {
  Future<TrailerAsset?> resolve(Map media, {required bool recommendation});
}
