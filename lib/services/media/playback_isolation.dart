import 'dart:async';
import 'package:flutter/foundation.dart';
import 'playback_shutdown.dart';
import 'package:jiruhub/utils/serial_task_queue.dart';

/// Process-local coordination only. Never stores history, progress or volume.
class PlaybackIsolation extends ChangeNotifier {
  PlaybackIsolation({PlaybackShutdown? shutdown})
      : shutdown = shutdown ?? PlaybackShutdown();

  static final shared = PlaybackIsolation(shutdown: PlaybackShutdown.shared);

  final PlaybackShutdown shutdown;

  final previewCommands = SerialTaskQueue();
  final _episodes = <EpisodePlaybackLease>{};
  PreviewPlaybackLease? _preview;

  bool get episodeReserved => _episodes.isNotEmpty;
  bool get previewReserved => _preview != null;

  PreviewPlaybackLease? tryAcquirePreview() {
    if (shutdown.isShuttingDown || episodeReserved || _preview != null) return null;
    return _preview = PreviewPlaybackLease._(this);
  }

  /// Reserve synchronously, before allocating an episode player.
  /// Readiness is resolved only after the actual preview disposal.
  EpisodePlaybackLease reserveEpisode() {
    if (shutdown.isShuttingDown) {
      throw StateError('Cannot open an episode during application shutdown.');
    }
    final lease = EpisodePlaybackLease._(this, _preview?._released.future ?? Future.value());
    _episodes.add(lease);
    notifyListeners();
    return lease;
  }

  void _releasePreview(PreviewPlaybackLease lease) {
    if (!identical(_preview, lease)) return;
    _preview = null;
    lease._released.complete();
  }

  void _releaseEpisode(EpisodePlaybackLease lease) {
    if (_episodes.remove(lease)) {
      if(!lease._released.isCompleted)lease._released.complete();
      notifyListeners();
    }
  }
}

class PreviewPlaybackLease {
  PreviewPlaybackLease._(this._owner);
  final PlaybackIsolation _owner;
  final _released = Completer<void>();
  void release() => _owner._releasePreview(this);
}

class EpisodePlaybackLease {
  EpisodePlaybackLease._(this._owner, this.ready);
  final PlaybackIsolation _owner;
  PlaybackShutdown get shutdown => _owner.shutdown;
  final Future<void> ready;
  final _released=Completer<void>();
  Future<void> get released=>_released.future;
  bool get isActive => _owner._episodes.contains(this);
  void release() => _owner._releaseEpisode(this);
}
