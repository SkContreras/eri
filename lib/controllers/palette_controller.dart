import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

class PaletteController extends GetxController {
  final palette = SameeriPalette.fallback.obs;
  final _cache = <String, SameeriPalette>{};
  int _request = 0;
  String? _pendingKey;
  Future<void> _queue = Future.value();

  void reset() {
    _request++;
    _pendingKey = null;
    palette.value = SameeriPalette.fallback;
  }

  Future<void> updateFrom(ImageProvider<Object> image, {required String key}) async {
    if (_pendingKey == key) return;
    final request = ++_request;
    _pendingKey = key;
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit;
      _pendingKey = null;
      palette.value = hit;
      return;
    }
    _queue = _queue.then((_) async {
    if (request != _request) return;
    try {
      final g = await PaletteGenerator.fromImageProvider(image,
          size: const Size(240, 135), maximumColorCount: 20);
      final result = _cache[key] = SameeriPalette.fromGenerator(g);
      if (_cache.length > 64) _cache.remove(_cache.keys.first);
      if (request == _request) palette.value = result;
    } catch (_) {
      // Keep the previous palette if image extraction fails.
    } finally {
      if (request == _request) _pendingKey = null;
    }
    });
    await _queue;
  }
}
