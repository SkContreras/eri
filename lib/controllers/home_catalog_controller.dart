import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';

class HomeCatalogController extends ChangeNotifier {
  HomeCatalogController({this.load = AnimeDiscovery.homeCatalog,
    this.readCached = AnimeDiscovery.cachedHomeCatalog});
  final Future<HomeCatalogData?> Function({bool refresh}) load;
  final HomeCatalogData? Function() readCached;

  HomeCatalogData? data;
  bool loading = false;
  bool _enabled = false;
  bool _refreshing = false;
  Completer<void>? _queuedRefresh;
  int _generation = 0;
  int _retrySeconds = 30;
  Timer? _timer;

  bool _visible = true;
  bool? _deferred;

  void setVisible(bool visible) {
    _visible = visible;
    final refresh = _deferred;
    if (visible && refresh != null) {
      _deferred = null;
      final generation = _generation;
      scheduleMicrotask(() {
        if (_enabled && _generation == generation) {
          unawaited(_request(refresh: refresh));
        }
      });
    }
  }

  // Called by the owner's lifecycle and permission listeners.
  void setEnabled(bool enabled) {
    if (enabled == _enabled) return;
    _enabled = enabled;
    _deferred = null;
    _generation++;
    _timer?.cancel();
    _cancelQueuedRefresh();
    data = enabled ? readCached() : null;
    loading = false;
    _refreshing = false;
    _retrySeconds = 30;
    if (enabled) unawaited(_request(refresh: false));
    else notifyListeners();
  }

  Future<void> refresh() async {
    if (!_enabled || _refreshing) return;
    if (loading) return (_queuedRefresh ??= Completer<void>()).future;
    await _request(refresh: true);
  }

  void _cancelQueuedRefresh() {
    _queuedRefresh?.complete();
    _queuedRefresh = null;
  }

  Future<void> _request({required bool refresh}) async {
    if (!_enabled || loading) return;
    if (!_visible) {
      _deferred = refresh || _deferred == true;
      return;
    }
    _timer?.cancel();
    final generation = _generation;
    loading = true;
    _refreshing = refresh;
    notifyListeners();
    if (generation != _generation) return;
    HomeCatalogData? result;
    try {
      result = await load(refresh: refresh);
    } catch (_) {
      // Keep the last catalog when the provider is unavailable.
    }
    if (generation != _generation) return;
    loading = false;
    _refreshing = false;
    if (result != null) data = result;
    final queued = _queuedRefresh;
    if (queued != null) {
      _queuedRefresh = null;
      try {
        await _request(refresh: true);
      } finally {
        queued.complete();
      }
      // A hidden route defers the second load without publishing a loading
      // state. Publish the completed first one for listeners on return.
      if (generation == _generation && !_visible && _deferred != null) {
        notifyListeners();
      }
      return;
    }
    final fresh = result != null && !result.stale;
    final delay = fresh ? AnimeDiscovery.homeCatalogTtl : Duration(seconds: _retrySeconds);
    _retrySeconds = fresh ? 30 : (_retrySeconds * 2).clamp(30, 300).toInt();
    _timer = Timer(delay, () => _request(refresh: !fresh));
    notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    _enabled = false;
    _timer?.cancel();
    _cancelQueuedRefresh();
    super.dispose();
  }
}
