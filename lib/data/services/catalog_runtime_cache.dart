import 'package:flutter/foundation.dart' show protected;
import 'package:jiruhub/data/services/extension_service.dart';

typedef _Key = (ExtensionService, String);

class _Entry<T> {
  _Entry(
    this.value,
    this.at,
    this.expires,
    this.units,
    this.rows,
    this.lastUse,
  );

  final T value;
  final int at, expires, units, rows;
  int lastUse;
}

/// A bounded in-memory LRU. A new runtime for the same package is a different
/// source, even when the version and query are unchanged.
abstract class CatalogRuntimeCache<T> {
  CatalogRuntimeCache({DateTime Function()? clock, int? maxRows})
    : _clock = clock ?? DateTime.now,
      _maxRows = maxRows;

  static const maxEntries = 12, maxUnits = 512 * 1024;
  final DateTime Function() _clock;
  final int? _maxRows;
  final _entries = <_Key, _Entry<T>>{};
  int _access = 0;
  int _rows = 0, _units = 0;
  int _revision = 0;
  int get revision => _revision;

  @protected
  bool accepts(ExtensionService runtime) => !runtime.extension.nsfw;

  void _subtract(_Entry<T> entry) {
    _units -= entry.units;
    _rows -= entry.rows;
  }

  void clear() {
    _revision++;
    _entries.clear();
    _rows = _units = 0;
    _nextExpiry = null;
  }

  void invalidatePackage(String package) {
    _revision++;
    _removeWhere((runtime) => runtime.extension.package == package);
  }

  void retainRuntimes(Iterable<ExtensionService> runtimes) {
    if (_entries.isEmpty) return;
    final active = Set<ExtensionService>.identity()..addAll(runtimes);
    _removeWhere((runtime) => !active.contains(runtime));
  }

  void _removeWhere(bool Function(ExtensionService) remove) {
    _entries.removeWhere((key, entry) {
      if (!remove(key.$1)) return false;
      _subtract(entry);
      return true;
    });
  }

  // A removal can leave an earlier deadline behind. That only causes a
  // single early sweep. Normal reads never copy keys or scan other entries.
  int? _nextExpiry;
  int _lastInsert = 0;

  void _checkExpiry(int now) {
    if (_nextExpiry == null || (now >= _lastInsert && now < _nextExpiry!)) {
      return;
    }
    _nextExpiry = null;
    _lastInsert = now;
    _entries.removeWhere((key, entry) {
      if (now < entry.at || now >= entry.expires) {
        _subtract(entry);
        return true;
      }
      _schedule(entry.expires);
      return false;
    });
  }

  void _schedule(int deadline) {
    if (_nextExpiry == null || deadline < _nextExpiry!) _nextExpiry = deadline;
  }

  T? read(ExtensionService runtime, String query) {
    if (!accepts(runtime) || _entries.isEmpty) return null;
    _checkExpiry(_clock().microsecondsSinceEpoch);
    final hit = _entries[(runtime, query)];
    if (hit == null) return null;
    hit.lastUse = ++_access;
    return hit.value;
  }

  @protected
  R? newestMatch<R extends Object>(
    ExtensionService runtime,
    R? Function(T) match,
  ) {
    if (!accepts(runtime) || _entries.isEmpty) return null;
    _checkExpiry(_clock().microsecondsSinceEpoch);
    int? latest;
    R? found;
    for (final entry in _entries.entries) {
      if (!identical(entry.key.$1, runtime) ||
          latest != null && entry.value.at <= latest) {
        continue;
      }
      final result = match(entry.value.value);
      if (result != null) {
        latest = entry.value.at;
        found = result;
      }
    }
    return found;
  }

  @protected
  void store(
    ExtensionService runtime,
    String query,
    T value, {
    required Duration ttl,
    required int units,
    int rows = 0,
  }) {
    if (units > maxUnits || (_maxRows != null && rows > _maxRows)) return;
    final now = _clock().microsecondsSinceEpoch;
    _checkExpiry(now);
    final key = (runtime, query);
    final old = _entries.remove(key);
    if (old != null) _subtract(old);
    final expires = now + ttl.inMicroseconds;
    _entries[key] = _Entry(value, now, expires, units, rows, ++_access);
    _lastInsert = now;
    _schedule(expires);
    _rows += rows;
    _units += units;
    while (_entries.length > maxEntries ||
        _units > maxUnits ||
        (_maxRows != null && _rows > _maxRows)) {
      // Read hits only update a counter. Scan at most 13 entries when a
      // write actually exceeds the budget, without reinserting on each hit.
      final oldest = _entries.entries.reduce(
        (a, b) => a.value.lastUse < b.value.lastUse ? a : b,
      );
      _subtract(_entries.remove(oldest.key)!);
    }
  }
}
