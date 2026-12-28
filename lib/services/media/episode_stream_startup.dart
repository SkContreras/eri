import 'dart:async';

import 'package:jiruhub/services/media/episode_media_info.dart';
import 'package:media_kit/media_kit.dart';

final _openFailure = RegExp(
  r'\b(403|404|410)\b|failed to open|unrecognized file format|connection refused',
  caseSensitive: false,
);

/// A paused open can return before mpv publishes the duration. In particular
/// don't seek an already finished download straight back to EOF. Bound the
/// wait and release the listener even when the route closes during startup.
Future<Duration> offlineResumePosition(
  int savedSeconds,
  Duration duration,
  Stream<Duration> updates, {
  Duration timeout = const Duration(seconds: 2),
  Future<void>? closing,
}) async {
  if (savedSeconds <= 0) return Duration.zero;
  if (duration.inSeconds <= 0) {
    final ready = Completer<Duration>();
    void finish(Duration value) {
      if (!ready.isCompleted) ready.complete(value);
    }
    final subscription = updates.listen((value) {
      if (value.inSeconds > 0) finish(value);
    }, onDone: () => finish(Duration.zero), onError: (Object _) => finish(Duration.zero));
    try {
      duration = await Future.any([
        ready.future,
        if (closing != null) closing.then((_) => Duration.zero),
      ]).timeout(timeout, onTimeout: () => Duration.zero);
    } finally {
      await subscription.cancel();
    }
  }
  if (duration.inSeconds > 0 && savedSeconds >= duration.inSeconds - 2) {
    return Duration.zero;
  }
  return Duration(seconds: savedSeconds);
}

/// Sampled by the existing one-second playback timer. A paused player,
/// seek or episode change must never contribute to a stall.
class EpisodeStallMonitor {
  Duration? _previous;
  int _unchanged = 0;

  void reset() {
    _previous = null;
    _unchanged = 0;
  }

  bool stalled(Duration position) {
    if (_previous != position) {
      _previous = position;
      _unchanged = 0;
    } else {
      _unchanged++;
    }
    return _unchanged == 15;
  }
}

/// Observe readiness instead of quantizing successful starts to 100 ms.
/// Attach the error listener before open, but only inspect frames after open
/// has reset the previous media. The timer only guards silent cancellations.
class _OpenProbe {
  _OpenProbe(this.player, this.active) {
    _subscriptions.add(
      player.stream.error.listen((message) {
        if (_openFailure.hasMatch(message)) {
          rejected = true;
          _finish(false);
        }
      }),
    );
  }

  final Player player;
  final bool Function() active;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _result = Completer<bool>();
  Timer? _cancelCheck;
  bool rejected = false;

  void _finish(bool ready) {
    if (!_result.isCompleted) _result.complete(ready);
  }

  Future<bool> wait(Duration timeout, {required bool paused, Duration after = Duration.zero}) {
    void check(Object? _) {
      if (!active() || rejected) {
        _finish(false);
        return;
      }
      final state = player.state;
      final time = paused ? state.duration : state.position;
      if (time > after && EpisodeMediaInfo.frame(state.videoParams) != null) {
        _finish(true);
      }
    }

    _subscriptions.add(player.stream.videoParams.listen(check));
    _subscriptions.add((paused ? player.stream.duration : player.stream.position).listen(check));
    check(null);
    _cancelCheck = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!active()) _finish(false);
    });
    return _result.future.timeout(timeout, onTimeout: () => false);
  }

  Future<void> close() async {
    _cancelCheck?.cancel();
    await Future.wait(_subscriptions.map((sub) => sub.cancel()));
  }
}

/// Opening a playlist in mpv can succeed even when the server returns HTML.
/// Require video dimensions and forward playback before accepting the stream.
Future<bool> startEpisodeStream(
  Player player,
  String url,
  Map<String, String> headers, {
  required bool Function() active,
  Duration timeout = const Duration(seconds: 8),
}) async {
  if (!active()) return false;
  _OpenProbe? probe;
  try {
    await player.stop();
    if (!active()) return false;
    probe = _OpenProbe(player, active);
    await player.open(Media(url, httpHeaders: headers));
    if (await probe.wait(timeout, paused: false) && active() && !probe.rejected) {
      return true;
    }
  } catch (_) {
    // Let the caller continue with the next compatible server.
  } finally {
    await probe?.close();
  }
  // A newer selection may already own the same player.
  if (active()) {
    try {
      await player.stop();
    } catch (_) {}
  }
  return false;
}

/// For a quality or server switch, wait for a decoded video frame before
/// retiring the previous selection. A paused episode must remain paused.
Future<bool> reopenEpisodeStream(
  Player player,
  String url,
  Map<String, String>? headers, {
  required Duration position,
  required Duration originalDuration,
  required bool resume,
  bool Function()? canResume,
  bool verifyProgress = false,
  required void Function() onSeek,
  required bool Function() active,
  Duration timeout = const Duration(seconds: 8),
}) async {
  if (!active()) return false;
  var opened = false;
  final probe = _OpenProbe(player, active);
  try {
    await player.open(Media(url, httpHeaders: headers), play: false);
    if (!await probe.wait(timeout, paused: true) || !active() || probe.rejected) {
      return false;
    }
    if (position > Duration.zero) {
      // A successful open at zero would silently lose the current position.
      // Let switchServer/switchQuality restore the previous stream instead.
      final duration = player.state.duration;
      if (originalDuration <= Duration.zero ||
          (originalDuration - duration).abs() > const Duration(seconds: 2) ||
          position >= duration) {
        return false;
      }
      onSeek();
      await player.seek(position);
    }
    if (!active() || probe.rejected) return false;
    if (resume && (canResume?.call() ?? true)) {
      await player.play();
      if (verifyProgress) {
        // A decoded poster or the seek event alone cannot establish recovery.
        final progress = _OpenProbe(player, active);
        try {
          if (!await progress.wait(timeout, paused: false,
              after: position + const Duration(milliseconds: 250))) {
            return false;
          }
        } finally {
          await progress.close();
        }
      }
    }
    opened = active() && !probe.rejected;
    return opened;
  } catch (_) {
    return false;
  } finally {
    await probe.close();
    if (!opened && active()) {
      try {
        await player.stop();
      } catch (_) {}
    }
  }
}
