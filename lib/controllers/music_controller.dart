import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:media_kit/media_kit.dart';

enum MusicPlaybackState { idle, loading, playing, paused }

enum MusicPlaybackIssue { disabled, busy, unavailable, failed }

/// Small injectable boundary around the native audio player. The factory is
/// invoked only while this controller owns the exclusive preview lease.
abstract interface class MusicPlaybackBackend {
  Stream<bool> get playing;
  Stream<bool> get completed;
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<String> get errors;
  Future<void> open(String url);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}

typedef MusicPlaybackFactory = FutureOr<MusicPlaybackBackend> Function();

class _MediaKitMusicBackend implements MusicPlaybackBackend {
  _MediaKitMusicBackend()
    : _player = Player(
        configuration: const PlayerConfiguration(title: 'Sameeri — Music'),
      );

  final Player _player;

  @override
  Stream<bool> get playing => _player.stream.playing;
  @override
  Stream<bool> get completed => _player.stream.completed;
  @override
  Stream<Duration> get position => _player.stream.position;
  @override
  Stream<Duration> get duration => _player.stream.duration;
  @override
  Stream<String> get errors => _player.stream.error;

  @override
  Future<void> open(String url) => _player.open(Media(url), play: false);
  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> dispose() => _player.dispose();
}

/// Audio for one detail page. Loading a queue or changing tabs never starts
/// playback. Dispose the controller with the page, rather than with its tab.
class MusicController extends ChangeNotifier {
  MusicController({
    MusicPlaybackFactory? createPlayer,
    PlaybackIsolation? isolation,
    bool enabled = false,
  }) : _createPlayer = createPlayer ?? _MediaKitMusicBackend.new,
       _isolation = isolation ?? PlaybackIsolation.shared,
       _enabled = enabled {
    _isolation.addListener(_episodeChanged);
  }

  final MusicPlaybackFactory _createPlayer;
  final PlaybackIsolation _isolation;
  final _subscriptions = <StreamSubscription<Object?>>[];
  List<AnimeTheme> _queue = const [];
  MusicPlaybackBackend? _player;
  PreviewPlaybackLease? _lease;
  int? _index;
  int _generation = 0;
  bool _enabled;
  bool _disposed = false;
  bool _completed = false;
  Future<void>? _closed;

  MusicPlaybackState _state = MusicPlaybackState.idle;
  MusicPlaybackIssue? _issue;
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
      _enabled &&
      generation == _generation &&
      !_isolation.episodeReserved;

  void _notify() {
    if (!_disposed) notifyListeners();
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
                theme.audioUrl == previous.audioUrl,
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
      if (_queue[index].playable) return index;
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
      await play(target);
    }
  }

  /// The only entry point that allocates a player. It is called by a user
  /// action; queue completion does not automatically start another song.
  Future<void> play(int index) async {
    if (_disposed) return;
    if (!_enabled) {
      _issue = MusicPlaybackIssue.disabled;
      _notify();
      return;
    }
    if (index < 0 || index >= _queue.length) return;
    final theme = _queue[index];
    final uri = AnimeTheme.trustedMediaUri(theme.audioUrl);
    if (uri == null) {
      _issue = MusicPlaybackIssue.unavailable;
      _notify();
      return;
    }
    if (_index == index &&
        _player != null &&
        _issue == null &&
        _state != MusicPlaybackState.idle) {
      if (playing || loading) return;
      await _resume();
      return;
    }

    final generation = ++_generation;
    _detachEvents();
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
        final player = await _createPlayer();
        _player = player;
        if (!_current(generation)) {
          await _disposePlayer();
          return;
        }
        _listen(player, generation);
        await player.open(uri.toString());
        if (!_current(generation)) {
          await _disposePlayer();
          return;
        }
        await player.play();
        if (!_current(generation)) {
          await _disposePlayer();
          return;
        }
        _state = _completed
            ? MusicPlaybackState.paused
            : MusicPlaybackState.playing;
        _notify();
      } catch (_) {
        if (_current(generation)) {
          ++_generation;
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
        if (_current(generation)) {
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
    if (player == null || !_current(generation) || _duration <= Duration.zero) {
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
          _state = playing
              ? MusicPlaybackState.playing
              : MusicPlaybackState.paused;
          _notify();
        }
      }),
      player.position.listen((position) {
        if (!active()) return;
        _position = position < Duration.zero ? Duration.zero : position;
        if (_duration > Duration.zero && _position > _duration) {
          _position = _duration;
        }
        _notify();
      }),
      player.duration.listen((duration) {
        if (!active()) return;
        _duration = duration < Duration.zero ? Duration.zero : duration;
        if (_duration > Duration.zero && _position > _duration) {
          _position = _duration;
        }
        _notify();
      }),
      player.completed.listen((completed) {
        if (!active() || !completed) return;
        _completed = true;
        if (_duration > Duration.zero) _position = _duration;
        _state = MusicPlaybackState.paused;
        _notify();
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
    _detachEvents();
    _state = MusicPlaybackState.idle;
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
        await player.stop();
      } catch (_) {
        // stop failure does not excuse releasing the native player.
      }
      // Fail closed if disposal fails. A second native player must not be
      // created while this one might still own audio resources.
      await player.dispose();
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

  Future<void> close() {
    final existing = _closed;
    if (existing != null) return existing;
    _disposed = true;
    _enabled = false;
    _isolation.removeListener(_episodeChanged);
    final closing = _stop();
    _closed = closing;
    return closing;
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
