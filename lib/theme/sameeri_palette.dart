import 'package:flutter/material.dart';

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

  /// Keep colored text and the dark labels on filled buttons legible, even
  /// when the artwork is predominantly blue, red or violet.
  static Color readable(Color color) {
    if (color.computeLuminance() >= .36) return color;
    for (var step = 1; step < 10; step++) {
      final candidate = Color.lerp(color, Colors.white, step / 10)!;
      if (candidate.computeLuminance() >= .36) return candidate;
    }
    return Colors.white;
  }

  factory SameeriPalette.fromArtwork(Color primary, Color alternate) {
    final hue = HSLColor.fromColor(primary);
    final accent = readable(primary);
    return SameeriPalette(
      background: hue.withSaturation(.34).withLightness(.075).toColor(),
      surface: hue.withSaturation(.29).withLightness(.145).toColor(),
      accent: accent,
      accentSoft: Color.lerp(accent, Colors.white, .26)!,
      accentAlt: readable(alternate),
    );
  }

  factory SameeriPalette.inherited(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (scheme.brightness != Brightness.dark) return fallback;
    return SameeriPalette.fromArtwork(scheme.primary, scheme.secondary);
  }

  ThemeData materialTheme(ThemeData base) {
    final primary = readable(accent);
    final secondary = readable(accentAlt);
    const ink = Color(0xFF10121C);
    final colors = base.brightness == Brightness.dark
        ? base.colorScheme : const ColorScheme.dark();
    return base.copyWith(
      brightness: Brightness.dark,
      primaryColor: primary,
      textTheme: base.brightness == Brightness.dark
          ? base.textTheme
          : base.textTheme.apply(bodyColor: Colors.white, displayColor: Colors.white),
      colorScheme: colors.copyWith(
        primary: primary, onPrimary: ink,
        secondary: secondary, onSecondary: ink,
        primaryContainer: Color.lerp(surface, primary, .22),
        onPrimaryContainer: Color.lerp(primary, Colors.white, .68),
        secondaryContainer: Color.lerp(surface, secondary, .18),
        onSecondaryContainer: Color.lerp(secondary, Colors.white, .68),
        surface: surface,
        surfaceContainer: Color.lerp(surface, primary, .055),
        surfaceContainerHighest: Color.lerp(surface, primary, .13),
        surfaceTint: primary,
      ),
      progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
        color: primary, linearTrackColor: Color.lerp(surface, primary, .16),
      ),
      textSelectionTheme: base.textSelectionTheme.copyWith(
        cursorColor: primary, selectionColor: primary.withValues(alpha: .3),
        selectionHandleColor: primary,
      ),
    );
  }

  /// A stable tint while a title loads or its image has no usable chroma.
  /// Never borrow the last series' colors for a different title.
  factory SameeriPalette.forTitle(String identity) {
    var hash = 17;
    for (final unit in identity.codeUnits) {
      hash = ((hash * 31) + unit) & 0x7fffffff;
    }
    final hue = (hash * 137.508) % 360.0;
    return SameeriPalette.fromArtwork(
      HSLColor.fromAHSL(1, hue, .70, .68).toColor(),
      HSLColor.fromAHSL(1, (hue + 130) % 360, .64, .66).toColor(),
    );
  }
}
