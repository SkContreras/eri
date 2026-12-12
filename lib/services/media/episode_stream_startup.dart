import 'dart:async';

import 'package:media_kit/media_kit.dart';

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
      if (RegExp(r'\b(403|404|410)\b|failed to open|unrecognized file format|connection refused',
          caseSensitive: false).hasMatch(message)) {
        rejected = true;
      }
    });
    await player.open(Media(url, httpHeaders: headers));
    final clock = Stopwatch()..start();
    while (active() && !rejected && clock.elapsed < timeout) {
      if ((player.state.width ?? 0) > 0 && player.state.position > Duration.zero) {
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
