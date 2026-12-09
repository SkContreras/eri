import 'package:flutter/material.dart';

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

  static ShapeDecoration pill(bool selected) => ShapeDecoration(
    shape: StadiumBorder(side: BorderSide(
      color: selected ? const Color(0xDCF0E7FF) : const Color(0x668F95BA))),
    gradient: selected
      ? const LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight,
          colors: [Color(0xFF7AE9FF), Color(0xFF9EC6FC), Color(0xFFDBA4F3)])
      : const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0x773B3457), Color(0x99202B40)]),
  );

  static BoxDecoration pillHalo(bool selected) => BoxDecoration(
    borderRadius: BorderRadius.circular(pillRadius),
    boxShadow: selected ? const [
      BoxShadow(color: Color(0x4578DFFF), blurRadius: 9, spreadRadius: -2),
      BoxShadow(color: Color(0x27FF82D9), blurRadius: 8, spreadRadius: -2),
    ] : const [],
  );

  static final searchSurface = BoxDecoration(
    borderRadius: BorderRadius.circular(pillRadius),
    gradient: const LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight,
      colors: [Color(0x80382B4B), Color(0x90203045), Color(0x70244657)]),
  );

  static OutlineInputBorder searchBorder({bool focused = false}) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(pillRadius),
    borderSide: BorderSide(
      color: focused ? cyan : const Color(0xAA8C91BF),
      width: focused ? 1.5 : 1,
    ),
  );

  static BoxDecoration posterFrame(Color accent, {required bool active}) {
    final bright = active ? .96 : .83;
    final opposite = accent == pink ? cyan : pink;
    return BoxDecoration(
      borderRadius: BorderRadius.circular(posterRadius),
      gradient: LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [
          Color.lerp(accent, Colors.white, .5)!.withValues(alpha: bright),
          accent.withValues(alpha: active ? .80 : .40),
          const Color(0xFF42415B),
          opposite.withValues(alpha: active ? .92 : .75),
        ],
        stops: const [0, .25, .62, 1],
      ),
      // A single modest shadow per visible card, not a blurred child layer.
      boxShadow: [
        BoxShadow(color: accent.withValues(alpha: active ? .32 : .17),
          blurRadius: active ? 12 : 7, spreadRadius: active ? 0 : -1),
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
    required this.radius, required this.accent,
    this.panel = false, this.active = false,
  });

  final double radius;
  final Color accent;
  final bool panel, active;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 2 || size.height <= 2) return;
    final rect = (Offset.zero & size).deflate(.75);
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius - .75));
    final opposite = accent == DiscoverGlassTheme.pink
        ? DiscoverGlassTheme.cyan : DiscoverGlassTheme.pink;
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true
      ..strokeWidth = 1.2
      ..shader = LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [
          accent.withValues(alpha: panel || active ? .90 : .76),
          const Color(0x667D83A7),
          opposite.withValues(alpha: panel || active ? .88 : .76),
        ],
      ).createShader(rect);
    canvas.drawRRect(shape, base);

    // Radial falloff lights only short stretches of the rim. It adds a
    // polished edge without a separate shader layer for the whole poster.
    void shine(Alignment center, Color color) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..isAntiAlias = true
        ..strokeWidth = active ? 1.6 : 1.25
        ..shader = RadialGradient(
          center: center, radius: panel ? .38 : .58,
          colors: [Colors.white.withValues(alpha: .9),
            color.withValues(alpha: .75), color.withValues(alpha: 0)],
          stops: const [0, .28, 1],
        ).createShader(rect);
      canvas.drawRRect(shape, paint);
    }
    shine(const Alignment(-.65, -1), accent);
    shine(const Alignment(.78, 1), opposite);
  }

  @override
  bool shouldRepaint(covariant DiscoverGlassRim oldDelegate) =>
      oldDelegate.radius != radius || oldDelegate.accent != accent ||
      oldDelegate.panel != panel || oldDelegate.active != active;
}

class DiscoverGlassPanel extends StatelessWidget {
  const DiscoverGlassPanel({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: DiscoverGlassTheme.panelShadow,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(DiscoverGlassTheme.panelRadius),
      child: CustomPaint(
        foregroundPainter: const DiscoverGlassRim(
          radius: DiscoverGlassTheme.panelRadius, accent: DiscoverGlassTheme.violet, panel: true),
        child: DecoratedBox(
          decoration: const BoxDecoration(gradient: DiscoverGlassTheme.panelGradient),
          child: child,
        ),
      ),
    ),
  );
}
