import 'package:flutter/services.dart';
import 'tv_navigation.dart';

enum TvTransport {
  toggle,
  play,
  pause,
  back,
  forward,
  previous,
  next,
  menu,
  options,
}

TvTransport? transportKey(KeyEvent event, {required bool onVideo}) {
  if (event is KeyUpEvent) return null;
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.mediaRewind ||
      onVideo && key == LogicalKeyboardKey.arrowLeft) {
    return TvTransport.back;
  }
  if (key == LogicalKeyboardKey.mediaFastForward ||
      onVideo && key == LogicalKeyboardKey.arrowRight) {
    return TvTransport.forward;
  }
  if (event is KeyRepeatEvent) return null;
  if (key == LogicalKeyboardKey.mediaPlayPause ||
      onVideo && (tvSelect(key) || key == LogicalKeyboardKey.space)) {
    return TvTransport.toggle;
  }
  if (key == LogicalKeyboardKey.mediaPlay) return TvTransport.play;
  if (key == LogicalKeyboardKey.mediaPause) return TvTransport.pause;
  if (key == LogicalKeyboardKey.mediaTrackNext) return TvTransport.next;
  if (key == LogicalKeyboardKey.mediaTrackPrevious) return TvTransport.previous;
  if (key == LogicalKeyboardKey.contextMenu) return TvTransport.menu;
  if (onVideo &&
      (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowUp)) {
    return TvTransport.options;
  }
  return null;
}

Duration tvSeek(Duration current, Duration total, int seconds) {
  final end = total.inMilliseconds;
  if (end <= 0) return current;
  return Duration(
    milliseconds: (current.inMilliseconds + seconds * 1000).clamp(0, end),
  );
}

String tvTime(Duration time) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = time.inHours > 0 ? '${time.inHours}:' : '';
  return '$h${two(time.inMinutes % 60)}:${two(time.inSeconds % 60)}';
}
