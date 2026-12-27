import 'dart:async';

import 'package:jiruhub/services/windows_vanguard.dart';

/// Schedule the next cover after the current entrance animation. There is
/// never more than one decode in flight, even across rapid selections.
class ArtworkPreload {
  ArtworkPreload({
    required this.guard,
    required this.eligible,
    required this.load,
    required this.delay,
  }) {
    guard.addListener(request);
  }

  final VanguardGuard guard;
  final bool Function() eligible;
  final Future<void> Function() load;
  final Duration delay;
  Timer? _timer;
  bool _closed = false;
  bool _running = false;
  bool _pending = false;

  bool get _allowed => !_closed && !guard.protected && eligible();

  void request() {
    _timer?.cancel();
    _pending = _allowed;
    if (!_pending || _running) return;
    _timer = Timer(delay, _run);
  }

  Future<void> _run() async {
    _pending = false;
    if (!_allowed) return;
    _running = true;
    try {
      await load();
    } finally {
      _running = false;
      // A newer selection coalesces into one request for the latest cover.
      if (_pending) request();
    }
  }

  void dispose() {
    _closed = true;
    _pending = false;
    _timer?.cancel();
    guard.removeListener(request);
  }
}
