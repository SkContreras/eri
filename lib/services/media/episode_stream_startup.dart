import 'dart:async';

import 'package:jiruhub/services/media/episode_media_info.dart';
import 'package:media_kit/media_kit.dart';

final _openFailure = RegExp(
  r'\b(403|404|410)\b|failed to open|unrecognized file format|connection refused',
  caseSensitive: false,
);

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
  StreamSubscription<String>? errors;
  try {
    await player.stop();
    if (!active()) return false;
    var rejected = false;
    errors = player.stream.error.listen((message) {
      if (_openFailure.hasMatch(message)) {
        rejected = true;
      }
    });
    await player.open(Media(url, httpHeaders: headers));
    final clock = Stopwatch()..start();
    while (active() && !rejected && clock.elapsed < timeout) {
      if (EpisodeMediaInfo.frame(player.state.videoParams) != null && player.state.position > Duration.zero) {
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  } catch (_) {
    // Let the caller continue with the next compatible server.
  } finally {
    await errors?.cancel();
  }
  // A newer selection may already own the same player.
  if (active()) {
    try { await player.stop(); } catch (_) {}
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
  required void Function() onSeek,
  required bool Function() active,
  Duration timeout = const Duration(seconds: 8),
}) async {
  bool ready() => player.state.duration > Duration.zero &&
      EpisodeMediaInfo.frame(player.state.videoParams) != null;
  if (!active()) return false;
  var rejected = false;
  var opened = false;
  final errors = player.stream.error.listen((message) {
    if (_openFailure.hasMatch(message)) rejected = true;
  });
  try {
    await player.open(Media(url, httpHeaders: headers), play: false);
    final clock = Stopwatch()..start();
    while (active() && !rejected && !ready() && clock.elapsed < timeout) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!active() || rejected || !ready()) return false;
    if (originalDuration > Duration.zero &&
        (originalDuration - player.state.duration).abs() <= const Duration(seconds: 2) &&
        position > Duration.zero && position < player.state.duration) {
      onSeek();
      await player.seek(position);
    }
    if (!active() || rejected) return false;
    if (resume) await player.play();
    opened = active() && !rejected;
    return opened;
  } catch (_) {
    return false;
  } finally {
    await errors.cancel();
    if (!opened && active()) {
      try { await player.stop(); } catch (_) {}
    }
  }
}
