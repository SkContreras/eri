import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';

class NeonBackground extends StatelessWidget {
  const NeonBackground({super.key, required this.child});

  final Widget child;
  static const _d = Duration(milliseconds: 800);

  Widget _glow(Color c, Alignment at, double r) => AnimatedContainer(
        duration: _d,
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: at,
            radius: r,
            colors: [c, c.withOpacity(0)],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final pc = Get.find<PaletteController>();
    final base = Theme.of(context);
    return Obx(() {
      final p = pc.chrome;
      final home = pc.palette.value;
      return Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedContainer(duration: _d, color: p.background),
                _glow(p.accent.withOpacity(.30), const Alignment(-.9, -1.1), .9),
                _glow(p.accentAlt.withOpacity(.20), const Alignment(.95, .1), .8),
                _glow(p.accent.withOpacity(.22), const Alignment(1.0, 1.2), .7),
                TweenAnimationBuilder<Color?>(
                  tween: ColorTween(end: p.accent),
                  duration: _d,
                  builder: (context, color, _) => CustomPaint(
                    painter: _Streaks(color ?? p.accent),
                  ),
                ),
              ],
            ),
          ),
          Theme(data: home.materialTheme(base), child: child),
        ],
      );
    });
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
