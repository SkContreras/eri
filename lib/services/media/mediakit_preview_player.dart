import 'dart:async';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'preview_track_selector.dart';
import 'preview_readiness.dart';
import 'preview_player.dart';

class MediaKitPreviewPlayer implements PreviewPlayer {
  MediaKitPreviewPlayer({this.profile = HomePerformanceProfile.balanced})
      : _player = Player(configuration: const PlayerConfiguration(muted: true)) {
    video = VideoController(_player);
    _subscriptions.add(_player.stream.width.listen((_) => _sync()));
    _subscriptions.add(_player.stream.height.listen((_) => _sync()));
    _subscriptions.add(_player.stream.tracks.listen((_) => _scheduleTrackSelection()));
    _subscriptions.add(_player.stream.playing.listen((_) => _sync()));
    _subscriptions.add(_player.stream.buffering.listen((_) => _sync()));
    _subscriptions.add(_player.stream.completed.listen((done) {
      if (done && _active && _readiness.playRequested) {
        _invalidate();
        _emit(const PreviewEvent(PreviewEventType.completed));
      }
    }));
    _subscriptions.add(_player.stream.error.listen((message) {
      if (_active) {
        _invalidate();
        // Only explicit renderer/device errors trigger the graphics breaker.
        // Never log the native string, which may contain a media URL.
        final text = message.toLowerCase();
        final graphics = text.contains('device lost') || text.contains('device removed') ||
          text.contains('failed to create opengl context') || text.contains('failed to initialize video output');
        _emit(PreviewEvent.failure(TrailerError(graphics ? TrailerErrorKind.graphics : TrailerErrorKind.playback)));
      }
    }));
  }

  final HomePerformanceProfile profile;
  final Player _player;
  late final VideoController video;
  final _events = StreamController<PreviewEvent>.broadcast();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _readiness = PreviewReadiness();
  bool _active = false;
  bool _disposed = false;
  bool _reportedPlaying = false;
  bool _reportedBuffering = false;
  bool _waitingForDimensions = false;
  int _generation = 0;
  String? _selectedTrack;
  Future<void> _nativeQueue = Future.value();
  Future<void>? _stopWork;
  Future<void>? _disposeWork;

  /// Never overlap native commands, including track changes and teardown.
  Future<void> _enqueue(Future<void> Function() action) {
    final work = _nativeQueue.then((_) => action());
    _nativeQueue = work.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return work;
  }

  bool _current(int generation) => _active && !_disposed && generation == _generation;

  void _invalidate() {
    ++_generation;
    _active = false;
    _readiness.reset();
    _reportedPlaying = false;
    _reportedBuffering = false;
    _waitingForDimensions = false;
  }

  void _scheduleTrackSelection() {
    if (!_active || !_readiness.loaded || _disposed) return;
    final generation = _generation;
    unawaited(_enqueue(() => _applyTrackSelection(generation)));
  }

  Future<void> _applyTrackSelection(int generation) async {
    if (!_current(generation) || !_readiness.loaded) return;
    try {
      final track = selectPreviewTrack(_player.state.tracks.video, profile);
      if (track == null || track.id == _selectedTrack) return;
      _selectedTrack = track.id;
      await _player.setVideoTrack(track);
    } catch (_) { /* Preserve the source's available playback. */ }
  }

  @override
  Stream<PreviewEvent> get events => _events.stream;

  void _emit(PreviewEvent event) {
    if (!_disposed) _events.add(event);
  }

  void _sync() {
    if (!_active || _disposed || !_readiness.loaded || !_readiness.playRequested) return;
    final state = _player.state;
    if (state.buffering) {
      if (!_reportedBuffering) {
        _reportedBuffering = true;
        _reportedPlaying = false;
        _emit(const PreviewEvent(PreviewEventType.buffering));
      }
      return;
    }
    final wasBuffering = _reportedBuffering;
    _reportedBuffering = false;
    final hasDimensions = (state.width ?? 0) > 0 && (state.height ?? 0) > 0;
    if (_readiness.update(playing: state.playing, width: state.width, height: state.height)) {
      if (!_reportedPlaying || _waitingForDimensions) {
        _reportedPlaying = true;
        _waitingForDimensions = false;
        _emit(const PreviewEvent(PreviewEventType.playing));
      }
    } else if (_readiness.confirmed && !hasDimensions) {
      if (!_waitingForDimensions) {
        _waitingForDimensions = true;
        _reportedPlaying = false;
        _emit(const PreviewEvent(PreviewEventType.frameUnavailable));
      }
    } else if (_readiness.confirmed && !state.playing && (_reportedPlaying || wasBuffering)) {
      _reportedPlaying = false;
      _emit(const PreviewEvent(PreviewEventType.paused));
    }
  }

  @override
  Future<void> load(TrailerAsset asset) async {
    if (_disposed || !profile.autoplay || asset.source != TrailerSource.directVideo) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
    if (_active || _stopWork != null) await stop();
    if (_disposed) return;
    _stopWork = null;
    _invalidate();
    final generation = _generation;
    _active = true;
    _selectedTrack = null;
    _emit(const PreviewEvent(PreviewEventType.loading));
    try {
      await _enqueue(() async {
        if (!_current(generation)) return;
        await _player.open(Media(asset.reference), play: false);
        if (!_current(generation)) return;
        _readiness.loaded = true;
        await _applyTrackSelection(generation);
        if (_current(generation)) _emit(const PreviewEvent(PreviewEventType.ready));
      });
    } catch (_) {
      if (_current(generation)) _invalidate();
      rethrow;
    }
  }

  @override
  Future<void> play() => _enqueue(() async {
    if (!_active || _disposed || !_readiness.loaded) return;
    _readiness.playRequested = true;
    await _player.play();
    _sync();
  });

  @override
  Future<void> pause() => _enqueue(() async {
    if (!_active || _disposed || !_readiness.loaded) return;
    await _player.pause();
    _sync();
  });

  @override
  Future<void> stop() {
    if (_disposed) return _disposeWork ?? Future.value();
    if (_stopWork != null) return _stopWork!;
    _invalidate();
    return _stopWork = _enqueue(() async {
      await _player.stop();
      _emit(const PreviewEvent(PreviewEventType.stopped));
    });
  }

  @override
  Future<void> setMuted(bool muted) => _enqueue(() async {
    if (!_disposed) await _player.setVolume(muted ? 0 : 100);
  });

  @override
  Future<void> dispose() {
    if (_disposeWork != null) return _disposeWork!;
    _disposed = true;
    _invalidate();
    return _disposeWork = _enqueue(() async {
      try {
        for (final sub in _subscriptions) {
          try { await sub.cancel(); } catch (_) {}
        }
      } finally {
        try { await _player.dispose(); }
        finally { await _events.close(); }
      }
    });
  }
}
