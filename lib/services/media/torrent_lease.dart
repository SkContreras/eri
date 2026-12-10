import 'dart:typed_data';

/// Tracks torrent registrations owned by this application. Removing a player
/// never stops the shared server or a hash another application player still owns.
class TorrentLeaseRegistry {
  TorrentLeaseRegistry({
    required this.existing,
    required this.add,
    required this.remove,
  });

  /// Null means ownership could not be established; preserve the server entry.
  final Future<Set<String>?> Function() existing;
  final Future<String> Function(Uint8List) add;
  final Future<void> Function(String) remove;
  final _owners = <String, int>{};
  final _removable = <String>{};
  Future<void> _tail = Future<void>.value();

  Future<T> _serialize<T>(Future<T> Function() work) {
    final next = _tail.then((_) => work());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<TorrentLease> acquire(
    Uint8List data, {
    required bool Function() isActive,
  }) => _serialize(() async {
    if (!isActive()) throw StateError('Torrent request canceled');
    Set<String>? before;
    try {
      before = await existing();
    } catch (_) {}
    if (!isActive()) throw StateError('Torrent request canceled');
    final hash = await add(data);
    if (!_owners.containsKey(hash) &&
        before != null &&
        !before.contains(hash)) {
      _removable.add(hash);
    }
    _owners[hash] = (_owners[hash] ?? 0) + 1;
    if (!isActive()) {
      await _release(hash);
      throw StateError('Torrent request canceled');
    }
    return TorrentLease._(this, hash);
  });

  Future<void> _release(String hash) async {
    final count = _owners[hash];
    if (count == null) return;
    if (count > 1) {
      _owners[hash] = count - 1;
      return;
    }
    _owners.remove(hash);
    if (_removable.remove(hash)) await remove(hash);
  }
}

class TorrentLease {
  TorrentLease._(this._registry, this.infoHash);
  final TorrentLeaseRegistry _registry;
  final String infoHash;
  Future<void>? _releaseWork;

  Future<void> release() =>
      _releaseWork ??= _registry._serialize(() => _registry._release(infoHash));
}
