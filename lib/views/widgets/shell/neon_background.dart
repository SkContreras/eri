import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

class NeonBackground extends StatelessWidget {
  const NeonBackground({super.key, required this.child, this.light = false});
  final bool light;

  final Widget child;
  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PaletteController>();
    final animate =
        MediaQuery.maybeDisableAnimationsOf(context) != true &&
        TickerMode.valuesOf(context).enabled;
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: RepaintBoundary(
            child: Obx(
              () => GlassBackground(
                palette: pc.chrome,
                light: light,
                artwork: Appearance.shared.palette == null,
                pattern: Appearance.shared.pattern.value,
                animate: animate,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// The shell and the settings previews share the same light and geometry.
class GlassBackground extends StatelessWidget {
  const GlassBackground({
    super.key,
    required this.palette,
    required this.pattern,
    this.artwork = false,
    this.animate = false,
    this.light = false,
    this.child,
  });

  final SameeriPalette palette;
  final BackgroundPattern pattern;
  final bool animate, light, artwork;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    // Text accents are deliberately light. Recover their hue in a darker
    // range and limit bright greens/yellows to keep labels readable.
    final tint = HSLColor.fromColor(
      palette.accent,
    ).withLightness(.44).toColor();
    final alternate = HSLColor.fromColor(
      palette.accentAlt,
    ).withLightness(.44).toColor();
    Color shade(double amount, {double secondary = 0}) {
      final hue = artwork ? Color.lerp(tint, alternate, secondary)! : tint;
      final strength = 1 - .48 * hue.computeLuminance();
      return Color.lerp(
        light ? Colors.white : palette.background,
        hue,
        light ? .055 + strength * amount * .45 : strength * amount,
      )!;
    }

    final decoration = BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          shade(.57),
          shade(.23),
          shade(artwork ? .13 : .045, secondary: .4),
          shade(.44, secondary: .84),
        ],
        stops: const [0, .32, .62, 1],
      ),
    );
    final content = pattern == BackgroundPattern.plain
        ? child
        : CustomPaint(painter: _GlassPattern(pattern), child: child);
    if (!animate) return DecoratedBox(decoration: decoration, child: content);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
      decoration: decoration,
      child: content,
    );
  }
}

/// Static reflections, clipped to the canvas. No blur, timer or scroll listener.
class _GlassPattern extends CustomPainter {
  const _GlassPattern(this.pattern);
  final BackgroundPattern pattern;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final w = size.width, h = size.height;
    canvas.save();
    canvas.clipRect(bounds);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = (size.shortestSide / 600).clamp(.55, 1.1)
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0x46FFFFFF), Color(0x06FFFFFF), Color(0x32FFFFFF)],
        stops: [0, .53, 1],
      ).createShader(bounds);
    final reflection = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x20FFFFFF), Color(0x03FFFFFF), Color(0x16FFFFFF)],
        stops: [0, .58, 1],
      ).createShader(bounds);

    switch (pattern) {
      case BackgroundPattern.prism:
        final shift = (h * .55).clamp(0.0, w * .52);
        void pane(double start, double width) {
          final x = start * w;
          final strip = Path()
            ..moveTo(x, 0)
            ..relativeLineTo(width * w, 0)
            ..relativeLineTo(-shift, h)
            ..relativeLineTo(-width * w, 0)
            ..close();
          canvas.drawPath(strip, reflection);
          canvas.drawLine(Offset(x, 0), Offset(x - shift, h), edge);
        }
        pane(.26, .045);
        pane(.52, .10);
        pane(.70, .034);
        pane(1.1, .12);
      case BackgroundPattern.waves:
        // Two fans of contours that follow the visible edges of the banner.
        for (var i = 0; i < 2; i++) {
          final fan = Path();
          for (var n = 0; n < 6; n++) {
            final y = h * (.54 + .047 * n);
            final wave = Path()
              ..moveTo(-1, y)
              ..cubicTo(
                w * .28,
                y,
                w * .17,
                h * 1.12,
                w * (.58 + .04 * n),
                h * 1.02,
              );
            fan.addPath(wave, Offset.zero);
            if (n == 2) {
              wave
                ..lineTo(-1, h * 1.04)
                ..close();
              canvas.drawPath(wave, reflection);
            }
          }
          canvas.drawPath(fan, edge);
          canvas.translate(w, h);
          canvas.scale(-1, -1);
        }
      case BackgroundPattern.orbits:
        for (final center in [
          Offset(-.08 * w, -.18 * h),
          Offset(w * 1.08, h * 1.18),
        ]) {
          Rect ring(double radius) => Rect.fromCenter(
            center: center,
            width: w * radius,
            height: h * radius * 1.65,
          );
          final band = Path()
            ..fillType = PathFillType.evenOdd
            ..addOval(ring(.85))
            ..addOval(ring(.68));
          canvas.drawPath(band, reflection);
          for (final r in [.48, .64, .68, .85, 1.12]) {
            canvas.drawOval(ring(r), edge);
          }
        }
      case BackgroundPattern.plain:
        break;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassPattern oldDelegate) =>
      oldDelegate.pattern != pattern;
}
