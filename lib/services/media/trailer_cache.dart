import 'package:jiruhub/models/trailer_candidate.dart';

/// In-memory LRU of references, including confirmed empty searches.
class TrailerCache {
  TrailerCache({this.capacity = 100, this.ttl = const Duration(hours: 24),
      this.negativeTtl = const Duration(hours: 1), DateTime Function()? clock})
      : _clock = clock ?? DateTime.now {
    if (capacity <= 0 || ttl <= Duration.zero || negativeTtl <= Duration.zero) {
      throw ArgumentError('Cache capacity and TTL must be positive');
    }
  }
  static final shared = TrailerCache();
  final int capacity;
  final Duration ttl, negativeTtl;
  final DateTime Function() _clock;
  final _entries = <String, ({DateTime at, List<TrailerCandidate> candidates})>{};
  int _size = 0;

  List<TrailerCandidate>? lookup(String key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    final age = _clock().difference(entry.at);
    final weight = entry.candidates.isEmpty ? 1 : entry.candidates.length;
    if (age.isNegative || age >= (entry.candidates.isEmpty ? negativeTtl : ttl)) {
      _size -= weight;
      return null;
    }
    _entries[key] = entry;
    return entry.candidates;
  }

  TrailerCandidate? get(String key) {
    final values = lookup(key);
    return values == null || values.isEmpty ? null : values.first;
  }

  void put(String key, TrailerCandidate candidate) => store(key, [candidate]);

  void store(String key, List<TrailerCandidate> candidates) {
    final old = _entries.remove(key);
    if (old != null) _size -= old.candidates.isEmpty ? 1 : old.candidates.length;
    final values = List<TrailerCandidate>.unmodifiable(candidates.take(3));
    _entries[key] = (at: _clock(), candidates: values);
    _size += values.isEmpty ? 1 : values.length;
    while (_size > capacity) {
      final removed = _entries.remove(_entries.keys.first)!;
      _size -= removed.candidates.isEmpty ? 1 : removed.candidates.length;
    }
  }

  void clear() { _entries.clear(); _size = 0; }
}
