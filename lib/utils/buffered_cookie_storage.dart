import 'dart:async';

import 'package:cookie_jar/cookie_jar.dart';

/// Coalesce serialized snapshots, not individual cookies. PersistCookieJar
/// remains responsible for domains, paths, expiry and compatibility on disk.
class BufferedCookieStorage implements Storage {
  BufferedCookieStorage(
    this._disk, {
    required this.onError,
    this.interval = const Duration(seconds: 2),
  });

  final Storage _disk;
  final Duration interval;
  final void Function(Object error) onError;
  final _pending = <String, String>{};
  // An extension's timer zone is disposed when its VM retires. The storage
  // timer belongs to the application and must outlive that VM.
  final _appZone = Zone.current;
  Timer? _timer;
  Future<void> _tail = Future<void>.value();

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) =>
      _disk.init(persistSession, ignoreExpires);

  // Keep deletes, reads and periodic writes ordered, even on I/O failure.
  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  @override
  Future<String?> read(String key) =>
      _serial(() async => _pending[key] ?? await _disk.read(key));

  @override
  Future<void> write(String key, String value) => _serial(() async {
    _pending[key] = value;
    _timer ??= _appZone.createTimer(
      interval,
      () => unawaited(flush().catchError(onError)),
    );
    if (_pending.length >= 64) await _flush();
  });

  Future<void> flush() => _serial(_flush);

  Future<void> _flush() async {
    _timer?.cancel();
    _timer = null;
    for (final key in _pending.keys.toList()) {
      await _disk.write(key, _pending[key]!);
      _pending.remove(key);
    }
  }

  @override
  Future<void> delete(String key) => _serial(() async {
    _pending.remove(key);
    await _disk.delete(key);
  });

  @override
  Future<void> deleteAll(List<String> keys) => _serial(() async {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    await _disk.deleteAll(keys);
  });
}
