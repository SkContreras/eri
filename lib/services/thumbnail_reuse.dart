import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';

/// A short grace period for cards detached by a tab switch. This holds only
/// keys, never pixels or listeners. Flutter's normal LRU can still evict them.
class ThumbnailReuse {
  static final _instances = Expando<ThumbnailReuse>();
  static ThumbnailReuse of(ImageCache cache) =>
      _instances[cache] ??= ThumbnailReuse._(cache);

  ThumbnailReuse._(this._cache);
  final ImageCache _cache;
  final _keys = LinkedHashMap<Object, int>();
  int _bytes = 0, _limit = 0;
  bool _switching = false;
  Timer? _expiry;

  void configure(int limit) {
    _limit = limit;
    if (_limit == 0) {
      clear();
    } else {
      _trim();
    }
  }

  void beginSwitch() {
    if (_limit == 0 || _switching) return;
    _switching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _switching = false;
      if (_keys.isNotEmpty) {
        _expiry?.cancel();
        _expiry = Timer(const Duration(seconds: 6), clear);
      }
    });
  }

  void attached(Object key) {
    _bytes -= _keys.remove(key) ?? 0;
  }

  void detached(Object key, int bytes) {
    final status = _cache.statusForKey(key);
    if (status.live || !status.keepAlive) return;
    if (!_switching || bytes <= 0 || bytes > _limit) {
      _cache.evict(key, includeLive: false);
      return;
    }
    attached(key);
    _keys[key] = bytes;
    _bytes += bytes;
    _trim();
  }

  void _trim() {
    while (_keys.length > 64 || _bytes > _limit) {
      final key = _keys.keys.first;
      attached(key);
      if (!_cache.statusForKey(key).live) _cache.evict(key, includeLive: false);
    }
  }

  void clear() {
    _expiry?.cancel();
    _expiry = null;
    _switching = false;
    for (final key in _keys.keys) {
      if (!_cache.statusForKey(key).live) _cache.evict(key, includeLive: false);
    }
    _keys.clear();
    _bytes = 0;
  }
}
