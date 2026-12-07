import 'dart:convert';
import 'dart:ui';

class StartupOptions {
  static List<double>? _pair(Object? value) {
    if (value is! String) return null;
    final parts = value.split(',');
    if (parts.length != 2) return null;
    final x = double.tryParse(parts[0].trim());
    final y = double.tryParse(parts[1].trim());
    if (x == null || y == null || !x.isFinite || !y.isFinite) return null;
    return [x, y];
  }

  static Size windowSize(Object? value) {
    final p = _pair(value);
    if (p == null || p[0] < 320 || p[1] < 240 ||
        p[0] > 16384 || p[1] > 16384) {
      return const Size(1280, 720);
    }
    return Size(p[0], p[1]);
  }

  static Offset? windowPosition(Object? value) {
    final p = _pair(value);
    if (p == null || p.any((v) => v.abs() > 65536)) return null;
    return Offset(p[0], p[1]);
  }

  static int? debugWindowId(List<String> args) {
    if (args.length < 3 || args.first != 'multi_window') return null;
    final id = int.tryParse(args[1]);
    if (id == null || id < 0) return null;
    try {
      final data = jsonDecode(args[2]);
      return data is Map && data['name'] == 'debug' ? id : null;
    } on FormatException {
      return null;
    }
  }
}
