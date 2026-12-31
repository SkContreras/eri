import 'package:flutter/material.dart';

/// The app's kana are part of the wordmark. Draw the two glyphs at a fixed
/// aspect ratio even when the OS has no Japanese fallback font installed.
class EriWordmark extends StatelessWidget {
  const EriWordmark({super.key, this.foreground});
  final Color? foreground;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'サメeri',
    excludeSemantics: true,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(size: const Size(43, 23), painter: _Kana(Theme.of(context).colorScheme.primary)),
          const SizedBox(width: 2),
          Text('eri', textScaler: TextScaler.noScaling, style: TextStyle(
            fontSize: 26, color: foreground ?? Colors.white, height: 1,
            fontWeight: FontWeight.w800, letterSpacing: -1,
          )),
        ],
      ),
    ),
  );
}

class _Kana extends CustomPainter {
  const _Kana(this.accent);

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final strokes = Path()
      ..moveTo(2, 8)..lineTo(19, 8)
      ..moveTo(6, 3)..lineTo(6, 13)
      ..moveTo(15, 2.5)..lineTo(15, 9)
      ..quadraticBezierTo(15, 17, 8, 20.5)
      ..moveTo(38.5, 3)..quadraticBezierTo(35, 14.5, 24, 20.5)
      ..moveTo(26, 7)..quadraticBezierTo(33, 10, 40.5, 18);
    canvas.drawPath(strokes, Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3.2
      ..color = accent);
  }

  @override
  bool shouldRepaint(_Kana oldDelegate) => accent != oldDelegate.accent;
}
