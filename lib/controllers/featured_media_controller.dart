import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/models/featured_media_state.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/preview_session.dart';
export 'package:jiruhub/models/featured_media_state.dart';

class FeaturedMediaController extends ChangeNotifier {
  FeaturedMediaController({PreviewSessionFactory? createSession})
      : _createSession = createSession ?? createPreviewSession;

  final PreviewSessionFactory _createSession;
  FeaturedMediaState state = FeaturedMediaState.idle;
  TrailerError? error;
  PreviewPlayer? _player;
  Widget? surface;
  // Compatibility for callers checking whether a preview exists.
  Widget? get video => surface;
  Timer? _timer;
  StreamSubscription<PreviewEvent>? _subscription;
  int _generation = 0;
  bool _disposed = false;
  bool muted = true;
  bool playing = false;
  bool _initialSound = false;
  bool _playbackChanging = false;
  bool _muteChanging = false;
  Duration _limit = const Duration(seconds: 30);
  static Future<void> _queue = Future.value();

  void _state(FeaturedMediaState next) {
    state = next;
    if (!_disposed) notifyListeners();
  }

  void select(TrailerAsset? asset, {required bool enabled,
      Duration limit = const Duration(seconds: 30), bool initialSound = false}) {
    if (_disposed) return;
    _limit = limit;
    _initialSound = initialSound;
    final generation = ++_generation;
    _timer?.cancel();
    _release();
    error = null;
    if (!enabled || limit <= Duration.zero || asset == null) {
      _state(FeaturedMediaState.idle);
      return;
    }
    _state(FeaturedMediaState.waiting);
    if (!_current(generation)) return;
    _timer = Timer(const Duration(seconds: 3), () {
      _queue = _queue.then((_) => _start(asset, generation));
    });
  }

  bool _current(int generation) => !_disposed && generation == _generation;

  Future<void> _start(TrailerAsset asset, int generation) async {
    if (!_current(generation)) return;
    _state(FeaturedMediaState.loading);
    if (!_current(generation)) return;
    try {
      final session = _createSession(asset.source);
      if (session == null) {
        _finish(generation, error: const TrailerError(TrailerErrorKind.unsupported));
        return;
      }
      final player = session.player;
      _player = player;
      surface = session.surface;
      _subscription = player.events.listen((event) => _onEvent(event, generation),
        onError: (Object _) => _finish(generation,
          error: const TrailerError(TrailerErrorKind.playback)),
        onDone: () => _finish(generation,
          error: const TrailerError(TrailerErrorKind.unavailable)));
      _timer = Timer(const Duration(seconds: 8), () => _finish(generation,
        error: const TrailerError(TrailerErrorKind.loadTimeout)));
      muted = !_initialSound;
      await player.setMuted(muted).timeout(const Duration(seconds: 5));
      if (!_current(generation)) return;
      await player.load(asset).timeout(const Duration(seconds: 8));
      if (!_current(generation)) return;
      await player.play().timeout(const Duration(seconds: 5));
    } on TimeoutException {
      _finish(generation, error: const TrailerError(TrailerErrorKind.loadTimeout));
    } on TrailerError catch (failure) {
      _finish(generation, error: failure);
    } catch (_) {
      _finish(generation, error: const TrailerError(TrailerErrorKind.playback));
    }
  }

  void _onEvent(PreviewEvent event, int generation) {
    if (!_current(generation)) return;
    switch (event.type) {
      case PreviewEventType.loading:
      case PreviewEventType.ready:
        break;
      case PreviewEventType.playing:
        playing = true;
        if (state == FeaturedMediaState.loading) {
          _timer?.cancel();
          _state(FeaturedMediaState.playing);
          if (_current(generation)) _timer = Timer(_limit, () => _finish(generation));
        } else {
          notifyListeners();
        }
        break;
      case PreviewEventType.paused:
        if (state == FeaturedMediaState.playing) {
          playing = false;
          notifyListeners();
        }
        break;
      case PreviewEventType.stopped:
      case PreviewEventType.completed:
        _finish(generation);
        break;
      case PreviewEventType.error:
        _finish(generation, error: event.error ?? const TrailerError(TrailerErrorKind.playback));
        break;
    }
  }

  void _finish(int generation, {TrailerError? error}) {
    if (!_current(generation)) return;
    ++_generation;
    _timer?.cancel();
    _release();
    this.error = error;
    _state(error == null ? FeaturedMediaState.finished : FeaturedMediaState.failed);
  }

  void skip() => _finish(_generation);

  Future<void> togglePlayback() async {
    final player = _player;
    final generation = _generation;
    if (player == null || state != FeaturedMediaState.playing || _playbackChanging) return;
    _playbackChanging = true;
    try {
      if (playing) {
        await player.pause().timeout(const Duration(seconds: 5));
      } else {
        await player.play().timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      _finish(generation, error: const TrailerError(TrailerErrorKind.playback));
    } finally {
      if (_current(generation)) _playbackChanging = false;
    }
  }

  Future<void> toggleMute() async {
    final player = _player;
    final generation = _generation;
    if (player == null || _muteChanging) return;
    _muteChanging = true;
    try {
      await player.setMuted(!muted).timeout(const Duration(seconds: 5));
      if (_current(generation)) { muted = !muted; notifyListeners(); }
    } catch (_) {
      _finish(generation, error: const TrailerError(TrailerErrorKind.playback));
    } finally {
      if (_current(generation)) _muteChanging = false;
    }
  }

  void _release() {
    final player = _player;
    final subscription = _subscription;
    _subscription = null;
    _player = null;
    surface = null;
    muted = true;
    playing = false;
    _playbackChanging = false;
    _muteChanging = false;
    _queue = _queue.then((_) async {
      try { await subscription?.cancel(); } catch (_) {}
      try { await player?.stop().timeout(const Duration(seconds: 5)); } catch (_) {}
      try { await player?.dispose(); } catch (_) {}
    });
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _timer?.cancel();
    _release();
    super.dispose();
  }
}
