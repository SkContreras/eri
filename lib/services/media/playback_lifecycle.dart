import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Hides controls once after inactivity, without rebuilding on every pointer move.
class PlaybackControlsVisibility extends ChangeNotifier {
  PlaybackControlsVisibility({this.delay = const Duration(seconds: 3)});

  Duration delay;
  void setDelay(Duration next) {
    if (_disposed || next == delay) return;
    delay = next;
    if (_visible) show();
  }

  Timer? _timer;
  bool _visible = true;
  bool _disposed = false;
  bool get visible => _visible;

  void show() {
    if (_disposed) return;
    _timer?.cancel();
    if (!_visible) {
      _visible = true;
      notifyListeners();
    }
    if (!_disposed) _timer = Timer(delay, hide);
  }

  void hide() {
    _timer?.cancel();
    _timer = null;
    if (_disposed || !_visible) return;
    _visible = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// Keeps at most one asynchronous poll in flight, including across restarts.
/// A late result can use `isCurrent` to avoid updating a replaced session.
class PlaybackPoller {
  PlaybackPoller({this.interval = const Duration(seconds: 1)});

  final Duration interval;
  Timer? _timer;
  int _generation = 0;
  bool _busy = false;
  bool _disposed = false;

  void start(Future<void> Function(bool Function() isCurrent) poll) {
    stop();
    if (_disposed) return;
    final generation = _generation;
    bool current() => !_disposed && generation == _generation;
    _timer = Timer.periodic(interval, (_) async {
      if (_busy || !current()) return;
      _busy = true;
      try {
        await poll(current);
      } catch (_) {
        // A failed device read must not create overlapping retries.
      } finally {
        _busy = false;
      }
    });
  }

  void stop() {
    ++_generation;
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    _disposed = true;
    stop();
  }
}

/// Local playback owns the two periodic metric samplers only while playing.
/// Repeated playing events are idempotent; disposal cannot restart sampling.
class PlaybackSamplingTimers {
  PlaybackSamplingTimers({required this.onQuality, required this.onTaste});

  final void Function() onQuality;
  final void Function()? onTaste;
  Timer? _qualityTimer;
  Timer? _tasteTimer;
  bool _playing = false;
  bool _disposed = false;
  bool _tasteEnabled = true;

  /// Recommendation collection is independent of playback health checks.
  void setTasteEnabled(bool enabled) {
    if (_disposed || _tasteEnabled == enabled) return;
    _tasteEnabled = enabled;
    if (!enabled) {
      _tasteTimer?.cancel();
      _tasteTimer = null;
    } else if (_playing) {
      _startTaste();
    }
  }

  void _startTaste() {
    final sample = onTaste;
    if (sample != null) _tasteTimer ??= Timer.periodic(const Duration(seconds: 2), (_) => sample());
  }

  /// Returns true for a real transition, so callers can reset their baselines.
  bool setPlaying(bool playing) {
    if (_disposed || playing == _playing) return false;
    _playing = playing;
    if (playing) {
      _qualityTimer = Timer.periodic(const Duration(seconds: 1), (_) => onQuality());
      if (_tasteEnabled) _startTaste();
    } else {
      _cancel();
    }
    return true;
  }

  void _cancel() {
    _qualityTimer?.cancel();
    _tasteTimer?.cancel();
    _qualityTimer = null;
    _tasteTimer = null;
  }

  void dispose() {
    _disposed = true;
    _playing = false;
    _cancel();
  }
}

/// A visible message owns one cancelable timer. Closing drops pending widgets.
class PlaybackMessages<T> {
  PlaybackMessages({required this.duration, required this.onChanged});

  final Duration Function(T) duration;
  final void Function(T?) onChanged;
  final _pending = Queue<T>();
  Timer? _timer;
  bool _disposed = false;

  void add(T message) {
    if (_disposed) return;
    _pending.addLast(message);
    if (_pending.length == 1) _showNext();
  }

  void _showNext() {
    if (_disposed) return;
    if (_pending.isEmpty) {
      onChanged(null);
      return;
    }
    final message = _pending.first;
    onChanged(message);
    if (_disposed) return;
    _timer = Timer(duration(message), () {
      _timer = null;
      if (_disposed) return;
      _pending.removeFirst();
      _showNext();
    });
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _pending.clear();
  }
}
