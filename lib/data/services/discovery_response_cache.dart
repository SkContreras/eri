import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:hive/hive.dart';

typedef _Entry = ({String key, int at, int until, int size});

/// Hive keys carry size and retention. Rebuild recency once in save order
/// after a restart. Hits move to the tail without rewriting the payload.
class DiscoveryResponseCache {
  DiscoveryResponseCache(this.box) {
    final newest = <String, _Entry>{};
    for (final key in box.keys.whereType<String>()) {
      if (!key.startsWith('r|') && !key.startsWith('m|')) continue;
      final parts = key.split('|');
      if (parts.length != 5) {
        _pendingDeletes.add(key);
        continue;
      }
      final at = int.tryParse(parts[2]),
          until = int.tryParse(parts[3]),
          size = int.tryParse(parts[4]);
      if (at == null ||
          until == null ||
          until <= at ||
          size == null ||
          size <= 0 ||
          size > maxEntryBytes) {
        _pendingDeletes.add(key);
        continue;
      }
      final id = '${parts[0]}|${parts[1]}';
      final old = newest[id];
      if (old != null && old.at > at) {
        _pendingDeletes.add(key);
        continue;
      }
      if (old != null) _pendingDeletes.add(old.key);
      newest[id] = (key: key, at: at, until: until, size: size);
    }
    final ordered = newest.entries.toList()
      ..sort((a, b) => a.value.at.compareTo(b.value.at));
    for (final row in ordered) {
      _add(row.key, row.value);
    }
    _trim(DateTime.now().millisecondsSinceEpoch);
  }

  final LazyBox<dynamic> box;
  static const maxEntries = 500,
      maxBytes = 12 * 1024 * 1024,
      maxEntryBytes = 512 * 1024;
  final _entries = LinkedHashMap<String, _Entry>();
  final _pendingDeletes = <String>{};
  int _bytes = 0;
  int? _expiry, _latest;
  Future<void> _tail = Future<void>.value();

  Future<T> _serial<T>(Future<T> Function() action) {
    final future = _tail.then((_) => action());
    _tail = future.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return future;
  }

  static String _id(String key) =>
      '${key.startsWith('sameeri.discovery.v3.rec.') ? 'r' : 'm'}|${sha256.convert(utf8.encode(key))}';

  void _track(_Entry entry) {
    if (_expiry == null || entry.until < _expiry!) _expiry = entry.until;
    if (_latest == null || entry.at > _latest!) _latest = entry.at;
  }

  void _add(String id, _Entry entry) {
    _pendingDeletes.remove(entry.key);
    _entries[id] = entry;
    _bytes += entry.size;
    _track(entry);
  }

  void _drop(String id) {
    final old = _entries.remove(id);
    if (old == null) return;
    _bytes -= old.size;
    _pendingDeletes.add(old.key);
  }

  static Future<Object?> _largeResponse(String raw) =>
      Isolate.run(() => jsonDecode(raw));

  Future<Map<dynamic, dynamic>?> read(String key, DateTime now) =>
      _serial(() async {
        final id = _id(key), entry = _entries[id];
        if (entry == null) return null;
        final time = now.millisecondsSinceEpoch;
        if (entry.at > time || entry.until <= time) {
          _drop(id);
          await _flush();
          return null;
        }
        try {
          final raw = await box.get(entry.key);
          if (raw is! String || raw.length > entry.size)
            throw const FormatException();
          final data = raw.length >= 128 * 1024
              ? await _largeResponse(raw)
              : jsonDecode(raw);
          _entries.remove(id);
          _entries[id] = entry;
          return {'at': entry.at, 'data': data};
        } on FormatException {
          _drop(id);
          await _flush();
          return null;
        } catch (_) {
          return null;
        }
      });

  Future<bool> put(
    String key,
    Map<dynamic, dynamic> saved,
    Duration retention, {
    bool Function()? allowed,
  }) => _serial(() async {
    if (allowed?.call() == false) return false;
    final at = saved['at'];
    if (at is! int || retention.inMilliseconds <= 0) return false;
    final id = _id(key),
        old = _entries[id],
        until = at + retention.inMilliseconds;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (at > now || until <= now) return false;
    if (old != null && old.at > at && old.at <= now) return true;
    final payload = jsonEncode(saved['data']);
    if (payload.length > maxEntryBytes) return false;
    final size = utf8.encode(payload).length;
    if (size > maxEntryBytes) return false;
    final storageKey = '$id|$at|$until|$size';
    await box.put(storageKey, payload);
    _drop(id);
    _add(id, (key: storageKey, at: at, until: until, size: size));
    _trim(now);
    await _flush();
    return true;
  });

  void _trim(int now) {
    // Examine all deadlines only if one could have elapsed or the clock moved back.
    if ((_expiry != null && _expiry! <= now) ||
        (_latest != null && _latest! > now)) {
      _expiry = null;
      _latest = null;
      for (final id in _entries.keys.toList(growable: false)) {
        final entry = _entries[id]!;
        if (entry.at > now || entry.until <= now) {
          _drop(id);
        } else {
          _track(entry);
        }
      }
    }
    while (_entries.length > maxEntries || _bytes > maxBytes) {
      _drop(_entries.keys.first);
    }
  }

  Future<void> _flush() async {
    if (_pendingDeletes.isEmpty) return;
    // Retain the queue on I/O failure and retry on the next operation.
    await box.deleteAll(_pendingDeletes.toList(growable: false));
    _pendingDeletes.clear();
  }

  Future<void> prune() => _serial(() async {
    _trim(DateTime.now().millisecondsSinceEpoch);
    await _flush();
  });

  Future<void> clearScope(bool recommendation) => _serial(() async {
    final prefix = recommendation ? 'r|' : 'm|';
    for (final id
        in _entries.keys.where((id) => id.startsWith(prefix)).toList()) {
      _drop(id);
    }
    _pendingDeletes.addAll(
      box.keys.whereType<String>().where((key) => key.startsWith(prefix)),
    );
    await _flush();
  });
}

/// Coalesce work only while it is pending. Failed work remains retryable.
class CacheSingleFlight<K, V> {
  final _pending = <K, Future<V>>{};
  Future<V> run(K key, Future<V> Function() load) {
    final existing = _pending[key];
    if (existing != null) return existing;
    late Future<V> future;
    future = Future<V>.sync(load).whenComplete(() {
      if (identical(_pending[key], future)) _pending.remove(key);
    });
    _pending[key] = future;
    return future;
  }
}
