import 'package:media_kit/media_kit.dart';

/// Optional renderer settings scoped to one player. Different builds of
/// libmpv support different filters and setters can silently reject values.
class EpisodeMpvOptions {
  EpisodeMpvOptions(this.native);

  final NativePlayer native;
  final _original = <String, String>{};
  final _written = <String, String>{};
  final _skip = <String>{};

  Future<String> _read(String name) =>
      native.getProperty(name, waitForInitialization: false);

  Future<void> _write(String name, String value) =>
      native.setProperty(name, value, waitForInitialization: false);

  Future<void> apply(Map<String, String> desired) async {
    final keys = {..._written.keys.toList().reversed, ...desired.keys};
    for (final key in keys) {
      if (native.disposed) return;
      final next = desired[key];
      if (_skip.contains(key) || _written[key] == next) continue;
      try {
        final current = await _read(key);
        if (native.disposed) return;
        if (current.isEmpty ||
            (_written.containsKey(key) && _written[key] != current)) {
          // Unsupported or changed by another owner. Leave it alone.
          _skip.add(key);
          _written.remove(key);
          _original.remove(key);
          continue;
        }
        if (next == null) {
          await _write(key, _original[key]!);
          _original.remove(key);
          _written.remove(key);
          continue;
        }
        if (current == next) continue;
        _original.putIfAbsent(key, () => current);
        await _write(key, next);
        if (native.disposed) return;
        final actual = await _read(key);
        if (actual == next || (actual != current && actual.isNotEmpty)) {
          _written[key] = actual;
        } else if (!_written.containsKey(key)) {
          _original.remove(key);
          _skip.add(key);
        }
      } catch (_) {
        // One unsupported option must not stop the other filters or playback.
        if (!_written.containsKey(key)) _skip.add(key);
      }
    }
  }

  Future<void> restore() => apply(const {});
}
