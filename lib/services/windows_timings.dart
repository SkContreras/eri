import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';

/// Fixed labels only. Neither media identifiers nor native errors are logged.
enum WindowsOperation {
  serviceStart,
  serviceResume,
  serviceAdmission,
  servicePoll,
  pollRoundTrip,
  pollTimeout,
  previewStop,
  musicStop,
  previewRelease,
  musicRelease,
  previewClose,
  musicClose,
  episodeClose,
  offlineClose,
  webClose,
  otherClose,
  playbackShutdown,
  nativeDisposals,
}

class _Timing {
  int count = 0;
  int total = 0;
  int peak = 0;
  int failed = 0;

  void add(int us, bool error) {
    count++;
    total += us;
    if (us > peak) peak = us;
    if (error) failed++;
  }

  Map<String, int> get summary => {
    'count': count,
    'meanUs': total ~/ count,
    'maxUs': peak,
    'failed': failed,
  };
}

/// Bounded per-process counters. The normal logger honors the profile's
/// existing file-logging preference. Sampling never changes playback order.
class WindowsTimings {
  WindowsTimings({this.enabled = true, void Function(String)? log})
    : _log = log ?? Logger('Miru').info;

  static final shared = WindowsTimings(enabled: Platform.isWindows);
  final bool enabled;
  final void Function(String) _log;
  final _samples = <WindowsOperation, _Timing>{};

  Map<String, Map<String, int>> get snapshot => {
    for (final entry in _samples.entries) entry.key.name: entry.value.summary,
  };

  void _report(String message) {
    try {
      _log('[WindowsTiming] $message');
    } catch (_) {
      // A diagnostic sink must not change the result of a native operation.
    }
  }

  void record(WindowsOperation operation, int us, {bool failed = false}) {
    if (!enabled) return;
    final timing = _samples.putIfAbsent(operation, _Timing.new)
      ..add(us, failed);
    final poll = switch (operation) {
      WindowsOperation.serviceStart ||
      WindowsOperation.serviceResume ||
      WindowsOperation.serviceAdmission ||
      WindowsOperation.servicePoll ||
      WindowsOperation.pollRoundTrip ||
      WindowsOperation.pollTimeout => true,
      _ => false,
    };
    if (!poll ||
        failed && timing.failed == 1 ||
        timing.count == 1 ||
        timing.count % 30 == 0 ||
        us >= 16000 && us == timing.peak) {
      _report(
        'operation=${operation.name} elapsedUs=$us failed=$failed '
        'samples=${timing.count} meanUs=${timing.total ~/ timing.count} '
        'maxUs=${timing.peak} errors=${timing.failed}',
      );
    }
  }

  void reportState(String state) {
    if (enabled && const {'active', 'inactive', 'unknown'}.contains(state)) {
      _report('[SCM] service=$state');
    }
  }

  Future<T> measure<T>(WindowsOperation operation, Future<T> Function() work) {
    if (!enabled) return Future<T>.sync(work);
    final clock = Stopwatch()..start();
    final pending = Timer(const Duration(seconds: 2), () {
      _report(
        'operation=${operation.name} pendingUs=${clock.elapsedMicroseconds}',
      );
    });
    void finish(bool failed) {
      pending.cancel();
      record(operation, clock.elapsedMicroseconds, failed: failed);
    }

    return Future<T>.sync(work).then(
      (value) {
        finish(false);
        return value;
      },
      onError: (Object error, StackTrace stack) {
        finish(true);
        Error.throwWithStackTrace(error, stack);
      },
    );
  }
}
