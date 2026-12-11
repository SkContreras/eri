import 'trailer_error.dart';

enum PreviewEventType { loading, ready, buffering, playing, paused, interactionRequired, stopped, completed, error }

/// A playing event means that playback is visible, not merely requested.
class PreviewEvent {
  const PreviewEvent(this.type) : error = null;
  const PreviewEvent.failure(TrailerError failure)
      : type = PreviewEventType.error, error = failure;

  final PreviewEventType type;
  final TrailerError? error;
}
