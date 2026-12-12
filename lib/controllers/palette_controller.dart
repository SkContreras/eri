import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

class PaletteController extends GetxController {
  final palette = SameeriPalette.fallback.obs;

  // A detail route owns its shell tint only while visible. The featured
  // carousel's palette stays intact underneath stacked routes.
  final _overlay = Rxn<SameeriPalette>();
  Object? _owner;
  SameeriPalette get chrome => _overlay.value ?? palette.value;

  void showArtwork(Object owner, SameeriPalette? colors) {
    if (colors == null && !identical(_owner, owner)) return;
    _owner = colors == null ? null : owner;
    _overlay.value = colors;
  }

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
        // A stalled backdrop must not block every subsequent selection.
        final generator = await PaletteGenerator.fromImageProvider(
          image,
          size: const Size(240, 135),
          maximumColorCount: 20,
          timeout: const Duration(seconds: 5),
        );
        final result = _cache[key] = SameeriPalette.fromGenerator(generator);
        if (_cache.length > 64) _cache.remove(_cache.keys.first);
        if (request == _request) palette.value = result;
      } catch (_) {
        if (request == _request) palette.value = SameeriPalette.fallback;
      } finally {
        if (request == _request) _pendingKey = null;
      }
    });
    await _queue;
  }
}
