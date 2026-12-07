import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

class PaletteController extends GetxController {
  final palette = SameeriPalette.fallback.obs;
  final _cache = <String, SameeriPalette>{};
  int _request = 0;

  Future<void> updateFrom(ImageProvider image, {required String key}) async {
    final request = ++_request;
    final hit = _cache[key];
    if (hit != null) {
      palette.value = hit;
      return;
    }
    try {
      final g = await PaletteGenerator.fromImageProvider(image,
          size: const Size(240, 135), maximumColorCount: 20);
      final result = _cache[key] = SameeriPalette.fromGenerator(g);
      if (request == _request) palette.value = result;
    } catch (_) {
      // Keep the previous palette if image extraction fails.
    }
  }
}
