import 'dart:async';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'preview_track_selector.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'preview_player.dart';

class MediaKitPreviewPlayer implements PreviewPlayer {
  MediaKitPreviewPlayer({this.profile = HomePerformanceProfile.balanced})
      : _player = Player(configuration: const PlayerConfiguration(muted: true)) {
    video = VideoController(_player);
    _subscriptions.add(_player.stream.width.listen((_) => _sync()));
    _subscriptions.add(_player.stream.tracks.listen((_) => _scheduleTrackSelection()));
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

  final HomePerformanceProfile profile;
  final Player _player;
  late final VideoController video;
  final _events = StreamController<PreviewEvent>.broadcast();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _active = false;
  bool _disposed = false;
  bool _reportedPlaying = false;
  bool _loaded = false;
  int _generation = 0;
  String? _selectedTrack;
  Future<void> _trackWork = Future.value();

  void _scheduleTrackSelection() {
    if (!_active || !_loaded || _disposed) return;
    final generation = _generation;
    _trackWork = _trackWork.then((_) => _applyTrackSelection(generation));
  }

  Future<void> _applyTrackSelection(int generation) async {
    if (!_active || !_loaded || _disposed || generation != _generation) return;
    final track = selectPreviewTrack(_player.state.tracks.video, profile);
    if (track == null || track.id == _selectedTrack) return;
    // Remember the attempt to prevent repeated notifications from looping.
    _selectedTrack = track.id;
    try { await _player.setVideoTrack(track); }
    catch (_) { /* Keep the source's available playback. */ }
  }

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
    if (_disposed || !profile.autoplay || asset.source != TrailerSource.directVideo) {
      throw const TrailerError(TrailerErrorKind.unsupported);
    }
    if (_active) await stop();
    _active = true;
    _loaded = false;
    _selectedTrack = null;
    final generation = ++_generation;
    _reportedPlaying = false;
    _emit(const PreviewEvent(PreviewEventType.loading));
    try {
      await _player.open(Media(asset.reference), play: false);
      if (!_active || _disposed || generation != _generation) return;
      _loaded = true;
      _scheduleTrackSelection();
      await _trackWork;
      if (_active && !_disposed && generation == _generation) {
        _emit(const PreviewEvent(PreviewEventType.ready));
      }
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
    _loaded = false;
    ++_generation;
    _reportedPlaying = false;
    await _trackWork;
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
    _loaded = false;
    ++_generation;
    try {
      for (final sub in _subscriptions) {
        await sub.cancel();
      }
    } finally {
      try { await _trackWork; await _player.dispose(); }
      finally { await _events.close(); }
    }
  }
}
