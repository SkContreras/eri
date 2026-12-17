import 'dart:async';
import 'dart:collection';
import 'dart:io';

/// All downloads in this isolate share slots, including requests redirected
/// to the same CDN. A slot lasts until the response body has been consumed.
class DownloadHostQueue {
  static final _origins = <String, DownloadHostQueue>{};
  static final _clock = Stopwatch()..start();
  final String _origin;
  final _waiting = Queue<Completer<bool>>();
  int _active = 0, _resumeAt = 0, _serialUntil = 0;
  Timer? _wake;
  DownloadHostQueue._(this._origin);

  static DownloadHostQueue forUri(Uri uri) =>
      _origins.putIfAbsent(uri.origin, () => DownloadHostQueue._(uri.origin));

  static Duration? retryAfter(String? header) {
    if (header == null) return null;
    final seconds = int.tryParse(header);
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: seconds.clamp(0, 86400).toInt());
    }
    try {
      final delay = HttpDate.parse(header).difference(DateTime.now().toUtc());
      return delay.isNegative ? Duration.zero : delay;
    } on FormatException {
      return null;
    } on HttpException {
      return null;
    }
  }

  void throttled(Duration delay) {
    final now = _clock.elapsedMilliseconds;
    final until = now + delay.inMilliseconds.clamp(0, 86400000).toInt();
    if (until > _resumeAt) _resumeAt = until;
    _serialUntil = _resumeAt + 30000;
    _pump();
  }

  /// Return false for cancellation or a long server-requested cooldown.
  Future<bool> enter(void Function() Function(void Function()) onCancel) async {
    final waiter = Completer<bool>();
    _waiting.add(waiter);
    final detach = onCancel(() {
      if (_waiting.remove(waiter)) {
        waiter.complete(false);
        _pump();
      }
    });
    try {
      _pump();
      return await waiter.future;
    } finally {
      detach();
    }
  }

  void leave() {
    _active--;
    _pump();
  }

  void _pump() {
    _wake?.cancel();
    _wake = null;
    final now = _clock.elapsedMilliseconds;
    final remaining = _resumeAt - now;
    if (remaining > 30000) {
      while (_waiting.isNotEmpty) {
        final waiter = _waiting.removeFirst();
        waiter.complete(false);
      }
    }
    if (_waiting.isNotEmpty && remaining > 0) {
      _wake = Timer(Duration(milliseconds: remaining), _pump);
      return;
    }
    final limit = now < _serialUntil ? 1 : 2;
    while (_waiting.isNotEmpty && _active < limit) {
      _active++;
      _waiting.removeFirst().complete(true);
    }
    if (now < _serialUntil && _waiting.isNotEmpty) {
      _wake = Timer(Duration(milliseconds: _serialUntil - now), _pump);
    } else if (_active == 0 && _waiting.isEmpty) {
      // Idle entries have no timers. Bound retained penalties across episodes.
      if (now >= _serialUntil) {
        _origins.remove(_origin);
      } else if (_origins.length > 128) {
        final oldest = _origins.values
            .where((h) => h._active == 0 && h._waiting.isEmpty)
            .firstOrNull;
        if (oldest != null) _origins.remove(oldest._origin);
      }
    }
  }
}
