import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';

class NeonBackground extends StatelessWidget {
  const NeonBackground({super.key, required this.child});

  final Widget child;
  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PaletteController>();
    final base = Theme.of(context);
    final duration = MediaQuery.maybeDisableAnimationsOf(context) == true
        ? Duration.zero : const Duration(milliseconds: 320);
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(child: RepaintBoundary(
          child: Obx(() {
            final p = pc.chrome;
            Widget glow(Color color, Alignment at, double radius) => AnimatedContainer(
              duration: duration,
              decoration: BoxDecoration(gradient: RadialGradient(
                center: at, radius: radius,
                colors: [color, color.withValues(alpha: 0)],
              )),
            );
            return Stack(fit: StackFit.expand, children: [
              AnimatedContainer(duration: duration, color: p.background),
              glow(p.accent.withValues(alpha: .30), const Alignment(-.9, -1.1), .9),
              glow(p.accentAlt.withValues(alpha: .20), const Alignment(.95, .1), .8),
              glow(p.accent.withValues(alpha: .22), const Alignment(1.0, 1.2), .7),
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: p.accent),
                duration: duration,
                builder: (context, color, _) => CustomPaint(
                  painter: _Streaks(color ?? p.accent),
                ),
              ),
            ]);
          }),
        )),
        Obx(() => Theme(data: pc.palette.value.materialTheme(base), child: child)),
      ],
    );
  }
}

class _Streaks extends CustomPainter {
  _Streaks(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    void band(double x0, double w, double op) {
      final path = Path()
        ..moveTo(s.width * x0, 0)
        ..lineTo(s.width * (x0 + w), 0)
        ..lineTo(s.width * (x0 + w) - s.height * .55, s.height)
        ..lineTo(s.width * x0 - s.height * .55, s.height)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withOpacity(op), color.withOpacity(0)],
          ).createShader(Offset.zero & s),
      );
    }

    band(.52, .10, .10);
    band(.70, .04, .07);
  }

  @override
  bool shouldRepaint(_Streaks o) => o.color != color;
}
