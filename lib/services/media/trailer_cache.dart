import 'package:jiruhub/models/trailer_candidate.dart';

/// Bounded in-memory metadata cache; never stores media bytes or failures.
class TrailerCache {
  TrailerCache({this.capacity = 64, this.ttl = const Duration(hours: 24),
      DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    if (capacity <= 0 || ttl <= Duration.zero) {
      throw ArgumentError('Cache capacity and TTL must be positive');
    }
  }
  final int capacity;
  final Duration ttl;
  final DateTime Function() _clock;
  final _entries = <String, ({DateTime at, TrailerCandidate candidate})>{};

  TrailerCandidate? get(String key) {
    final entry = _entries.remove(key);
    if (entry == null || _clock().difference(entry.at) >= ttl) return null;
    _entries[key] = entry;
    return entry.candidate;
  }

  void put(String key, TrailerCandidate candidate) {
    _entries.remove(key);
    _entries[key] = (at: _clock(), candidate: candidate);
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}
