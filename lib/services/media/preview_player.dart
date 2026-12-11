import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/preview_event.dart';
export 'package:jiruhub/models/preview_event.dart';

/// A backend owns its resources and translates native events. Loading must
/// not start playback; playing is reported only when the preview is visible.
abstract class PreviewPlayer {
  /// Non-owning broadcast event stream. Cancelling a listener stops event
  /// delivery; native resource ownership belongs to [dispose], not onCancel.
  Stream<PreviewEvent> get events;
  Future<void> load(TrailerAsset asset);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> setMuted(bool muted);
  Future<void> dispose();
}


/// An optional capability; only use it when the native surface can remain
/// mounted and the backend confirms that its previous video is destroyed.
abstract class ReusablePreviewPlayer implements PreviewPlayer {
  bool get supportsReuse;
  Future<void> resetForReuse();
}

abstract class VisibilityAwarePreviewPlayer implements PreviewPlayer {
  Future<void> setVisible(bool visible);
}

/// Optional capability; production YouTube previews carry the saved mute preference.
abstract interface class PreferredPreviewAudio {
  bool get preferredMuted;
}

/// The limit is applied on the next load. A null limit plays the full video.
abstract interface class ConfigurablePreviewDuration {
  void setPreviewLimit(Duration? limit);
}
