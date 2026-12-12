import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'discover_lighting.dart';
import 'discover_effects.dart';

/// Paint-only glass material. No backdrop blur, image readback, saveLayer,
/// extra network requests or per-poster controllers. H1 geometry stays fixed.
abstract final class DiscoverGlassTheme {
  static const cyan = Color(0xFF78E5FF);
  static const pink = Color(0xFFFF82D9);
  static const violet = Color(0xFFB0A0FF);
  static const muted = Color(0xFFD7D2E8);
  static const panelRadius = 20.0;
  static const posterRadius = 13.0;
  static const posterInset = 2.0;
  static const pillRadius = 28.0;
  static const _accents = [cyan, pink, violet];

  /// Stable, inexpensive accents until artwork palette extraction in H3.
  static Color posterAccent(String title) {
    var hash = 0;
    for (final unit in title.codeUnits) {
      hash = (hash * 31 + unit) % 65521;
    }
    return _accents[hash % _accents.length];
  }

  static const panelGradient = LinearGradient(
    begin: Alignment.topLeft, end: Alignment.bottomRight,
    colors: [Color(0xB331254D), Color(0xDB15192D), Color(0xBA103342)],
    stops: [0, .53, 1],
  );
  static final panelShadow = BoxDecoration(
    borderRadius: BorderRadius.circular(panelRadius),
    boxShadow: const [
      BoxShadow(color: Color(0x292ABDEB), blurRadius: 18, spreadRadius: -4),
      BoxShadow(color: Color(0x25EF64CE), blurRadius: 15, spreadRadius: -5),
    ],
  );

  static ShapeDecoration pill(bool selected, {ColorScheme? scheme}) => ShapeDecoration(
    shape: StadiumBorder(side: BorderSide(
      color: selected ? const Color(0xDCF0E7FF) : const Color(0x668F95BA))),
    gradient: selected
      ? LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight,
          colors: [scheme?.primary ?? cyan, scheme?.secondary ?? pink])
      : const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0x773B3457), Color(0x99202B40)]),
  );

  static BoxDecoration pillHalo(bool selected, {bool shadows = true, ColorScheme? scheme}) => BoxDecoration(
    borderRadius: BorderRadius.circular(pillRadius),
    boxShadow: selected && shadows ? [
      BoxShadow(color: (scheme?.primary ?? cyan).withValues(alpha: .27), blurRadius: 9, spreadRadius: -2),
      BoxShadow(color: (scheme?.secondary ?? pink).withValues(alpha: .16), blurRadius: 8, spreadRadius: -2),
    ] : const [],
  );

  static final searchSurface = BoxDecoration(
    borderRadius: BorderRadius.circular(pillRadius),
    gradient: const LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight,
      colors: [Color(0x80382B4B), Color(0x90203045), Color(0x70244657)]),
  );

  static OutlineInputBorder searchBorder({bool focused = false, Color focusColor = cyan}) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(pillRadius),
    borderSide: BorderSide(
      color: focused ? focusColor : const Color(0xAA8C91BF),
      width: focused ? 1.5 : 1,
    ),
  );

  static BoxDecoration posterFrame(Color accent, {Color? alternate, required bool active,
    double? emphasis, bool shadows = true}) {
    final level = (emphasis ?? (active ? 1.0 : 0.0)).clamp(0.0, 1.0).toDouble();
    double mix(double idle, double focused) => idle + (focused - idle) * level;
    final bright = mix(.83, .96);
    final opposite = alternate ?? (accent == pink ? cyan : pink);
    return BoxDecoration(
      borderRadius: BorderRadius.circular(posterRadius),
      gradient: LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [
          Color.lerp(accent, Colors.white, .5)!.withValues(alpha: bright),
          accent.withValues(alpha: mix(.40, .80)),
          const Color(0xFF42415B),
          opposite.withValues(alpha: mix(.75, .92)),
        ],
        stops: const [0, .25, .62, 1],
      ),
      // A single modest shadow per visible card, not a blurred child layer.
      boxShadow: [
        if (shadows) BoxShadow(color: accent.withValues(alpha: mix(.17, .32)),
          blurRadius: mix(7, 12), spreadRadius: mix(-1, 0)),
      ],
    );
  }

  static const posterSheen = BoxDecoration(gradient: LinearGradient(
    begin: Alignment.topCenter, end: Alignment.bottomCenter,
    colors: [Color(0x24FFFFFF), Color(0x06FFFFFF), Colors.transparent],
    stops: [0, .24, 1],
  ));
}

/// Draw thin continuous rim and localized specular highlights. The painter is
/// on the foreground, so the border survives opaque posters and scrolling.
/// Ordinary canvas strokes only; no image filters or mask filters.
class DiscoverGlassRim extends CustomPainter {
  const DiscoverGlassRim({
    required this.radius, required this.accent, this.alternate,
    this.panel = false, this.active = false, this.emphasis, this.highlights = 2,
  });

  final double radius;
  final Color accent;
  final Color? alternate;
  final bool panel, active;
  final double? emphasis;
  final int highlights;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 2 || size.height <= 2) return;
    final rect = (Offset.zero & size).deflate(.75);
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius - .75));
    final opposite = alternate ?? (accent == DiscoverGlassTheme.pink
        ? DiscoverGlassTheme.cyan : DiscoverGlassTheme.pink);
    final level = (emphasis ?? (active ? 1.0 : 0.0)).clamp(0.0, 1.0).toDouble();
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true
      ..strokeWidth = 1.2
      ..shader = LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [
          accent.withValues(alpha: panel ? .90 : .76 + .14 * level),
          const Color(0x667D83A7),
          opposite.withValues(alpha: panel ? .88 : .76 + .12 * level),
        ],
      ).createShader(rect);
    canvas.drawRRect(shape, base);

    // Radial falloff lights only short stretches of the rim. It adds a
    // polished edge without a separate shader layer for the whole poster.
    void shine(Alignment center, Color color) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..isAntiAlias = true
        ..strokeWidth = 1.25 + .35 * level
        ..shader = RadialGradient(
          center: center, radius: panel ? .38 : .58,
          colors: [Colors.white.withValues(alpha: .9),
            color.withValues(alpha: .75), color.withValues(alpha: 0)],
          stops: const [0, .28, 1],
        ).createShader(rect);
      canvas.drawRRect(shape, paint);
    }
    if (highlights > 0) shine(const Alignment(-.65, -1), accent);
    if (highlights > 1) shine(const Alignment(.78, 1), opposite);
  }

  @override
  bool shouldRepaint(covariant DiscoverGlassRim oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.accent != accent ||
      oldDelegate.panel != panel || oldDelegate.active != active || oldDelegate.alternate != alternate ||
      oldDelegate.emphasis != emphasis || oldDelegate.highlights != highlights;
}

/// Viewport-sized ambient lighting, independent from scrolling content.
/// A few gradients and two reflection bands, no blur or continuous animation.
class DiscoverAmbientPainter extends CustomPainter {
  const DiscoverAmbientPainter(this.light, {this.full = true});
  final DiscoverLight light;
  final bool full;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    void glow(Color color, Alignment center, double radius, double intensity) {
      canvas.drawRect(rect, Paint()..shader = RadialGradient(
        center: center, radius: radius,
        colors: [color.withValues(alpha: intensity),
          color.withValues(alpha: intensity * .32), color.withValues(alpha: 0)],
        stops: const [0, .42, 1],
      ).createShader(rect));
    }
    glow(light.accent, const Alignment(-.85, -1.05), 1.05, .32);
    glow(light.alternate, const Alignment(1.04, .72), 1.10, .29);
    if (full) glow(light.accent, const Alignment(.58, 1.24), .75, .13);

    void streak(double x, double width, Color color, double alpha) {
      final path = Path()
        ..moveTo(size.width * x, 0)
        ..lineTo(size.width * (x + width), 0)
        ..lineTo(size.width * (x + width) - size.height * .55, size.height)
        ..lineTo(size.width * x - size.height * .55, size.height)
        ..close();
      canvas.drawPath(path, Paint()..shader = LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: alpha), color.withValues(alpha: 0)],
      ).createShader(rect));
    }
    if (full) {
      streak(.46, .075, light.accent, .09);
      streak(.65, .035, light.alternate, .065);
    }
  }

  @override
  bool shouldRepaint(covariant DiscoverAmbientPainter oldDelegate) =>
      oldDelegate.light != light || oldDelegate.full != full;
}

class _LightTween extends Tween<DiscoverLight> {
  _LightTween({required DiscoverLight end}) : super(begin: DiscoverArtworkColors.fallback, end: end);
  @override
  DiscoverLight lerp(double t) => (
    accent: Color.lerp(begin!.accent, end!.accent, t)!,
    alternate: Color.lerp(begin!.alternate, end!.alternate, t)!,
  );
}

class DiscoverGlassPanel extends StatelessWidget {
  const DiscoverGlassPanel({super.key, required this.child, this.ambient});
  final Widget child;
  final ValueListenable<DiscoverLight>? ambient;

  Widget _paint(DiscoverLight light, Widget content, DiscoverEffects effects, bool active) => CustomPaint(
    foregroundPainter: DiscoverGlassRim(
      radius: DiscoverGlassTheme.panelRadius, accent: light.accent,
      alternate: light.alternate, panel: true,
      highlights: !effects.dynamicLighting || !active ? 0 : effects.fullLighting ? 2 : 1),
    // Clip just the glass. A viewport-sized rounded clip around every
    // glyph, shadow and poster forces the rasterizer to mask the whole grid.
    child: Stack(fit: StackFit.expand, children: [
      Positioned.fill(child: IgnorePointer(child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(DiscoverGlassTheme.panelRadius),
          child: DecoratedBox(
            decoration: const BoxDecoration(gradient: DiscoverGlassTheme.panelGradient),
            child: effects.dynamicLighting && active
                ? CustomPaint(painter: DiscoverAmbientPainter(light, full: effects.fullLighting))
                : const SizedBox.expand(),
          ),
        ),
      ))),
      // The scroll view clips vertically. Its 12+ px horizontal insets
      // keep cards inside the 20 px corners at either scroll limit.
      Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: content),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final controller = ambient;
    final content = RepaintBoundary(child: child);
    final scope = DiscoverEffectsScope.maybeOf(context);
    final effects = scope?.effects ?? DiscoverEffects.cinematic;
    final active = scope?.active ?? true;
    final animate = active && (scope?.animations ?? true) &&
        !MediaQuery.disableAnimationsOf(context) && TickerMode.valuesOf(context).enabled;
    final scheme = Theme.of(context).colorScheme;
    final home = scheme.brightness == Brightness.dark
        ? (accent: scheme.primary, alternate: scheme.secondary)
        : DiscoverArtworkColors.fallback;
    DiscoverLight visibleLight(DiscoverLight light) =>
        effects.dynamicLighting && light != DiscoverArtworkColors.fallback ? light : home;
    final decoration = effects.shadows && active
      ? effects.fullLighting ? DiscoverGlassTheme.panelShadow
        : BoxDecoration(borderRadius: BorderRadius.circular(DiscoverGlassTheme.panelRadius),
            boxShadow: const [BoxShadow(color: Color(0x252ABDEB), blurRadius: 10, spreadRadius: -3)])
      : const BoxDecoration();
    return DecoratedBox(
      decoration: decoration,
      child: controller == null ? _paint(home, content, effects, active) :
          ValueListenableBuilder<DiscoverLight>(
            valueListenable: controller, child: content,
            builder: (context, light, content) => TweenAnimationBuilder<DiscoverLight>(
              tween: _LightTween(end: visibleLight(light)),
              duration: animate ? effects.ambientDuration : Duration.zero,
              curve: Curves.easeOutCubic, child: content,
              builder: (context, color, content) => _paint(
                animate ? color : visibleLight(light), content!, effects, active),
            ),
          ),
    );
  }
}
