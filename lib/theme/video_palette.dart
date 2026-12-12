import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'artwork_colors.dart';
import 'sameeri_palette.dart';

/// One instance per video. Ignore black cuts, white flashes and tiny variations.
/// Blend on the short hue arc so transitions don't pass through muddy gray.
class VideoPalette {
  SameeriPalette? current;

  bool accept(Uint8List rgba) {
    final light = DiscoverArtworkColors.fromPixels(rgba, minPixels: 16);
    if (light == null) return false;
    final last = current;
    if (last == null) {
      current = SameeriPalette.fromArtwork(light.accent, light.alternate);
      return true;
    }
    Color approach(Color from, Color to) {
      final a = HSLColor.fromColor(from), b = HSLColor.fromColor(to);
      final delta = (b.hue - a.hue + 540) % 360 - 180;
      if (delta.abs() < 12) return from;
      return b.withHue((a.hue + .48 * delta) % 360).toColor();
    }
    final primary = approach(last.accent, light.accent);
    final secondary = approach(last.accentAlt, light.alternate);
    if (primary == last.accent && secondary == last.accentAlt) return false;
    current = SameeriPalette.fromArtwork(primary, secondary);
    return true;
  }
}
