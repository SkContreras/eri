import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';

class SameeriPalette {
  const SameeriPalette({
    required this.background,
    required this.surface,
    required this.accent,
    required this.accentSoft,
    required this.accentAlt,
  });

  final Color background, surface, accent, accentSoft, accentAlt;

  static const fallback = SameeriPalette(
    background: Color(0xFF0A0B1A),
    surface: Color(0xFF14172B),
    accent: Color(0xFFFF4F9A),
    accentSoft: Color(0xFFFF86B6),
    accentAlt: Color(0xFF2EE6C5),
  );

  Color get onAccent =>
      ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
          ? Colors.white
          : const Color(0xFF1A0B14);

  factory SameeriPalette.fromGenerator(PaletteGenerator g) {
    final base = (g.vibrantColor ?? g.lightVibrantColor ?? g.dominantColor)
            ?.color ??
        fallback.accent;
    final b = HSLColor.fromColor(base);
    final accent = _hsl(base,
        s: _c(b.saturation, .65, 1), l: _c(b.lightness, .55, .68));
    final accentHue = HSLColor.fromColor(accent).hue;

    // Secundario: el swatch vistoso con el tono más lejano al principal.
    Color? alt;
    var far = 0.0;
    for (final sw in g.paletteColors) {
      final h = HSLColor.fromColor(sw.color);
      if (h.saturation < .35 || h.lightness < .3 || h.lightness > .8) continue;
      final d = _hueDist(h.hue, accentHue);
      if (d > far) {
        far = d;
        alt = sw.color;
      }
    }
    final altBase = (far >= 50 ? alt : null) ?? _hsl(accent, dh: 150);
    final a = HSLColor.fromColor(altBase);

    final bgBase = (g.darkMutedColor ?? g.dominantColor)?.color ??
        fallback.background;
    final s = _c(HSLColor.fromColor(bgBase).saturation, .25, .5);

    return SameeriPalette(
      background: _hsl(bgBase, s: s, l: .06),
      surface: _hsl(bgBase, s: s, l: .12),
      accent: accent,
      accentSoft: _hsl(accent,
          dh: -14,
          l: _c(HSLColor.fromColor(accent).lightness + .12, 0, .8)),
      accentAlt: _hsl(altBase,
          s: _c(a.saturation, .6, 1), l: _c(a.lightness, .5, .65)),
    );
  }

  static double _c(double v, double lo, double hi) =>
      v < lo ? lo : (v > hi ? hi : v);

  static double _hueDist(double a, double b) {
    final d = (a - b).abs();
    return d > 180 ? 360 - d : d;
  }

  static Color _hsl(Color c, {double? s, double? l, double dh = 0}) {
    final h = HSLColor.fromColor(c);
    return HSLColor.fromAHSL(
            1, (h.hue + dh) % 360, s ?? h.saturation, l ?? h.lightness)
        .toColor();
  }
}
