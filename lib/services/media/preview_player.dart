import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/preview_event.dart';
export 'package:jiruhub/models/preview_event.dart';

/// A backend owns its resources and translates native events. Loading must
/// not start playback; playing is reported only when the preview is visible.
abstract class PreviewPlayer {
  Stream<PreviewEvent> get events;
  Future<void> load(TrailerAsset asset);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> setMuted(bool muted);
  Future<void> dispose();
}
