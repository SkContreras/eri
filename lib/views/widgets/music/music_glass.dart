import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

/// Only the small floating controls sit over moving content. The library
/// shares one painted backdrop, including during scrolling and seeking.
class MusicGlass extends StatelessWidget {
  const MusicGlass({
    super.key,
    required this.child,
    required this.accent,
    this.radius = 15,
    this.floating = false,
    this.blur = false,
    this.duration = Duration.zero,
  });

  final Widget child;
  final Color accent;
  final double radius;
  final bool floating, blur;
  final Duration duration;

  static final _frost = ImageFilter.blur(sigmaX: 14, sigmaY: 14);

  @override
  Widget build(BuildContext context) {
    final corners = BorderRadius.circular(radius);
    final tint = Color.lerp(const Color(0xff1b1724), accent, .13)!;
    final panel = AnimatedContainer(
      duration: duration,
      decoration: BoxDecoration(
        borderRadius: corners,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: floating
              ? [
                  tint.withValues(alpha: blur ? .78 : .96),
                  const Color(0xd61a1724),
                  tint.withValues(alpha: blur ? .72 : .96),
                ]
              : [
                  Colors.white.withValues(alpha: .095),
                  Colors.white.withValues(alpha: .045),
                  accent.withValues(alpha: .09),
                ],
        ),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: corners,
        border: Border.all(
          color: Colors.white.withValues(alpha: floating ? .23 : .14),
        ),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
    if (!floating) return panel;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 22,
            offset: Offset(0, 7),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: corners,
        child: blur ? BackdropFilter(filter: _frost, child: panel) : panel,
      ),
    );
  }
}

class MusicAtmosphere extends StatelessWidget {
  const MusicAtmosphere({
    super.key,
    required this.colors,
    required this.duration,
    required this.child,
  });
  final SameeriPalette colors;
  final Duration duration;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hue = HSLColor.fromColor(colors.accent);
    final glow = hue.withLightness(.52).withSaturation(.82).toColor();
    final base = Color.lerp(const Color(0xff09080c), colors.background, .72)!;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: AnimatedContainer(
            duration: duration,
            decoration: BoxDecoration(
              color: base,
              gradient: RadialGradient(
                center: const Alignment(.64, -.57),
                radius: .79,
                colors: [
                  glow.withValues(alpha: .22),
                  glow.withValues(alpha: 0),
                ],
              ),
            ),
            foregroundDecoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-.68, .92),
                radius: .93,
                colors: [
                  glow.withValues(alpha: .18),
                  glow.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// A thin illuminated edge keeps tabs legible over artwork-derived colors.
class MusicTabEdge extends StatelessWidget {
  const MusicTabEdge({
    super.key,
    required this.active,
    required this.accent,
    required this.child,
  });
  final bool active;
  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: active
          ? LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                accent.withValues(alpha: 0),
                accent.withValues(alpha: .12),
              ],
            )
          : null,
      border: Border(
        bottom: BorderSide(
          color: active ? accent : Colors.transparent,
          width: 2,
        ),
      ),
    ),
    child: child,
  );
}
