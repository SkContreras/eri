import 'dart:async';
import 'package:jiruhub/services/windows_timings.dart';
import 'dart:io';
import 'package:clock/clock.dart' as timing;
import 'package:dio/dio.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/data/services/detail_trailer.dart';
import 'package:jiruhub/data/providers/trailers/trailer_resolver.dart';
import 'package:flutter/widgets.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/models/featured_media_state.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/preview_circuit_breaker.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
export 'package:jiruhub/models/featured_media_state.dart';

typedef _TrailerLookup = ({List<TrailerAsset> assets, TrailerError? error});

class FeaturedMediaController extends ChangeNotifier {
  FeaturedMediaController({PreviewSessionFactory? createSession, PlaybackIsolation? isolation,
      this.reuseYouTubeBetweenSelections = false, PreviewCircuitBreaker? circuit,
      TrailerCache? cache})
      : _createSession = createSession ?? createDesktopPreviewSession,
        _isolation = isolation ?? PlaybackIsolation.shared,
        _circuit = circuit ?? PreviewCircuitBreaker.shared,
        _cache = cache ?? TrailerCache.shared {
    _shutdownRegistration = _isolation.shutdown.register(
      name: 'featured-preview',
      close: _close,
    );
    _lastPublished = _visibleState;
    _isolation.addListener(_onEpisodeReservation);
  }

  final PlaybackIsolation _isolation;
  late final PlaybackShutdownRegistration _shutdownRegistration;
  final _pendingNativeWork = <Future<void>>{};
  ({Object error, StackTrace stack})? _releaseFailure;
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
  Future<_TrailerLookup>? _pendingAlternatives;
  bool? _recommendationLookup;
  bool _started = false;
  bool get hasStarted => _started && _player != null;
  final _visibleTime = timing.clock.stopwatch();
  bool _ready = false;
  bool _retriedUnknown = false;
  bool _surfaceConfirmedVisible = false;
  bool _scrollPaused = false, _resumeAfterScroll = false;

  /// Only the trusted Flutter geometry observer can confirm the native viewport.
  void setSurfaceVisible(bool visible) {
    if (_surfaceConfirmedVisible == visible) return;
    _surfaceConfirmedVisible = visible;
    final player = _player;
    if (player is VisibilityAwarePreviewPlayer) {
      final generation = _generation;
      unawaited(_trackNative(player.setVisible(visible)).catchError((Object _) {
        if (_current(generation) && identical(player,_player) &&
            _surfaceConfirmedVisible == visible) {
          _finish(generation, error: const TrailerError(TrailerErrorKind.playback));
        }
      }));
    }
  }
  /// Scrolling within the active Home route is not a route/lifecycle loss.
  /// Pause an existing player without discarding it while its viewport remains
  /// safe. Loading work is cancelled; the hero may select again on return.
  void setScrollPaused(bool paused) {
    if (_disposed || _scrollPaused == paused) return;
    _scrollPaused = paused;
    final player = _player;
    final generation = _generation;
    if (paused) {
      if (!_started || player == null) {
        if (state.holdsCarousel) suspend();
        return;
      }
      _visibleTime.stop();
      _timer?.cancel();
      _resumeAfterScroll = _resumeAfterScroll ||
          state == FeaturedMediaState.playing || state == FeaturedMediaState.buffering;
      if (!_resumeAfterScroll) return;
      _frameTimer?.cancel();
      playing = false;
      _state(FeaturedMediaState.paused);
      _scrollPlayback(player, generation, pause:true);
    } else {
      if (!hasStarted) return;
      _runLimit(generation);
      // Keep this intent until the playing event. A quick second scroll
      // can supersede the queued play before the host acknowledges it.
      if (_resumeAfterScroll && player != null && state == FeaturedMediaState.paused) {
        _scrollPlayback(player, generation, pause:false);
      }
    }
  }

  void _runLimit(int generation) {
    final limit = _limit;
    if (limit == null) return;
    _visibleTime.start();
    _timer = Timer(limit - _visibleTime.elapsed, () {
      if (!_current(generation) || _scrollPaused) return;
      _log(PreviewDiagnosticEvent.durationLimit);
      _finish(generation);
    });
  }

  void _scrollPlayback(PreviewPlayer player, int generation, {required bool pause}) {
    _isolation.previewCommands.enqueue(() async {
      if (!_current(generation) || !identical(player,_player) || _scrollPaused != pause) return;
      try {
        await _trackNative(pause ? player.pause() : player.play()).timeout(const Duration(seconds:5));
      } catch (_) {
        _finish(generation,error:const TrailerError(TrailerErrorKind.playback));
      }
    });
  }

  void _cancelResolution() {
    final token = _resolution;
    _resolution = null;
    _pendingAlternatives = null;
    token?.cancel('Trailer search no longer needed');
  }

  bool get _lookupAllowed {
    final recommendation = _recommendationLookup;
    return recommendation == null ||
        TrailerResolver.lookupAllowed(recommendation: recommendation);
  }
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
    scheduleMicrotask(() { if (_current(generation)) _notifyIfChanged(); });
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
  Duration? _limit = const Duration(seconds: 30);
  // Controllers sharing a playback gate also serialize native operations.
  // A separate test/session gate never inherits an old pending Future.

  // The enum is not the whole UI state: a surface may be attached while
  // loading, and an alternative can clear an error without changing phase.
  Object get _visibleState => (state, error?.kind, error?.code, surface,
      _surfaceSource, muted, playing, videoVisible);
  late Object _lastPublished;

  void _notifyIfChanged() {
    if (_disposed) return;
    final next = _visibleState;
    if (next == _lastPublished) return;
    _lastPublished = next;
    notifyListeners();
  }

  void _state(FeaturedMediaState next) {
    if (_disposed) return;
    if (state != next) {
      state = next;
      _log(PreviewDiagnosticEvent.stateChanged);
    }
    _notifyIfChanged();
  }

  void select(TrailerAsset? asset, {required bool enabled,
      HomePerformanceProfile profile = HomePerformanceProfile.balanced,
      Duration? limit, bool fullPreview = false, bool immediate = false}) {
    if (_disposed || _isolation.shutdown.isShuttingDown) return;
    final previousProfile = _profile;
    _recommendationLookup = null;
    _profile = profile;
    final requested = limit ?? profile.previewLimit;
    final capped = requested < profile.previewLimit ? requested : profile.previewLimit;
    _limit = fullPreview ? null : capped;
    final generation = ++_generation;
    _alternatives.clear();
    _retriedUnknown = false;
    _activeAsset = null;
    _log(PreviewDiagnosticEvent.selection);
    _cancelResolution();
    _started = false;
    _timer?.cancel();
    error = null;
    if (!enabled || _scrollPaused || _isolation.episodeReserved || !profile.autoplay || capped <= Duration.zero || asset == null) {
      _release();
      _state(FeaturedMediaState.idle);
      return;
    }
    // Publish the waiting phase only after the old surface is detached.
    state = FeaturedMediaState.waiting;
    _log(PreviewDiagnosticEvent.stateChanged);
    if (!_current(generation)) return;
    _prepareSelection(generation, previousProfile == profile && asset.source == TrailerSource.youtube,
        () => immediate ? _queueStart(asset, generation) : _scheduleStart(asset, generation));
  }

  /// The event stream observes the player; it does not own its native resources.
  /// Cancel detaches delivery synchronously, and generation checks reject old
  /// events even during cancellation. Never wait for the subscription's
  /// bookkeeping Future in the native command queue (a broadcast subscription
  /// can return the SDK's root-zone completed Future).
  /// Only the acknowledged reset/stop/dispose operations gate native reuse.
  void _detachEvents(StreamSubscription<PreviewEvent>? subscription) {
    if (subscription == null) return;
    try {
      unawaited(subscription.cancel().catchError((Object _) {
        // Disposal remains mandatory even when event bookkeeping fails.
      }));
    } catch (_) {
      // Generation invalidation and native disposal are still required.
    }
  }

  void _prepareSelection(int generation, bool sameProfile, void Function() start) {
    final player = _player;
    if (reuseYouTubeBetweenSelections && !_reuseDisabled &&
        sameProfile &&
        _surfaceSource == TrailerSource.youtube && surface != null &&
        player is ReusablePreviewPlayer && player.supportsReuse) {
      final subscription = _subscription;
      _subscription = null;
      _detachEvents(subscription);
      _frameTimer?.cancel();
      _visibleTime.stop();
      _resumeAfterScroll = false;
      videoVisible = false;
      playing = false;
      muted = true;
      _playbackChanging = false;
      _muteChanging = false;
      _notifyIfChanged();
      // Keep the mounted surface and exclusive lease. Old events are already
      // invalidated by the controller generation; reset must acknowledge.
      _isolation.previewCommands.enqueue(() async {
        try {
          if (!_current(generation)) return;
          if (_reuseDisabled || !player.supportsReuse) {
            throw const TrailerError(TrailerErrorKind.unavailable);
          }
          await _trackNative(player.resetForReuse()).timeout(const Duration(seconds: 5));
        } catch (_) {
          _reuseDisabled = true;
          if (_current(generation)) _release();
        }
        if (_current(generation)) start();
      });
      return;
    }
    _release();
    if (_current(generation)) {
      _notifyIfChanged();
      if (_current(generation)) start();
    }
  }

  void _queueStart(TrailerAsset asset, int generation) {
    _isolation.previewCommands.enqueue(() => _start(asset, generation));
  }

  void _scheduleStart(TrailerAsset asset, int generation) {
    _timer = Timer(_profile.previewDelay, () => _queueStart(asset, generation));
  }

  /// Resolves the active selection when embedded YouTube is enabled.
  void selectAnime(Featured anime, {required bool enabled,
      required HomePerformanceProfile profile, bool allowYouTube = false,
      Duration? limit, bool fullPreview = false, bool immediate = false,
      Future<TrailerAsset?> Function(CancelToken, bool Function())? resolve,
      Future<List<TrailerAsset>> Function(CancelToken, bool Function())? resolveAlternatives}) {
    if (_disposed || _isolation.shutdown.isShuttingDown) return;
    if (!enabled || _scrollPaused || !profile.autoplay || _isolation.episodeReserved ||
        (!allowYouTube && resolve == null && resolveAlternatives == null)) {
      select(null, enabled: enabled, profile: profile, limit: limit, fullPreview: fullPreview);
      return;
    }
    if (_disposed) return;
    final generation = ++_generation;
    _alternatives.clear();
    _retriedUnknown = false;
    _activeAsset = null;
    _log(PreviewDiagnosticEvent.selection);
    _cancelResolution();
    _timer?.cancel();
    final sameProfile = _profile == profile;
    _started = false;
    _profile = profile;
    final requested = limit ?? profile.previewLimit;
    final capped = requested < profile.previewLimit ? requested : profile.previewLimit;
    _limit = fullPreview ? null : capped;
    if (capped <= Duration.zero) { _release(); _state(FeaturedMediaState.idle); return; }
    error = null;
    // Publish the waiting phase only after the old surface is detached.
    state = FeaturedMediaState.waiting;
    _log(PreviewDiagnosticEvent.stateChanged);
    if (!_current(generation)) return;
    if (!_circuit.allows(TrailerSource.youtube)) {
      _log(PreviewDiagnosticEvent.circuitBlocked);
      _finish(generation, error: const TrailerError(TrailerErrorKind.circuitOpen));
      return;
    }
    final recommendation = anime.anilistId != null;
    _recommendationLookup = allowYouTube ? recommendation : null;
    final primary = allowYouTube
        ? TrailerResolver.preloadedYouTube(anime.youtubeId,
            recommendation: recommendation, embedding: true, cache: _cache)
        : null;
    final token = CancelToken();
    _resolution = token;
    final pending = _resolveAnime(anime, profile, token, resolve, resolveAlternatives);
    if (!_current(generation)) return;
    _pendingAlternatives = pending;

    var prepared = false;
    var delayElapsed = immediate;
    void startWhenReady() {
      if (prepared && delayElapsed && _current(generation)) {
        unawaited(_startSelection(generation, primary));
      }
    }
    if (!immediate) {
      _timer = Timer(profile.previewDelay, () {
        delayElapsed = true;
        startWhenReady();
      });
    }
    _prepareSelection(generation, sameProfile, () {
      prepared = true;
      startWhenReady();
    });
  }

  Future<_TrailerLookup> _resolveAnime(Featured anime, HomePerformanceProfile profile,
      CancelToken token,
      Future<TrailerAsset?> Function(CancelToken, bool Function())? resolve,
      Future<List<TrailerAsset>> Function(CancelToken, bool Function())? resolveAlternatives) async {
    final clock = Stopwatch()..start();
    Duration remaining() => profile.remainingPreviewResolveTime(clock.elapsed);
    bool current() => identical(_resolution, token) && !token.isCancelled &&
        !_disposed && !_isolation.episodeReserved && _lookupAllowed;
    if (!current()) return (assets: const <TrailerAsset>[], error: null);
    try {
      final List<TrailerAsset> assets;
      if (resolveAlternatives != null) {
        assets = await resolveAlternatives(token, current).timeout(remaining());
      } else if (resolve != null) {
        final asset = await resolve(token, current).timeout(remaining());
        assets = [if (asset != null) asset];
      } else if (anime.youtubeId == null) {
        // A local recommendation can be missing both trailer IDs even though
        // its detail page resolves a video. Only hydrate the visible title.
        final asset = await resolveDetailTrailer(
          title: anime.title, featured: anime, embedding: true,
          aniListId: anime.trailerAniListId ?? anime.anilistId,
          budget: profile.previewResolverBudget(clock.elapsed),
          current: current, cancelToken: token,
        ).timeout(remaining());
        assets = [if (asset != null) asset];
      } else {
        final candidates = await TrailerResolver.resolveCandidates(
          budget: profile.previewResolverBudget(clock.elapsed),
          id: anime.youtubeId, malId: anime.malId, recommendation: anime.anilistId != null,
          anilistId: anime.trailerAniListId ?? anime.anilistId,
          titles: anime.artworkAliases.isEmpty ? [anime.title] : anime.artworkAliases,
          year: anime.artworkYear, format: anime.artworkFormat,
          seasonNumber: anime.trailerSeasonNumber, hasPrequel: anime.trailerHasPrequel,
          stillCurrent: current, cancelToken: token, embedding: true,
        ).timeout(remaining());
        assets = candidates.map((candidate) => candidate.asset).toList();
      }
      return (assets: assets, error: null);
    } on TimeoutException {
      return (assets: const <TrailerAsset>[], error: const TrailerError(TrailerErrorKind.loadTimeout));
    } catch (_) {
      return (assets: const <TrailerAsset>[], error: const TrailerError(TrailerErrorKind.unavailable));
    } finally {
      if (!token.isCancelled) token.cancel('Resolution ended');
    }
  }

  Future<void> _startSelection(int generation, TrailerAsset? primary) async {
    if (!_lookupAllowed) {
      _finish(generation, error: const TrailerError(TrailerErrorKind.unavailable));
      return;
    }
    if (primary != null && !_cache.isRejected(primary, embedding: true)) {
      if (!_circuit.allows(primary.source)) {
        _log(PreviewDiagnosticEvent.circuitBlocked);
        _finish(generation, error: const TrailerError(TrailerErrorKind.circuitOpen));
      } else {
        _queueStart(primary, generation);
      }
      return;
    }

    final pending = _pendingAlternatives;
    if (pending == null) return;
    _state(FeaturedMediaState.resolving);
    final resolved = await pending;
    if (!_current(generation)) return;
    _cancelResolution();
    if (!_lookupAllowed || resolved.error != null) {
      _finish(generation, error: resolved.error ?? const TrailerError(TrailerErrorKind.unavailable));
      return;
    }

    _storeAlternatives(resolved.assets);
    final blocked = _alternatives.isNotEmpty && !_circuit.allows(TrailerSource.youtube);
    final first = _nextAlternative();
    if (first == null) {
      if (blocked) _log(PreviewDiagnosticEvent.circuitBlocked);
      _finish(generation, error: TrailerError(blocked
          ? TrailerErrorKind.circuitOpen : TrailerErrorKind.unavailable));
      return;
    }
    _queueStart(first, generation);
  }

  void _storeAlternatives(List<TrailerAsset> assets, {String? exclude}) {
    final seen = <String>{if (exclude != null) exclude};
    _alternatives.addAll(assets
        .where((asset) => !_cache.isRejected(asset, embedding: true) && seen.add(asset.reference))
        .take(exclude == null ? 3 : 2));
  }

  TrailerAsset? _nextAlternative() {
    while (_alternatives.isNotEmpty) {
      final candidate = _alternatives.removeAt(0);
      if (!_cache.isRejected(candidate, embedding: true) && _circuit.allows(candidate.source)) {
        return candidate;
      }
    }
    return null;
  }

  bool _current(int generation) => !_disposed &&
      !_isolation.shutdown.isShuttingDown && generation == _generation;

  // A command's UI timeout does not finish the underlying native operation.
  // Retain that operation until it settles so close cannot overtake it.
  Future<T> _trackNative<T>(Future<T> work) {
    final settled = work.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _pendingNativeWork.add(settled);
    unawaited(settled.then<void>((_) { _pendingNativeWork.remove(settled); }));
    return work;
  }

  Future<void> _start(TrailerAsset asset, int generation) async {
    // Explicit opt-in for a known-good video, never enabled in normal use.
    if (PreviewDiagnostics.terminalEnabled && asset.source == TrailerSource.youtube &&
        Platform.environment['SAMEERI_TRAILER_TEST_VIDEO'] == '1') {
      asset = TrailerAsset.youtube('_D0hm_akpFw')!;
      PreviewDiagnostics.trace(PreviewTraceStage.probeVideoOverride);
    }
    if (!_current(generation) || _scrollPaused || _isolation.episodeReserved) return;
    if (!_lookupAllowed) {
      _finish(generation, error: const TrailerError(TrailerErrorKind.unavailable));
      return;
    }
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
          _finish(generation, error: const TrailerError(TrailerErrorKind.unavailable, code: 'playerBusy'));
          return;
        }
        final PreviewSession? session;
        try {
          PreviewDiagnostics.trace(PreviewTraceStage.sessionCreate, generation: generation);
          session = await _createSession(asset.source, _profile);
          PreviewDiagnostics.trace(PreviewTraceStage.sessionCreated, generation: generation, hasSurface: session?.surface != null);
        } on TrailerError {
          lease.release();
          rethrow;
        } catch (_) {
          lease.release();
          throw const TrailerError(TrailerErrorKind.infrastructure);
        }
        if (!_current(generation) || _scrollPaused || _isolation.episodeReserved || !_lookupAllowed) {
          // Keep the exclusive lease until native teardown has completed.
          // No second player can be allocated if disposal fails.
          try {
            if (session == null) {
              lease.release();
            } else {
              await _disposeWithLease(session.player, lease);
            }
          } catch (error, stack) {
            _releaseFailure ??= (error: error, stack: stack);
            rethrow;
          }
          if (_current(generation)) suspend();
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
      if (!_lookupAllowed) {
        _finish(generation, error: const TrailerError(TrailerErrorKind.unavailable));
        return;
      }
      final player = _player!;
      if (player is ConfigurablePreviewDuration) {
        (player as ConfigurablePreviewDuration).setPreviewLimit(_limit);
      }
      _ready = false;
      _subscription = player.events.listen((event) => _onEvent(event, generation),
        onError: (Object _) => _finish(generation,
          error: const TrailerError(TrailerErrorKind.playback)),
        onDone: () => _finish(generation,
          error: const TrailerError(TrailerErrorKind.unavailable)));
      muted = player is PreferredPreviewAudio ? (player as PreferredPreviewAudio).preferredMuted : _profile.previewStartsMuted;
      if (_current(generation)) _notifyIfChanged();
      if (!_current(generation)) return;
      PreviewDiagnostics.trace(PreviewTraceStage.muteStart, generation: generation);
      await _trackNative(player.setMuted(muted)).timeout(const Duration(seconds: 5));
      if (!_current(generation)) return;
      PreviewDiagnostics.trace(PreviewTraceStage.loadStart, generation: generation);
      await _trackNative(player.load(asset)).timeout(_profile.previewSetupTimeout);
      if (!_current(generation)) return;
      // Some hosts can report ready before the load command returns.
      if (!_ready && !_started) _waitForPreview(generation, _profile.previewLoadTimeout);
      PreviewDiagnostics.trace(PreviewTraceStage.loadDone, generation: generation);
      PreviewDiagnostics.trace(PreviewTraceStage.playStart, generation: generation);
      await _trackNative(player.play()).timeout(const Duration(seconds: 5));
      PreviewDiagnostics.trace(PreviewTraceStage.playDone, generation: generation);
    } on TimeoutException {
      _finish(generation, error: const TrailerError(TrailerErrorKind.loadTimeout));
    } on TrailerError catch (failure) {
      _finish(generation, error: failure);
    } catch (_) {
      _finish(generation, error: const TrailerError(TrailerErrorKind.playback));
    }
  }

  void _waitForPreview(int generation, Duration timeout) {
    _timer?.cancel();
    _timer = Timer(timeout, () => _finish(generation,
      error: const TrailerError(TrailerErrorKind.loadTimeout)));
  }

  void _onEvent(PreviewEvent event, int generation) {
    if (!_current(generation)) return;
    switch (event.type) {
      case PreviewEventType.loading:
        break;
      case PreviewEventType.ready:
        if (!_ready && !_started) {
          _ready = true;
          _log(PreviewDiagnosticEvent.ready);
          _waitForPreview(generation, _profile.previewStartTimeout);
        }
        break;
      case PreviewEventType.playing:
        if (_scrollPaused) {
          final player = _player;
          if (player != null) _scrollPlayback(player,generation,pause:true);
          return;
        }
        if (!{FeaturedMediaState.loading, FeaturedMediaState.buffering, FeaturedMediaState.paused, FeaturedMediaState.playing}.contains(state)) return;
        _frameTimer?.cancel();
        videoVisible = true;
        playing = true;
        _resumeAfterScroll = false;
        if (!_started) {
          _started = true;
          _cancelResolution();
          final asset = _activeAsset;
          if (asset != null) _circuit.success(asset.source);
          _log(PreviewDiagnosticEvent.playbackStarted);
          _timer?.cancel();
          _visibleTime.reset();
          _runLimit(generation);
        }
        _state(FeaturedMediaState.playing);
        break;
      case PreviewEventType.interactionRequired:
        if (_ready && !_scrollPaused) {
          videoVisible = true;
          playing = false;
          if (!_started) _waitForPreview(generation, _profile.previewStartTimeout);
          _state(FeaturedMediaState.paused);
        }
        break;
      case PreviewEventType.paused:
        if (_started && state != FeaturedMediaState.waiting) {
          _frameTimer?.cancel();
          playing = false;
          _state(FeaturedMediaState.paused);
        }
        break;
      case PreviewEventType.buffering:
        if (_scrollPaused) return;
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
    final unknown = error?.reason == PreviewFailureReason.unknown;
    final retryable = unknown ? !_retriedUnknown : error?.retryAlternative == true;
    final canRetry = retryable && asset != null && !_started &&
        _lookupAllowed && _circuit.allows(asset.source) && !_isolation.episodeReserved;
    final next = canRetry ? _nextAlternative() : null;
    final pending = canRetry && next == null ? _pendingAlternatives : null;
    final newGeneration = ++_generation;
    if (pending == null) {
      _cancelResolution();
    } else {
      _pendingAlternatives = null;
    }
    _timer?.cancel();
    _release(failureAlreadyCounted: error?.countsForCircuit == true);
    _activeAsset = null;
    this.error = error;
    if (next != null) {
      _playAlternative(next, newGeneration, unknown: unknown);
      return;
    }
    if (pending != null) {
      _state(FeaturedMediaState.resolving);
      unawaited(_retryPending(pending, newGeneration, asset!.reference, unknown: unknown));
      return;
    }
    _alternatives.clear();
    _state(error == null ? FeaturedMediaState.finished : FeaturedMediaState.failed);
  }

  Future<void> _retryPending(Future<_TrailerLookup> pending, int generation,
      String failedReference, {required bool unknown}) async {
    final resolved = await pending;
    if (!_current(generation)) return;
    _cancelResolution();
    if (_lookupAllowed) _storeAlternatives(resolved.assets, exclude: failedReference);
    final alternative = _nextAlternative();
    if (alternative == null) {
      _state(FeaturedMediaState.failed);
      return;
    }
    _playAlternative(alternative, generation, unknown: unknown);
  }

  void _playAlternative(TrailerAsset asset, int generation, {required bool unknown}) {
    if (unknown) _retriedUnknown = true;
    _started = false;
    error = null;
    _log(PreviewDiagnosticEvent.alternative);
    _state(FeaturedMediaState.loading);
    if (_current(generation)) _queueStart(asset, generation);
  }

  void skip() => _finish(_generation);

  Future<void> togglePlayback() async {
    final player = _player;
    final generation = _generation;
    if (_scrollPaused || player == null || (state != FeaturedMediaState.playing && state != FeaturedMediaState.paused) || _playbackChanging) return;
    _playbackChanging = true;
    try {
      if (playing) {
        await _trackNative(player.pause()).timeout(const Duration(seconds: 5));
      } else {
        await _trackNative(player.play()).timeout(const Duration(seconds: 5));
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
      await _trackNative(player.setMuted(!muted)).timeout(const Duration(seconds: 5));
      if (_current(generation)) { muted = !muted; _notifyIfChanged(); }
    } catch (_) {
      _finish(generation, error: const TrailerError(TrailerErrorKind.playback));
    } finally {
      if (_current(generation)) _muteChanging = false;
    }
  }

  Future<void> _disposeWithLease(PreviewPlayer player, PreviewPlaybackLease? lease) async {
    // A delayed teardown may stop the queue, but must never authorize a
    // second native player. A real late acknowledgement still releases it.
    final disposed = WindowsTimings.shared.measure<void>(
      WindowsOperation.previewRelease, player.dispose,
    ).then((_) {
      lease?.release();
      if (_releaseFailure?.error is PreviewReleaseTimeout) _releaseFailure = null;
    });
    await disposed.timeout(const Duration(seconds: 8), onTimeout: () {
      _circuit.failure(TrailerSource.youtube,
        const TrailerError(TrailerErrorKind.infrastructure, code: 'nativeTimeout'));
      throw const PreviewReleaseTimeout();
    });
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
    _visibleTime.stop();
    _resumeAfterScroll = false;
    _frameTimer?.cancel();
    _frameTimer = null;
    videoVisible = false;
    muted = true;
    playing = false;
    _playbackChanging = false;
    _muteChanging = false;
    _detachEvents(subscription);
    if (player == null && lease == null) return;
    _isolation.previewCommands.enqueue(() async {
      if (player == null) { lease?.release(); return; }
      try {
        await WindowsTimings.shared.measure<void>(
          WindowsOperation.previewStop, player.stop,
        ).timeout(const Duration(seconds: 4));
      } catch (_) {}
      try {
        await _disposeWithLease(player, lease);
        PreviewDiagnostics.record(PreviewDiagnosticEvent.released, generation:releasedGeneration, source:releasedSource);
      } catch (error, stack) {
        _releaseFailure ??= (error: error, stack: stack);
        if (releasedSource != null && !failureAlreadyCounted) {
          _circuit.failure(releasedSource, const TrailerError(TrailerErrorKind.infrastructure));
        }
        PreviewDiagnostics.record(PreviewDiagnosticEvent.releaseFailed, generation:releasedGeneration, source:releasedSource);
        // Fail closed: do not create a second player if disposal failed.
      }
    });
  }

  /// Remains registered after widget disposal, including while a native
  /// session is still being created or a previous session is being released.
  Future<void> close() => _shutdownRegistration.close();

  Future<void> _close() {
    _disposed = true;
    _isolation.removeListener(_onEpisodeReservation);
    ++_generation;
    _cancelResolution();
    _timer?.cancel();
    _release();
    final done = Completer<void>();
    // This fence follows creation, stale-session disposal and queued releases.
    _isolation.previewCommands.enqueue(() async {
      while (_pendingNativeWork.isNotEmpty) {
        await Future.wait(List<Future<void>>.of(_pendingNativeWork));
      }
      final failure = _releaseFailure;
      if (failure == null) {
        done.complete();
      } else {
        done.completeError(failure.error, failure.stack);
      }
    });
    return done.future;
  }

  @override
  void dispose() {
    // The shutdown registration keeps failures visible to the app exit request.
    unawaited(close().catchError((Object _, StackTrace __) {}));
    super.dispose();
  }
}
