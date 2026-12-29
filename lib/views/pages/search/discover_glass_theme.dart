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
  static const posterRadius = 13.0;
  static const posterInset = 2.0;
  static const pillRadius = 13.0;
  static const _accents = [cyan, pink, violet];

  /// Stable, inexpensive accents until artwork palette extraction in H3.
  static Color posterAccent(String title) {
    var hash = 0;
    for (final unit in title.codeUnits) {
      hash = (hash * 31 + unit) % 65521;
    }
    return _accents[hash % _accents.length];
  }

  // Only tint the backdrop. The shell owns the pattern, and poster images
  // are painted above this layer at full opacity.
  static LinearGradient panelGradient(ColorScheme scheme) => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: scheme.brightness == Brightness.dark
        ? [
            scheme.surface.withValues(alpha: .25),
            scheme.surface.withValues(alpha: .12),
            scheme.surface.withValues(alpha: .22),
          ]
        // Standalone light scaffolds need a dark base for white labels.
        : const [Color(0xFF15121F), Color(0xFF100F1A), Color(0xFF181329)],
  );

  static BoxDecoration pillHalo(bool selected, {bool shadows = true, ColorScheme? scheme}) => BoxDecoration(
    borderRadius: BorderRadius.circular(pillRadius),
    boxShadow: selected && shadows ? [
      BoxShadow(color: (scheme?.primary ?? cyan).withValues(alpha: .27), blurRadius: 9, spreadRadius: -2),
      BoxShadow(color: (scheme?.secondary ?? pink).withValues(alpha: .16), blurRadius: 8, spreadRadius: -2),
    ] : const [],
  );

  static final searchSurface = BoxDecoration(
    borderRadius: BorderRadius.circular(10),
    gradient: const LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight,
      colors: [Color(0x562E2939), Color(0x730E0D17), Color(0x4D272330)]),
  );

  static OutlineInputBorder searchBorder({bool focused = false, Color focusColor = cyan}) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(
      color: focused ? focusColor : const Color(0x578C91BF),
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
/// The shell supplies the pattern, including the user's plain option.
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
    glow(light.accent, const Alignment(-.85, -1.05), 1.05, .14);
    glow(light.alternate, const Alignment(1.04, .72), 1.10, .12);
    if (full) glow(light.accent, const Alignment(.58, 1.24), .75, .13);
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

  Widget _paint(DiscoverLight light, Widget content, DiscoverEffects effects, bool active,
      BoxDecoration glass) => Stack(fit: StackFit.expand, children: [
    Positioned.fill(child: IgnorePointer(child: RepaintBoundary(
      child: DecoratedBox(
        decoration: glass,
        child: effects.dynamicLighting && active
          ? CustomPaint(painter: DiscoverAmbientPainter(light, full: effects.fullLighting))
          : const SizedBox.expand(),
      ),
    ))),
    content,
  ]);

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
    final glass = BoxDecoration(gradient: DiscoverGlassTheme.panelGradient(scheme));
    final home = scheme.brightness == Brightness.dark
        ? (accent: scheme.primary, alternate: scheme.secondary)
        : DiscoverArtworkColors.fallback;
    DiscoverLight visibleLight(DiscoverLight light) =>
        effects.dynamicLighting && light != DiscoverArtworkColors.fallback ? light : home;
    return SizedBox.expand(
      child: controller == null ? _paint(home, content, effects, active, glass) :
          ValueListenableBuilder<DiscoverLight>(
            valueListenable: controller, child: content,
            builder: (context, light, content) => TweenAnimationBuilder<DiscoverLight>(
              tween: _LightTween(end: visibleLight(light)),
              duration: animate ? effects.ambientDuration : Duration.zero,
              curve: Curves.easeOutCubic, child: content,
              builder: (context, color, content) => _paint(
                animate ? color : visibleLight(light), content!, effects, active, glass),
            ),
          ),
    );
  }
}
