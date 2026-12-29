import 'dart:async';
import 'package:jiruhub/services/windows_timings.dart';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/profiles/profile_activity.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/media/music_playback.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/windows_vanguard.dart';

export 'package:jiruhub/services/media/music_playback.dart'
    show
        MusicPlaybackBackend,
        MusicPlaybackFactory,
        MusicSource,
        MusicSourceFactory;

enum MusicPlaybackState { idle, loading, playing, paused }

enum MusicPlaybackIssue { disabled, busy, unavailable, failed }

/// Owned by the desktop session for the library, or by one anime detail.
/// Loading a queue or switching views never starts playback.
class MusicController extends ChangeNotifier {
  MusicController({
    MusicPlaybackFactory? createPlayer,
    MusicSourceFactory? createSource,
    this.preferVideo = false,
    PlaybackFeed? activity,
    bool? allowYouTube,
    PlaybackIsolation? isolation,
    bool enabled = false,
  }) : _createPlayer =
           createSource ??
           (createPlayer == null ? createMusicPlayer : (_) => createPlayer()),
       _activity = activity ?? PlaybackFeed.shared,
       _youtubeOverride = allowYouTube,
       _isolation = isolation ?? PlaybackIsolation.shared,
       _enabled = enabled {
    _shutdownRegistration = _isolation.shutdown.register(
      name: 'music',
      close: _close,
    );
    _isolation.addListener(_episodeChanged);
    VanguardGuard.shared.addListener(_compatibilityChanged);
  }

  final MusicSourceFactory _createPlayer;
  final bool preferVideo;
  final bool? _youtubeOverride;
  bool get _allowYouTube =>
      !VanguardGuard.shared.protected &&
      (_youtubeOverride ?? (preferVideo && embeddedYouTubeAvailable));

  void _compatibilityChanged() {
    if (_disposed) return;
    if (VanguardGuard.shared.protected &&
        (_source == MusicSource.youtube || _source == MusicSource.video)) {
      unawaited(stop());
    } else {
      notifyListeners();
    }
  }

  bool _youtubeSurfaceFits = true;
  bool _floating = false, _audioOnly = false;

  /// The same decoder and playback lease follow the user through desktop
  /// tabs. Embedded web players cannot play outside their visible page.
  Future<void> setFloating(bool floating, {bool audioOnly = false}) async {
    if (_disposed) return;
    _floating = floating;
    if (floating &&
        _source == MusicSource.youtube &&
        _state != MusicPlaybackState.idle) {
      _audioOnly = audioOnly;
      return stop();
    }
    final suppress = floating && audioOnly;
    if (_audioOnly == suppress) return;
    _audioOnly = suppress;
    final player = _player;
    if (player is! MusicVideoOutput || _source != MusicSource.video) return;
    final generation = _generation;
    await _enqueue(() async {
      if (!_current(generation) ||
          !identical(_player, player) ||
          suppress != _audioOnly) {
        return;
      }
      try {
        await (player as MusicVideoOutput).setVideoEnabled(!suppress);
      } catch (_) {
        if (_current(generation)) _fail();
      }
    });
  }

  bool _muted = false;
  double _volume = 100;
  double get volume => _volume;

  /// Supplied only by the music library. The detail page never starts a
  /// new song without an explicit action.
  Iterable<AnimeTheme> Function(AnimeTheme)? relatedAtEnd;
  bool _autoAdvance = false, _repeat = false;
  MusicSource? _source;
  Widget? _surface;

  Widget? get surface =>
      _source == MusicSource.youtube && _completed ? null : _surface;
  bool get canSeek =>
      !_pausedForPreview &&
      _duration > Duration.zero &&
      !loading &&
      !(_source == MusicSource.youtube && _completed);
  MusicSource? get source => _source;
  bool get muted => _muted;
  bool get autoAdvance => _autoAdvance;
  bool get repeat => _repeat;

  Future<Uint8List?> sampleFrame() async {
    final generation = _generation;
    final player = _player;
    if (!playing ||
        !_current(generation) ||
        _source != MusicSource.video ||
        _audioOnly ||
        player is! MusicFrameSampler) {
      return null;
    }
    try {
      final pixels = await (player as MusicFrameSampler).sampleFrame();
      return playing && _current(generation) && identical(player, _player)
          ? pixels
          : null;
    } catch (_) {
      // A decoder without an available frame must never interrupt playback.
      return null;
    }
  }

  void setYouTubeSurfaceFits(bool fits) => _youtubeSurfaceFits = fits;

  void setAutoAdvance(bool value) {
    _autoAdvance = value;
    _notify();
  }

  void setRepeat(bool value) {
    _repeat = value;
    _notify();
  }

  Uri? _uri(AnimeTheme theme, MusicSource source) {
    if (theme.spoiler) return null;
    return switch (source) {
      MusicSource.audio => AnimeTheme.trustedMediaUri(theme.audioUrl),
      MusicSource.video => _videoUri(theme),
      MusicSource.youtube =>
        !_floating && _allowYouTube && theme.youtubeId != null
            ? Uri.https('www.youtube.com', '/watch', {'v': theme.youtubeId})
            : null,
    };
  }

  static Uri? _videoUri(AnimeTheme theme) {
    final uri = AnimeTheme.trustedMediaUri(theme.videoUrl);
    return uri?.host == 'v.animethemes.moe' && uri!.path.endsWith('.webm')
        ? uri
        : null;
  }

  List<MusicSource> sourcesFor(AnimeTheme theme) => [
    if (preferVideo && _uri(theme, MusicSource.video) != null)
      MusicSource.video,
    if (_uri(theme, MusicSource.youtube) != null) MusicSource.youtube,
    if (_uri(theme, MusicSource.audio) != null) MusicSource.audio,
  ];

  MusicSource? _firstSource(AnimeTheme theme) => sourcesFor(theme)
      .where((source) => source != MusicSource.youtube || _youtubeSurfaceFits)
      .firstOrNull;

  Future<void> toggleMute() {
    _muted = !_muted;
    if (!_muted && _volume == 0) _volume = 75;
    return _applyVolume();
  }

  Future<void> setVolume(double value) {
    if (!value.isFinite) return Future.value();
    _volume = value.clamp(0.0, 100.0);
    _muted = _volume == 0;
    return _applyVolume();
  }

  Future<void> _setBackendVolume(MusicPlaybackBackend backend) async {
    if (backend is MusicVolume) {
      await (backend as MusicVolume).setVolume(_muted ? 0 : _volume);
    } else if (backend is MusicVideoSurface) {
      await (backend as MusicVideoSurface).setMuted(_muted);
    }
  }

  Future<void> _applyVolume() async {
    final player = _player;
    _notify();
    if (player == null) return;
    final generation = _generation;
    await _enqueue(() async {
      if (_current(generation) && identical(_player, player)) {
        await _setBackendVolume(player);
      }
    });
  }

  void _cancelPendingSurface() {
    final player = _player;
    if (player is MusicVideoSurface) (player as MusicVideoSurface).cancelLoad();
  }

  final PlaybackIsolation _isolation;
  late final PlaybackShutdownRegistration _shutdownRegistration;
  final _subscriptions = <StreamSubscription<Object?>>[];
  List<AnimeTheme> _queue = const [];
  MusicPlaybackBackend? _player;
  PreviewPlaybackLease? _lease;
  int? _index;
  int _generation = 0;
  bool _enabled;
  bool _disposed = false;
  bool _completed = false;
  bool _pausedForPreview = false;

  /// Includes a pending start so Home can release its player before a song
  /// is allocated on the same native queue.
  bool get usesPlayback => !_pausedForPreview && _state != MusicPlaybackState.idle;

  /// Yield the exclusive decoder on an explicit switch to a Home trailer.
  /// Keep the queue, source, volume and position for the user's next Play.
  void pauseForPreview() {
    if (_disposed || !usesPlayback) return;
    ++_generation;
    _cancelPendingSurface();
    _detachEvents();
    _pausedForPreview = true;
    _surface = null;
    _state = MusicPlaybackState.paused;
    // Queue teardown before notifying Home. A replacement cannot start
    // until native disposal completes, even if the song was still loading.
    unawaited(_enqueue(_disposePlayer));
    _notify();
  }
  ({Object error, StackTrace stack})? _releaseFailure;

  MusicPlaybackState _state = MusicPlaybackState.idle;
  MusicPlaybackIssue? _issue;
  // Clock ticks have their own channel. Queue, artwork and video listeners
  // only need notifications for changes to the player itself.
  final _playhead = ValueNotifier(Duration.zero);
  Listenable get positionChanges => _playhead;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  List<AnimeTheme> get queue => _queue;
  bool get enabled => _enabled;
  bool get isDisposed => _disposed;
  int? get currentIndex => _index;
  AnimeTheme? get current => _index == null ? null : _queue[_index!];
  MusicPlaybackState get state => _state;
  MusicPlaybackIssue? get issue => _issue;
  Duration get position => _position;
  Duration get duration => _duration;
  bool get playing => _state == MusicPlaybackState.playing;
  bool get loading => _state == MusicPlaybackState.loading;
  bool get canPrevious => _adjacent(-1) != null;
  bool get canNext => _adjacent(1) != null;

  bool _current(int generation) =>
      !_disposed &&
      !_isolation.shutdown.isShuttingDown &&
      _enabled &&
      generation == _generation &&
      !_isolation.episodeReserved;

  final PlaybackFeed _activity;
  AnimeTheme? _reported;

  void _notify() {
    // Time and volume events never republish the current track.
    final track = !_disposed && playing && !_completed ? current : null;
    if (!identical(track, _reported)) {
      _reported = track;
      _activity.report(this, track == null ? null : ActivityItem.song(track));
    }
    if (!_disposed) {
      _playhead.value = _position;
      notifyListeners();
    }
  }

  /// Cancels in-flight creation synchronously. Turning the permission back on
  /// cannot make an operation from the previous permission generation valid.
  void setEnabled(bool enabled) {
    if (_disposed || _enabled == enabled) return;
    _enabled = enabled;
    if (!enabled) {
      _queue = const [];
      _index = null;
      unawaited(stop());
    } else {
      _issue = null;
      _notify();
    }
  }

  /// Keeps an unchanged active theme during metadata refresh. A different
  /// release, a removed theme or changed audio URL stops the old player.
  void setQueue(List<AnimeTheme> themes) {
    if (_disposed) return;
    final previous = current;
    final keys = <String>{};
    _queue = List<AnimeTheme>.unmodifiable(
      themes.where((theme) => keys.add(theme.key)),
    );
    final matching = previous == null
        ? -1
        : _queue.indexWhere(
            (theme) =>
                theme.key == previous.key &&
                (_source == null ||
                    _uri(theme, _source!) == _uri(previous, _source!)),
          );
    _index = matching < 0 ? null : matching;
    if (previous != null && matching < 0) {
      unawaited(stop());
    } else {
      _notify();
    }
  }

  int? _adjacent(int direction) {
    var index = _index ?? (direction > 0 ? -1 : _queue.length);
    while (true) {
      index += direction;
      if (index < 0 || index >= _queue.length) return null;
      if (_firstSource(_queue[index]) != null) return index;
    }
  }

  Future<void> previous() async {
    final target = _adjacent(-1);
    if (target != null) await play(target);
  }

  Future<void> next() async {
    final target = _adjacent(1);
    if (target != null) await play(target);
  }

  Future<void> toggle([int? index]) async {
    final target = index ?? _index;
    if (target == null) return;
    if (target == _index && playing) {
      await pause();
    } else {
      await play(target, via: target == _index ? _source : null);
    }
  }

  Future<void> _advance() async {
    final theme = current;
    if (theme == null || !_enabled || !_autoAdvance || _disposed) return;
    // Never switch to a third-party web player as a side effect of autoplay.
    MusicSource? automatic(AnimeTheme other) =>
        sourcesFor(other).where((s) => s != MusicSource.youtube).firstOrNull;
    for (var i = _index! + 1; i < _queue.length; i++) {
      final via = automatic(_queue[i]);
      if (via != null) return play(i, via: via);
    }
    final additions = relatedAtEnd?.call(theme);
    if (additions == null || _queue.length >= 500) return;
    final known = _queue.map((e) => e.key).toSet();
    final next = additions
        .where((e) => !e.spoiler && known.add(e.key) && automatic(e) != null)
        .firstOrNull;
    if (next == null) return;
    setQueue([..._queue, next]);
    if (_autoAdvance && current?.key == theme.key && _completed) {
      await play(_queue.length - 1, via: automatic(next));
    }
  }

  /// The only allocation path. Automatic transitions require explicit opt-in.
  Future<void> play(int index, {MusicSource? via}) async {
    if (_disposed || _isolation.shutdown.isShuttingDown) return;
    if (!_enabled) {
      _issue = MusicPlaybackIssue.disabled;
      _notify();
      return;
    }
    if (index < 0 || index >= _queue.length) return;
    final theme = _queue[index];
    final selected = via ?? _firstSource(theme);
    final uri = selected == null ? null : _uri(theme, selected);
    if (uri == null || selected == null) {
      _issue = MusicPlaybackIssue.unavailable;
      _notify();
      return;
    }
    // A second tap may arrive before the asynchronous player factory returns.
    if (_index == index && _source == selected && loading) return;
    if (_index == index &&
        _source == selected &&
        !(selected == MusicSource.youtube && _completed) &&
        _player != null &&
        _issue == null &&
        _state != MusicPlaybackState.idle) {
      if (playing) return;
      await _resume();
      return;
    }

    final resumeAt = _pausedForPreview && !_completed && index == _index &&
            selected == _source
        ? _position
        : Duration.zero;
    _pausedForPreview = false;
    final generation = ++_generation;
    _cancelPendingSurface();
    _detachEvents();
    _source = selected;
    _surface = null;
    _index = index;
    _position = Duration.zero;
    _duration = Duration.zero;
    _completed = false;
    _issue = null;
    _state = MusicPlaybackState.loading;
    _notify();
    await _enqueue(() async {
      // A previous native operation may still be settling. Never create the
      // replacement until its real disposal has completed.
      await _disposePlayer();
      if (!_current(generation)) {
        if (!_disposed && generation == _generation) {
          _state = MusicPlaybackState.idle;
          _issue = MusicPlaybackIssue.busy;
          _notify();
        }
        return;
      }
      final lease = _isolation.tryAcquirePreview();
      if (lease == null) {
        _state = MusicPlaybackState.idle;
        _issue = MusicPlaybackIssue.busy;
        _notify();
        return;
      }
      _lease = lease;
      try {
        final player = await _createPlayer(selected);
        _player = player;
        if (!_current(generation)) {
          await _disposePlayer();
          return;
        }
        final visual = player is MusicVideoSurface
            ? player as MusicVideoSurface
            : null;
        _surface = visual?.surface;
        _notify();
        _listen(player, generation);
        await player.open(uri.toString());
        if (!_current(generation)) {
          await _disposePlayer();
          return;
        }
        if (_audioOnly &&
            selected == MusicSource.video &&
            player is MusicVideoOutput) {
          await (player as MusicVideoOutput).setVideoEnabled(false);
        }
        await _setBackendVolume(player);
        if (_current(generation) && resumeAt > Duration.zero) {
          await player.seek(resumeAt);
          if (_current(generation)) _position = resumeAt;
        }
        if (!_current(generation)) {
          await _disposePlayer();
          return;
        }
        await player.play();
        if (!_current(generation)) {
          await _disposePlayer();
          return;
        }
        if (_state == MusicPlaybackState.loading) {
          _state = _completed || selected == MusicSource.youtube
              ? MusicPlaybackState.paused
              : MusicPlaybackState.playing;
        }
        _notify();
      } catch (_) {
        if (_current(generation)) {
          ++_generation;
          _surface = null;
          _state = MusicPlaybackState.idle;
          _issue = MusicPlaybackIssue.failed;
          _notify();
        }
        await _disposePlayer();
      }
    });
  }

  Future<void> _resume() async {
    final player = _player;
    final generation = _generation;
    if (player == null || !_current(generation)) return;
    await _enqueue(() async {
      if (!_current(generation) || !identical(player, _player)) return;
      try {
        if (_completed) {
          await player.seek(Duration.zero);
          if (!_current(generation)) return;
          _position = Duration.zero;
          _completed = false;
        }
        await player.play();
        if (_current(generation) && _source != MusicSource.youtube) {
          _state = _completed
              ? MusicPlaybackState.paused
              : MusicPlaybackState.playing;
          _notify();
        }
      } catch (_) {
        if (_current(generation)) _fail();
      }
    });
  }

  Future<void> pause() async {
    final player = _player;
    final generation = _generation;
    if (player == null || !_current(generation)) return;
    await _enqueue(() async {
      if (!_current(generation) || !identical(player, _player)) return;
      try {
        await player.pause();
        if (_current(generation)) {
          _state = MusicPlaybackState.paused;
          _notify();
        }
      } catch (_) {
        if (_current(generation)) _fail();
      }
    });
  }

  Future<void> seek(Duration position) async {
    final player = _player;
    final generation = _generation;
    if (player == null || !_current(generation) || !canSeek) {
      return;
    }
    final target = Duration(
      milliseconds: position.inMilliseconds
          .clamp(0, _duration.inMilliseconds)
          .toInt(),
    );
    await _enqueue(() async {
      if (!_current(generation) || !identical(player, _player)) return;
      try {
        await player.seek(target);
        if (_current(generation)) {
          _position = target;
          _completed = target >= _duration;
          _notify();
        }
      } catch (_) {
        if (_current(generation)) _fail();
      }
    });
  }

  void _listen(MusicPlaybackBackend player, int generation) {
    bool active() => _current(generation) && identical(player, _player);
    _subscriptions.addAll([
      player.playing.listen((playing) {
        if (!active()) return;
        if (playing || _state != MusicPlaybackState.loading) {
          final next = playing
              ? MusicPlaybackState.playing
              : MusicPlaybackState.paused;
          if (next == _state) return;
          _state = next;
          _notify();
        }
      }),
      player.position.listen((position) {
        if (!active()) return;
        _position = position < Duration.zero ? Duration.zero : position;
        if (_duration > Duration.zero && _position > _duration) {
          _position = _duration;
        }
        _playhead.value = _position;
      }),
      player.duration.listen((duration) {
        if (!active()) return;
        final next = duration < Duration.zero ? Duration.zero : duration;
        if (next == _duration) return;
        _duration = next;
        if (_duration > Duration.zero && _position > _duration) {
          _position = _duration;
        }
        _notify();
      }),
      player.completed.listen((completed) {
        if (!active() || !completed || _completed) return;
        _completed = true;
        if (_duration > Duration.zero) _position = _duration;
        _state = MusicPlaybackState.paused;
        _notify();
        if (_repeat) {
          unawaited(play(_index!, via: _source));
        } else if (_autoAdvance) {
          unawaited(_advance());
        }
      }),
      player.errors.listen((_) {
        if (active()) _fail();
      }),
    ]);
  }

  void _fail() {
    unawaited(_stop(issue: MusicPlaybackIssue.failed));
  }

  void _episodeChanged() {
    if (!_disposed && _isolation.episodeReserved) unawaited(stop());
  }

  /// Invalidates starts immediately and completes only after actual native
  /// disposal. reserveEpisode().ready observes the same lease release.
  Future<void> stop() => _stop();

  Future<void> _stop({MusicPlaybackIssue? issue}) {
    ++_generation;
    _cancelPendingSurface();
    _detachEvents();
    _surface = null;
    _state = MusicPlaybackState.idle;
    _pausedForPreview = false;
    _issue = issue;
    _position = Duration.zero;
    _duration = Duration.zero;
    _completed = false;
    _notify();
    return _enqueue(_disposePlayer);
  }

  void _detachEvents() {
    final subscriptions = List<StreamSubscription<Object?>>.of(_subscriptions);
    _subscriptions.clear();
    for (final subscription in subscriptions) {
      try {
        unawaited(subscription.cancel().catchError((Object _) {}));
      } catch (_) {
        // The generation is already invalid; native cleanup still runs.
      }
    }
  }

  Future<void> _disposePlayer() async {
    _detachEvents();
    final player = _player;
    final lease = _lease;
    _player = null;
    _lease = null;
    if (player != null) {
      try {
        await WindowsTimings.shared.measure<void>(
          WindowsOperation.musicStop,
          player.stop,
        );
      } catch (_) {
        // stop failure does not excuse releasing the native player.
      }
      // Fail closed if disposal fails. A second native player must not be
      // created while this one might still own audio resources.
      try {
        await WindowsTimings.shared.measure<void>(
          WindowsOperation.musicRelease,
          player.dispose,
        );
      } catch (error, stack) {
        // UI commands report a playback issue, but application shutdown must
        // also retain the failed native release instead of accepting exit.
        _releaseFailure ??= (error: error, stack: stack);
        rethrow;
      }
    }
    lease?.release();
  }

  Future<void> _enqueue(Future<void> Function() operation) {
    final done = Completer<void>();
    _isolation.previewCommands.enqueue(() async {
      try {
        await operation();
      } catch (_) {
        if (!_disposed) {
          _state = MusicPlaybackState.idle;
          _issue = MusicPlaybackIssue.failed;
          _notify();
        }
      } finally {
        done.complete();
      }
    });
    return done.future;
  }

  /// The registration outlives the widget until this close actually settles.
  Future<void> close() => _shutdownRegistration.close();

  Future<void> _close() {
    _disposed = true;
    _enabled = false;
    _isolation.removeListener(_episodeChanged);
    VanguardGuard.shared.removeListener(_compatibilityChanged);
    // The queued stop also waits for a pending creation or open. Those paths
    // see the invalidated generation and dispose their result without playing.
    return _stop().then((_) {
      final failure = _releaseFailure;
      if (failure != null) {
        Error.throwWithStackTrace(failure.error, failure.stack);
      }
    });
  }

  @override
  void dispose() {
    // The coordinator retains the error for the exit request. Widget disposal
    // cannot await it and must not produce a separate unhandled zone error.
    unawaited(close().catchError((Object _, StackTrace __) {}));
    _playhead.dispose();
    super.dispose();
  }
}
