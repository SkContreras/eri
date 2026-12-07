import 'dart:async';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'preview_player.dart';

class MediaKitPreviewPlayer implements PreviewPlayer {
  MediaKitPreviewPlayer() : _player = Player() {
    video = VideoController(_player);
    _subscriptions.add(_player.stream.width.listen((_) => _sync()));
    _subscriptions.add(_player.stream.playing.listen((_) => _sync()));
    _subscriptions.add(_player.stream.completed.listen((done) {
      if (done && _active) {
        _active = false;
        _emit(const PreviewEvent(PreviewEventType.completed));
      }
    }));
    _subscriptions.add(_player.stream.error.listen((_) {
      if (_active) {
        _active = false;
        _emit(const PreviewEvent.failure(TrailerError(TrailerErrorKind.playback)));
      }
    }));
  }

  final Player _player;
  late final VideoController video;
  final _events = StreamController<PreviewEvent>.broadcast();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _active = false;
  bool _disposed = false;
  bool _reportedPlaying = false;

  @override
  Stream<PreviewEvent> get events => _events.stream;

  void _emit(PreviewEvent event) {
    if (!_disposed) _events.add(event);
  }

  void _sync() {
    if (!_active || _disposed) return;
    final visiblePlaying = _player.state.playing && (_player.state.width ?? 0) > 0;
    if (visiblePlaying == _reportedPlaying) return;
    _reportedPlaying = visiblePlaying;
    _emit(PreviewEvent(visiblePlaying ? PreviewEventType.playing : PreviewEventType.paused));
  }

  @override
  Future<void> load(TrailerAsset asset) async {
    if (_disposed || asset.source != TrailerSource.directVideo) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
    if (_active) await stop();
    _active = true;
    _reportedPlaying = false;
    _emit(const PreviewEvent(PreviewEventType.loading));
    try {
      await _player.open(Media(asset.reference), play: false);
      if (_active && !_disposed) _emit(const PreviewEvent(PreviewEventType.ready));
    } catch (_) {
      _active = false;
      rethrow;
    }
  }

  @override
  Future<void> play() async {
    if (!_active || _disposed) return;
    await _player.play();
    _sync();
  }

  @override
  Future<void> pause() async {
    if (!_active || _disposed) return;
    await _player.pause();
    _sync();
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _active = false;
    _reportedPlaying = false;
    await _player.stop();
    _emit(const PreviewEvent(PreviewEventType.stopped));
  }

  @override
  Future<void> setMuted(bool muted) => _player.setVolume(muted ? 0 : 100);

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _active = false;
    try {
      for (final sub in _subscriptions) {
        await sub.cancel();
      }
    } finally {
      try { await _player.dispose(); }
      finally { await _events.close(); }
    }
  }
}
