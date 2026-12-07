import 'package:jiruhub/models/trailer_asset.dart';

/// A preview backend owns its native resources; the controller owns timing.
abstract class PreviewPlayer {
  bool get playing;
  bool get hasFrame;
  Stream<int?> get widthChanges;
  Stream<bool> get playingChanges;
  Stream<bool> get completedChanges;
  Stream<String> get errors;
  Future<void> open(TrailerAsset asset);
  Future<void> setMuted(bool muted);
  Future<void> togglePlayback();
  Future<void> dispose();
}
