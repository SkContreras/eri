import 'dart:async';

import 'package:flutter/widgets.dart';

/// Coalesces geometry invalidations after layout. Only a mounted native preview
/// needs the periodic safety check; static artwork does no idle polling.
class PreviewVisibilityObserver {
  PreviewVisibilityObserver(this.check);
  final VoidCallback check;
  Timer? _watchdog;
  bool _queued = false;
  bool _disposed = false;

  void request() {
    if (_disposed || _queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!_disposed) check();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void watchNativeSurface(bool active) {
    if (_disposed) return;
    if (!active) {
      _watchdog?.cancel();
      _watchdog = null;
    } else {
      _watchdog ??= Timer.periodic(const Duration(milliseconds: 150), (_) {
        // A watchdog reads the last completed layout without scheduling an
        // otherwise unnecessary Flutter frame. Pending layout events win.
        if (!_disposed && !_queued) check();
      });
    }
  }

  void dispose() {
    _disposed = true;
    _watchdog?.cancel();
    _watchdog = null;
  }
}
