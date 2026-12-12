import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

/// One native read per burst. A new notification supersedes a pending read.
/// Serialize writes so a slower old write cannot overwrite the last one.
class WindowGeometry {
  WindowGeometry({required this.read, required this.write});

  final Future<Rect> Function() read;
  final Future<void> Function(String? size, String? position) write;
  Timer? _timer;
  bool _size = false, _position = false, _disposed = false;
  int _revision = 0;
  Future<void> _pending = Future.value();

  void schedule({bool size = false, bool position = false}) {
    if (_disposed) return;
    _size |= size;
    _position |= position;
    _revision++;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 400), flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    if (_disposed || (!_size && !_position)) return _pending;
    final revision = _revision;
    return _pending = _pending.then((_) async {
      if (_disposed || revision != _revision || (!_size && !_position)) return;
      try {
        final rect = await read();
        if (_disposed || revision != _revision || !rect.isFinite || rect.isEmpty) return;
        final size = _size ? '${rect.width},${rect.height}' : null;
        final position = _position ? '${rect.left},${rect.top}' : null;
        _size = _position = false;
        await write(size, position);
      } catch (error) {
        debugPrint('Window geometry unavailable ($error)');
      }
    });
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
