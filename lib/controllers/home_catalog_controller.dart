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
  int _generation = 0;
  int _retrySeconds = 30;
  Timer? _timer;

  // Called by the owner's lifecycle and permission listeners.
  void setEnabled(bool enabled) {
    if (enabled == _enabled) return;
    _enabled = enabled;
    _generation++;
    _timer?.cancel();
    data = enabled ? readCached() : null;
    loading = false;
    _retrySeconds = 30;
    if (enabled) unawaited(_request(refresh: false));
    else notifyListeners();
  }

  Future<void> refresh() => _request(refresh: true);

  Future<void> _request({required bool refresh}) async {
    if (!_enabled || loading) return;
    _timer?.cancel();
    loading = true;
    notifyListeners();
    final generation = _generation;
    HomeCatalogData? result;
    try {
      result = await load(refresh: refresh);
    } catch (_) {
      // Keep the last catalog when the provider is unavailable.
    }
    if (generation != _generation) return;
    loading = false;
    if (result != null) data = result;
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
    super.dispose();
  }
}
