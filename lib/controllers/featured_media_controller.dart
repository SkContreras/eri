import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/data/providers/trailers/trailer_resolver.dart';
import 'package:flutter/widgets.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/models/featured_media_state.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/preview_circuit_breaker.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
export 'package:jiruhub/models/featured_media_state.dart';

class FeaturedMediaController extends ChangeNotifier {
  FeaturedMediaController({PreviewSessionFactory? createSession, PlaybackIsolation? isolation,
      this.reuseYouTubeBetweenSelections = true, PreviewCircuitBreaker? circuit,
      TrailerCache? cache})
      : _createSession = createSession ?? createDesktopPreviewSession,
        _isolation = isolation ?? PlaybackIsolation.shared,
        _circuit = circuit ?? PreviewCircuitBreaker.shared,
        _cache = cache ?? TrailerCache.shared {
    _isolation.addListener(_onEpisodeReservation);
  }

  final PlaybackIsolation _isolation;
  final PreviewCircuitBreaker _circuit;
  final TrailerCache _cache;
  final _alternatives = <TrailerAsset>[];
  TrailerAsset? _activeAsset;
  void _log(PreviewDiagnosticEvent event, {TrailerError? error}) =>
    PreviewDiagnostics.record(event, generation:_generation, source:_activeAsset?.source,
      state:state, error:error);
  final bool reuseYouTubeBetweenSelections;
  bool _reuseDisabled = false;
  CancelToken? _resolution;
  bool _started = false;
  bool _directSound = false;
  bool _surfaceConfirmedVisible = false;

  /// Only the trusted Flutter geometry observer can confirm the native viewport.
  void setSurfaceVisible(bool visible) {
    if (_surfaceConfirmedVisible == visible) return;
    _surfaceConfirmedVisible = visible;
    final player = _player;
    if (player is VisibilityAwarePreviewPlayer) {
      final generation = _generation;
      unawaited(player.setVisible(visible).catchError((Object _) {
        _finish(generation, error: const TrailerError(TrailerErrorKind.playback));
      }));
    }
  }
  void _cancelResolution() { _resolution?.cancel('Selection changed'); _resolution = null; }
  void suspend() {
    if (_disposed || (state == FeaturedMediaState.suspended && _player == null && _resolution == null)) return;
    ++_generation;
    _alternatives.clear();
    _activeAsset = null;
    _cancelResolution();
    _timer?.cancel();
    _release();
    error = null;
    state = FeaturedMediaState.suspended;
    final generation = _generation;
    scheduleMicrotask(() { if (_current(generation)) notifyListeners(); });
  }
  PreviewPlaybackLease? _lease;

  void _onEpisodeReservation() {
    if (_disposed || !_isolation.episodeReserved) return;
    suspend();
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
    if (state != next) {
      state = next;
      _log(PreviewDiagnosticEvent.stateChanged);
    }
    if (!_disposed) notifyListeners();
  }

  void select(TrailerAsset? asset, {required bool enabled,
      HomePerformanceProfile profile = HomePerformanceProfile.balanced,
      Duration? limit, bool initialSound = false}) {
    if (_disposed) return;
    // D7 allows explicit sound opt-in for direct sources only.
    _directSound = initialSound && asset?.source == TrailerSource.directVideo;
    final previousProfile = _profile;
    _profile = profile;
    final requested = limit ?? profile.previewLimit;
    _limit = requested < profile.previewLimit ? requested : profile.previewLimit;
    final generation = ++_generation;
    _alternatives.clear();
    _activeAsset = null;
    _log(PreviewDiagnosticEvent.selection);
    _cancelResolution();
    _started = false;
    _timer?.cancel();
    error = null;
    if (!enabled || _isolation.episodeReserved || !profile.autoplay || _limit <= Duration.zero || asset == null) {
      _release();
      _state(FeaturedMediaState.idle);
      return;
    }
    _state(FeaturedMediaState.waiting);
    if (!_current(generation)) return;
    _prepareSelection(generation, previousProfile == profile && asset.source == TrailerSource.youtube,
        () => _scheduleStart(asset, generation));
  }

  void _prepareSelection(int generation, bool sameProfile, void Function() start) {
    final player = _player;
    if (reuseYouTubeBetweenSelections && !_reuseDisabled &&
        sameProfile &&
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
        if (_current(generation)) start();
      });
      return;
    }
    _release();
    if (_current(generation)) start();
  }

  void _scheduleStart(TrailerAsset asset, int generation) {
    _timer = Timer(_profile.previewDelay, () {
      _queue = _queue.then((_) => _start(asset, generation));
    });
  }

  /// Resolves only the active selection. Embedded YouTube must be explicitly
  /// enabled by a validated host; the production Hero does not enable it.
  void selectAnime(Featured anime, {required bool enabled,
      required HomePerformanceProfile profile, bool allowYouTube = false,
      Duration? limit, bool initialSound = false,
      Future<TrailerAsset?> Function(CancelToken, bool Function())? resolve,
      Future<List<TrailerAsset>> Function(CancelToken, bool Function())? resolveAlternatives}) {
    final direct = TrailerResolver.direct(anime.previewUrl);
    if (!enabled || !profile.autoplay || _isolation.episodeReserved ||
        direct != null || (!allowYouTube && resolve == null && resolveAlternatives == null)) {
      select(direct, enabled: enabled, profile: profile, limit: limit, initialSound: initialSound);
      return;
    }
    if (_disposed) return;
    final generation = ++_generation;
    _alternatives.clear();
    _activeAsset = null;
    _log(PreviewDiagnosticEvent.selection);
    _cancelResolution();
    _timer?.cancel();
    final sameProfile = _profile == profile;
    _started = false;
    _profile = profile;
    _directSound = false;
    final requested = limit ?? profile.previewLimit;
    _limit = requested < profile.previewLimit ? requested : profile.previewLimit;
    if (_limit <= Duration.zero) { _release(); _state(FeaturedMediaState.idle); return; }
    error = null;
    _state(FeaturedMediaState.waiting);
    if (!_current(generation)) return;
    _prepareSelection(generation, sameProfile, () {
      _timer = Timer(profile.previewDelay, () {
        unawaited(_resolveAnime(anime, generation, resolve, resolveAlternatives));
      });
    });
  }

  Future<void> _resolveAnime(Featured anime, int generation,
      Future<TrailerAsset?> Function(CancelToken, bool Function())? resolve,
      Future<List<TrailerAsset>> Function(CancelToken, bool Function())? resolveAlternatives) async {
    if (!_current(generation)) return;
    final token = CancelToken();
    _resolution = token;
    bool current() => _current(generation) && !token.isCancelled && !_isolation.episodeReserved;
    _state(FeaturedMediaState.resolving);
    if (!current()) return;
    try {
      final List<TrailerAsset> assets;
      if (resolveAlternatives != null) {
        assets = await resolveAlternatives(token, current).timeout(_profile.previewResolveTimeout);
      } else if (resolve != null) {
        final asset = await resolve(token, current).timeout(_profile.previewResolveTimeout);
        assets = [if (asset != null) asset];
      } else {
        final candidates = await TrailerResolver.resolveCandidates(
          id: anime.youtubeId, malId: anime.malId, recommendation: anime.anilistId != null,
          anilistId: anime.trailerAniListId ?? anime.anilistId,
          titles: anime.artworkAliases.isEmpty ? [anime.title] : anime.artworkAliases,
          year: anime.artworkYear, format: anime.artworkFormat,
          seasonNumber: anime.trailerSeasonNumber, hasPrequel: anime.trailerHasPrequel,
          stillCurrent: current, cancelToken: token, embedding: true,
        ).timeout(_profile.previewResolveTimeout);
        assets = candidates.map((candidate) => candidate.asset).toList();
      }
      if (!_current(generation)) return;
      final seen = <String>{};
      var blocked = false;
      final usable = assets.where((asset) {
        if (_cache.isRejected(asset, embedding:true)) return false;
        if (!_circuit.allows(asset.source)) {
          blocked = true;
          return false;
        }
        return seen.add(asset.reference);
      }).take(3).toList();
      if (blocked) _log(PreviewDiagnosticEvent.circuitBlocked);
      if (usable.isEmpty) {
        _finish(generation, error: TrailerError(blocked
            ? TrailerErrorKind.circuitOpen : TrailerErrorKind.unavailable));
        return;
      }
      _alternatives.addAll(usable.skip(1));
      _queue = _queue.then((_) => _start(usable.first, generation));
    } on TimeoutException {
      _finish(generation, error: const TrailerError(TrailerErrorKind.loadTimeout));
    } catch (_) {
      _finish(generation, error: const TrailerError(TrailerErrorKind.unavailable));
    } finally {
      if (identical(_resolution, token)) _resolution = null;
      if (!token.isCancelled) token.cancel('Resolution ended');
    }
  }

  bool _current(int generation) => !_disposed && generation == _generation;

  Future<void> _start(TrailerAsset asset, int generation) async {
    // Explicit opt-in for a known-good video, never enabled in normal use.
    if (PreviewDiagnostics.terminalEnabled && asset.source == TrailerSource.youtube &&
        Platform.environment['SAMEERI_TRAILER_TEST_VIDEO'] == '1') {
      asset = TrailerAsset.youtube('_D0hm_akpFw')!;
      PreviewDiagnostics.trace(PreviewTraceStage.probeVideoOverride);
    }
    if (!_current(generation) || _isolation.episodeReserved) return;
    _activeAsset = asset;
    if (!_circuit.allows(asset.source)) {
      _log(PreviewDiagnosticEvent.circuitBlocked);
      _finish(generation, error: const TrailerError(TrailerErrorKind.circuitOpen));
      return;
    }
    if (_cache.isRejected(asset, embedding:true)) {
      // A previously rejected embed is not necessarily unavailable externally.
      _finish(generation, error: const TrailerError(TrailerErrorKind.unavailable));
      return;
    }
    _state(FeaturedMediaState.loading);
    _log(PreviewDiagnosticEvent.initializing);
    if (!_current(generation)) return;
    try {
      if (_player == null) {
        final lease = _isolation.tryAcquirePreview();
        if (lease == null) {
          _finish(generation, error: const TrailerError(TrailerErrorKind.unavailable));
          return;
        }
        final PreviewSession? session;
        try {
          PreviewDiagnostics.trace(PreviewTraceStage.sessionCreate, generation: generation);
          session = await _createSession(asset.source, _profile);
          PreviewDiagnostics.trace(PreviewTraceStage.sessionCreated, generation: generation, hasSurface: session?.surface != null);
        } catch (_) {
          lease.release();
          throw const TrailerError(TrailerErrorKind.infrastructure);
        }
        if (!_current(generation) || _isolation.episodeReserved) {
          // Keep the exclusive lease until native teardown has completed.
          await session?.player.dispose();
          lease.release();
          return;
        }
        _lease = lease;
        if (session == null) {
          _finish(generation, error: const TrailerError(TrailerErrorKind.unsupported));
          return;
        }
        final player = session.player;
        _player = player;
        surface = session.surface;
        _surfaceSource = asset.source;
        PreviewDiagnostics.trace(PreviewTraceStage.surfaceAttached, generation: generation, hasSurface: surface != null);
      }
      final player = _player!;
      _subscription = player.events.listen((event) => _onEvent(event, generation),
        onError: (Object _) => _finish(generation,
          error: const TrailerError(TrailerErrorKind.playback)),
        onDone: () => _finish(generation,
          error: const TrailerError(TrailerErrorKind.unavailable)));
      _timer = Timer(_profile.previewLoadTimeout, () => _finish(generation,
        error: const TrailerError(TrailerErrorKind.loadTimeout)));
      muted = !_directSound || asset.source != TrailerSource.directVideo;
      if (_current(generation)) notifyListeners();
      if (!_current(generation)) return;
      PreviewDiagnostics.trace(PreviewTraceStage.muteStart, generation: generation);
      await player.setMuted(muted).timeout(const Duration(seconds: 5));
      if (!_current(generation)) return;
      PreviewDiagnostics.trace(PreviewTraceStage.loadStart, generation: generation);
      await player.load(asset).timeout(const Duration(seconds: 8));
      if (!_current(generation)) return;
      PreviewDiagnostics.trace(PreviewTraceStage.loadDone, generation: generation);
      PreviewDiagnostics.trace(PreviewTraceStage.playStart, generation: generation);
      await player.play().timeout(const Duration(seconds: 5));
      PreviewDiagnostics.trace(PreviewTraceStage.playDone, generation: generation);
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
        break;
      case PreviewEventType.ready:
        if (_activeAsset != null) _circuit.success(_activeAsset!.source);
        _log(PreviewDiagnosticEvent.ready);
        break;
      case PreviewEventType.playing:
        if (!{FeaturedMediaState.loading, FeaturedMediaState.buffering, FeaturedMediaState.paused, FeaturedMediaState.playing}.contains(state)) return;
        _frameTimer?.cancel();
        videoVisible = true;
        playing = true;
        if (!_started) {
          _started = true;
          _circuit.success(_activeAsset!.source);
          _log(PreviewDiagnosticEvent.playbackStarted);
          _timer?.cancel();
          _timer = Timer(_limit, () {
            if (_current(generation)) _log(PreviewDiagnosticEvent.durationLimit);
            _finish(generation);
          });
        }
        _state(FeaturedMediaState.playing);
        break;
      case PreviewEventType.paused:
        if (_started && state != FeaturedMediaState.waiting) {
          _frameTimer?.cancel();
          playing = false;
          _state(FeaturedMediaState.paused);
        }
        break;
      case PreviewEventType.buffering:
      case PreviewEventType.frameUnavailable:
        if ({FeaturedMediaState.loading, FeaturedMediaState.playing,
            FeaturedMediaState.paused, FeaturedMediaState.buffering}.contains(state)) {
          videoVisible = false;
          playing = false;
          if (_started && state != FeaturedMediaState.buffering) {
            _frameTimer?.cancel();
            _frameTimer = Timer(_profile.previewBufferTimeout, () => _finish(generation,
              error: const TrailerError(TrailerErrorKind.loadTimeout)));
          }
          _state(FeaturedMediaState.buffering);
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
    final asset = _activeAsset;
    if (error != null) {
      _log(PreviewDiagnosticEvent.failure, error:error);
      _log(PreviewDiagnosticEvent.staticArtwork);
      if (asset != null) {
        _circuit.failure(asset.source, error);
        if (error.retryAlternative) {
          _cache.reject(asset, embedOnly:error.reason == PreviewFailureReason.embeddingDenied);
        }
      }
    }
    final canRetry = error?.retryAlternative == true && asset != null &&
      !_started && _circuit.allows(asset.source) && !_isolation.episodeReserved;
    TrailerAsset? next;
    if (canRetry) {
      while (_alternatives.isNotEmpty && next == null) {
        final candidate = _alternatives.removeAt(0);
        if (!_cache.isRejected(candidate, embedding:true) && _circuit.allows(candidate.source)) next = candidate;
      }
    }
    final newGeneration = ++_generation;
    _cancelResolution();
    _timer?.cancel();
    _release(failureAlreadyCounted: error?.reason == PreviewFailureReason.nativeInfrastructure);
    _activeAsset = null;
    this.error = error;
    if (next != null) {
      final alternative = next;
      _started = false;
      this.error = null;
      _log(PreviewDiagnosticEvent.alternative);
      _state(FeaturedMediaState.loading);
      if (_current(newGeneration)) {
        _queue = _queue.then((_) => _start(alternative, newGeneration));
      }
      return;
    }
    _alternatives.clear();
    _state(error == null ? FeaturedMediaState.finished : FeaturedMediaState.failed);
  }

  void skip() => _finish(_generation);

  Future<void> togglePlayback() async {
    final player = _player;
    final generation = _generation;
    if (player == null || (state != FeaturedMediaState.playing && state != FeaturedMediaState.paused) || _playbackChanging) return;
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

  void _release({bool failureAlreadyCounted = false}) {
    final releasedSource = _surfaceSource;
    final releasedGeneration = _generation;
    final player = _player;
    final lease = _lease;
    _lease = null;
    final subscription = _subscription;
    _subscription = null;
    _player = null;
    surface = null;
    _surfaceSource = null;
    _surfaceConfirmedVisible = false;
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
        await player.dispose().then<void>((_) {
          lease?.release();
          PreviewDiagnostics.record(PreviewDiagnosticEvent.released, generation:releasedGeneration, source:releasedSource);
        }).timeout(const Duration(seconds: 5));
      } catch (_) {
        if (releasedSource != null && !failureAlreadyCounted) {
          _circuit.failure(releasedSource, const TrailerError(TrailerErrorKind.infrastructure));
        }
        PreviewDiagnostics.record(PreviewDiagnosticEvent.releaseFailed, generation:releasedGeneration, source:releasedSource);
        // Fail closed: do not create a second player if disposal failed.
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _isolation.removeListener(_onEpisodeReservation);
    ++_generation;
    _cancelResolution();
    _timer?.cancel();
    _release();
    super.dispose();
  }
}
