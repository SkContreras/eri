import 'package:jiruhub/models/trailer_candidate.dart';
import 'package:jiruhub/models/trailer_asset.dart';

/// In-memory LRU of references, including short-lived empty searches.
class TrailerCache {
  TrailerCache({this.capacity = 100, this.ttl = const Duration(hours: 24),
      this.negativeTtl = const Duration(minutes: 1), DateTime Function()? clock})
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
  final _rejected = <String, ({DateTime until, bool embedOnly})>{};

  bool isRejected(TrailerAsset asset, {bool embedding = false}) {
    if (asset.source != TrailerSource.youtube) return false;
    final entry = _rejected[asset.reference];
    if (entry == null) return false;
    if (!_clock().isBefore(entry.until)) { _rejected.remove(asset.reference); return false; }
    return !entry.embedOnly || embedding;
  }

  void reject(TrailerAsset asset, {required bool embedOnly}) {
    if (asset.source != TrailerSource.youtube) return;
    final previous = _rejected.remove(asset.reference);
    final only = embedOnly && (previous == null || previous.embedOnly || !_clock().isBefore(previous.until));
    _rejected[asset.reference] = (until: _clock().add(ttl), embedOnly: only);
    while (_rejected.length > capacity) { _rejected.remove(_rejected.keys.first); }
    if (!only) {
      for (final key in _entries.keys.toList()) {
        final entry = _entries[key]!;
        if (!entry.candidates.any((c) => c.asset.reference == asset.reference && c.asset.source == asset.source)) continue;
        final remaining = entry.candidates.where((c) => !isRejected(c.asset)).toList();
        _entries.remove(key);
        _size -= entry.candidates.length;
        if (remaining.isNotEmpty) {
          _entries[key] = (at: entry.at, candidates: List.unmodifiable(remaining));
          _size += remaining.length;
        }
      }
    }
  }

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
    final values = List<TrailerCandidate>.unmodifiable(candidates.where((c) => !isRejected(c.asset)).take(3));
    _entries[key] = (at: _clock(), candidates: values);
    _size += values.isEmpty ? 1 : values.length;
    while (_size > capacity) {
      final removed = _entries.remove(_entries.keys.first)!;
      _size -= removed.candidates.isEmpty ? 1 : removed.candidates.length;
    }
  }

  void clear() { _entries.clear(); _rejected.clear(); _size = 0; }
}
