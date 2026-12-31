import 'package:flutter/material.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

/// Shared dark palette for the two in-app playback surfaces.
class MediaSurfaceTheme extends StatelessWidget {
  const MediaSurfaceTheme({super.key, required this.child, this.palette});
  final SameeriPalette? palette;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const fallback = ColorScheme.dark(
      primary: Color(0xff72d6ed),
      onPrimary: Color(0xff062f39),
      primaryContainer: Color(0xff234350),
      onPrimaryContainer: Color(0xffc1f2ff),
      secondary: Color(0xff83e0d9),
      onSecondary: Color(0xff053432),
      secondaryContainer: Color(0xff224651),
      onSecondaryContainer: Color(0xffc3effc),
      surface: Color(0xff151f2b),
      onSurface: Color(0xffeef6fa),
      surfaceContainer: Color(0xff192731),
      surfaceContainerHighest: Color(0xff2b3d49),
      onSurfaceVariant: Color(0xffb9cedb),
      outline: Color(0xff55717f),
      outlineVariant: Color(0xff334755),
    );
    final inherited = Theme.of(context);
    final dark = inherited.brightness == Brightness.dark
        ? inherited
        : ThemeData.dark(useMaterial3: true);
    final base = palette?.materialTheme(dark) ?? dark;
    final scheme = palette == null ? fallback : base.colorScheme;
    return Theme(
      data: base.copyWith(
        colorScheme: scheme,
        scaffoldBackgroundColor: palette?.background ?? const Color(0xff101720),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        chipTheme: base.chipTheme.copyWith(
          selectedColor: scheme.primaryContainer,
          backgroundColor: scheme.surface.withValues(alpha: .65),
          side: BorderSide(color: scheme.primary.withValues(alpha: .24)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ),
      child: child,
    );
  }
}
