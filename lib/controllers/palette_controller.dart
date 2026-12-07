import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

class PaletteController extends GetxController {
  final palette = SameeriPalette.fallback.obs;
  final _cache = <String, SameeriPalette>{};

  Future<void> updateFrom(ImageProvider image, {required String key}) async {
    final hit = _cache[key];
    if (hit != null) {
      palette.value = hit;
      return;
    }
    try {
      final g = await PaletteGenerator.fromImageProvider(image,
          size: const Size(240, 135), maximumColorCount: 20);
      palette.value = _cache[key] = SameeriPalette.fromGenerator(g);
    } catch (_) {
      // Keep the previous palette if image extraction fails.
    }
  }
}
