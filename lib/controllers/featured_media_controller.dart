import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/models/featured_media_state.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_session.dart';
export 'package:jiruhub/models/featured_media_state.dart';

class FeaturedMediaController extends ChangeNotifier {
  FeaturedMediaController({PreviewSessionFactory? createSession, PlaybackIsolation? isolation,
      this.reuseYouTubeBetweenSelections = false})
      : _createSession = createSession ?? createPreviewSession,
        _isolation = isolation ?? PlaybackIsolation.shared {
    _isolation.addListener(_onEpisodeReservation);
  }

  final PlaybackIsolation _isolation;
  final bool reuseYouTubeBetweenSelections;
  bool _reuseDisabled = false;
  PreviewPlaybackLease? _lease;

  void _onEpisodeReservation() {
    if (_disposed || !_isolation.episodeReserved) return;
    if (state == FeaturedMediaState.idle && _player == null) return;
    final generation = ++_generation;
    _timer?.cancel();
    _release();
    error = null;
    state = FeaturedMediaState.idle;
    // Reservation may happen during construction of a new route.
    scheduleMicrotask(() {
      if (!_disposed && generation == _generation) notifyListeners();
    });
  }

  final PreviewSessionFactory _createSession;
  FeaturedMediaState state = FeaturedMediaState.idle;
  TrailerError? error;
  PreviewPlayer? _player;
  Widget? surface;
  TrailerSource? _surfaceSource;
  TrailerSource? get surfaceSource => _surfaceSource;
  // Compatibility for callers checking whether a preview exists.
  Widget? get video => surface;
  Timer? _timer;
  StreamSubscription<PreviewEvent>? _subscription;
  int _generation = 0;
  bool _disposed = false;
  bool muted = true;
  bool playing = false;
  bool videoVisible = false;
  Timer? _frameTimer;
  HomePerformanceProfile _profile = HomePerformanceProfile.balanced;
  bool _playbackChanging = false;
  bool _muteChanging = false;
  Duration _limit = const Duration(seconds: 30);
  static Future<void> _queue = Future.value();

  void _state(FeaturedMediaState next) {
    state = next;
    if (!_disposed) notifyListeners();
  }

  void select(TrailerAsset? asset, {required bool enabled,
      HomePerformanceProfile profile = HomePerformanceProfile.balanced,
      Duration? limit, bool initialSound = false}) {
    if (_disposed) return;
    // The existing initialSound argument is retained for source compatibility.
    // All home previews start muted under D3.1.
    final previousProfile = _profile;
    _profile = profile;
    final requested = limit ?? profile.previewLimit;
    _limit = requested < profile.previewLimit ? requested : profile.previewLimit;
    final generation = ++_generation;
    _timer?.cancel();
    error = null;
    if (!enabled || _isolation.episodeReserved || !profile.autoplay || _limit <= Duration.zero || asset == null) {
      _release();
      _state(FeaturedMediaState.idle);
      return;
    }
    final player = _player;
    if (reuseYouTubeBetweenSelections && !_reuseDisabled &&
        previousProfile == profile && asset.source == TrailerSource.youtube &&
        _surfaceSource == TrailerSource.youtube && surface != null &&
        player is ReusablePreviewPlayer && player.supportsReuse) {
      final subscription = _subscription;
      _subscription = null;
      _frameTimer?.cancel();
      videoVisible = false;
      playing = false;
      muted = true;
      _playbackChanging = false;
      _muteChanging = false;
      // Keep the mounted surface and exclusive lease. Old events are already
      // invalidated by the controller generation; reset must acknowledge.
      _queue = _queue.then((_) async {
        try {
          await subscription?.cancel();
          if (!_current(generation)) return;
          if (_reuseDisabled || !player.supportsReuse) {
            throw const TrailerError(TrailerErrorKind.unavailable);
          }
          await player.resetForReuse().timeout(const Duration(seconds: 5));
        } catch (_) {
          _reuseDisabled = true;
          if (_current(generation)) _release();
        }
        if (_current(generation)) _scheduleStart(asset, generation);
      });
      _state(FeaturedMediaState.waiting);
      return;
    }
    _release();
    _state(FeaturedMediaState.waiting);
    if (_current(generation)) _scheduleStart(asset, generation);
  }

  void _scheduleStart(TrailerAsset asset, int generation) {
    _timer = Timer(const Duration(seconds: 3), () {
      _queue = _queue.then((_) => _start(asset, generation));
    });
  }

  bool _current(int generation) => !_disposed && generation == _generation;

  Future<void> _start(TrailerAsset asset, int generation) async {
    if (!_current(generation) || _isolation.episodeReserved) return;
    _state(FeaturedMediaState.loading);
    if (!_current(generation)) return;
    try {
      if (_player == null) {
        final lease = _isolation.tryAcquirePreview();
        if (lease == null) {
          _finish(generation, error: const TrailerError(TrailerErrorKind.unavailable));
          return;
        }
        _lease = lease;
        final session = _createSession(asset.source, _profile);
        if (session == null) {
          _finish(generation, error: const TrailerError(TrailerErrorKind.unsupported));
          return;
        }
        final player = session.player;
        _player = player;
        surface = session.surface;
        _surfaceSource = asset.source;
      }
      final player = _player!;
      _subscription = player.events.listen((event) => _onEvent(event, generation),
        onError: (Object _) => _finish(generation,
          error: const TrailerError(TrailerErrorKind.playback)),
        onDone: () => _finish(generation,
          error: const TrailerError(TrailerErrorKind.unavailable)));
      _timer = Timer(const Duration(seconds: 8), () => _finish(generation,
        error: const TrailerError(TrailerErrorKind.loadTimeout)));
      muted = _profile.previewStartsMuted;
      if (_current(generation)) notifyListeners();
      if (!_current(generation)) return;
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
        _frameTimer?.cancel();
        videoVisible = true;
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
      case PreviewEventType.frameUnavailable:
        if (state == FeaturedMediaState.playing && videoVisible) {
          videoVisible = false;
          playing = false;
          _frameTimer?.cancel();
          _frameTimer = Timer(const Duration(seconds: 8), () => _finish(generation,
            error: const TrailerError(TrailerErrorKind.loadTimeout)));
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
    final lease = _lease;
    _lease = null;
    final subscription = _subscription;
    _subscription = null;
    _player = null;
    surface = null;
    _surfaceSource = null;
    _frameTimer?.cancel();
    _frameTimer = null;
    videoVisible = false;
    muted = true;
    playing = false;
    _playbackChanging = false;
    _muteChanging = false;
    _queue = _queue.then((_) async {
      try { await subscription?.cancel(); } catch (_) {}
      if (player == null) { lease?.release(); return; }
      try { await player.stop().timeout(const Duration(seconds: 5)); } catch (_) {}
      try {
        // A timeout must not release the lease: the native player may still exist.
        await player.dispose().then<void>((_) { lease?.release(); }).timeout(const Duration(seconds: 5));
      } catch (_) {
        // Fail closed: do not create a second player if disposal failed.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _isolation.removeListener(_onEpisodeReservation);
    ++_generation;
    _timer?.cancel();
    _release();
    super.dispose();
  }
}
