import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';

/// Flutter's Windows embedder holds the view lock during Present. Avoid
/// tearing down the window while the raster thread is presenting an animation.
/// Only the last submitted frame and the last timing are needed.
class WindowsFrameDrain {
  int _submitted = -1;
  int _rasterized = -1;
  Completer<bool>? _closing;
  bool get closing => _closing != null;

  void submitted(int number) {
    if (!closing && number > _submitted) _submitted = number;
  }

  void rasterized(int number) {
    if (number > _rasterized) _rasterized = number;
    final pending = _closing;
    if (pending != null && !pending.isCompleted && _rasterized >= _submitted) {
      pending.complete(true);
    }
  }

  // Release builds batch timing callbacks. A missing report (e.g. a dropped
  // frame) must not indefinitely hold the OS exit request or skip cleanup.
  Future<bool> finish({Duration limit = const Duration(milliseconds: 1250)}) {
    final existing = _closing;
    if (existing != null) return existing.future;
    final pending = _closing = Completer<bool>();
    if (_rasterized >= _submitted) {
      pending.complete(true);
    } else {
      final timer = Timer(limit, () => pending.complete(false));
      pending.future.then((_) => timer.cancel());
    }
    return pending.future;
  }
}

class WindowsExitBinding extends WidgetsFlutterBinding {
  WindowsExitBinding() {
    addTimingsCallback((batch) {
      for (final timing in batch) {
        drain.rasterized(timing.frameNumber);
      }
    });
  }

  final drain = WindowsFrameDrain();

  @override
  bool get sendFramesToEngine => !drain.closing && super.sendFramesToEngine;

  @override
  void drawFrame() {
    if (sendFramesToEngine) {
      drain.submitted(platformDispatcher.frameData.frameNumber);
    }
    super.drawFrame();
  }

  @override
  Future<AppExitResponse> handleRequestAppExit() async {
    // All observers, including mpv disposal and downloads, can still cancel.
    final response = await super.handleRequestAppExit();
    if (response == AppExitResponse.exit) await drain.finish();
    return response;
  }
}
