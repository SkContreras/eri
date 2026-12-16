import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

class StoreMark extends CustomPainter {
  const StoreMark();

  @override
  void paint(Canvas canvas, Size size) =>
      paintStoreMark(canvas, Offset.zero & size, tile: false);

  @override
  bool shouldRepaint(StoreMark oldDelegate) => false;
}

/// Original Store artwork. The icon and the library header use the same mark,
/// so packaging needs neither a character illustration nor a web font.
void paintStoreMark(Canvas canvas, Rect bounds, {bool tile = true}) {
  canvas.save();
  canvas.translate(bounds.center.dx, bounds.center.dy);
  final scale = bounds.shortestSide / 256;
  canvas.scale(scale, scale);
  final paint = Paint();
  if (tile) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(-128, -128, 128, 128),
        const Radius.circular(56),
      ),
      paint..color = const Color(0xff201c37),
    );
  }
  void card(double angle, double x, double y, List<Color> colors) {
    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(angle);
    const box = Rect.fromLTRB(-84, -64, 84, 64);
    final shape = RRect.fromRectAndRadius(box, const Radius.circular(25));
    if (!tile || bounds.width > 32) {
      canvas.drawRRect(
        shape.inflate(5),
        paint..color = const Color(0xff292441),
      );
    }
    canvas.drawRRect(
      shape,
      paint..shader = ui.Gradient.linear(box.topLeft, box.bottomRight, colors),
    );
    paint.shader = null;
    canvas.restore();
  }

  card(-.25, -9, -18, const [Color(0xffa1fff1), Color(0xff47bbd5)]);
  card(.12, 8, 16, const [Color(0xffffc0d2), Color(0xfffe70af)]);
  canvas.translate(8, 16);
  canvas.rotate(.12);
  canvas.drawPath(
    Path()
      ..moveTo(-20, -28)
      ..quadraticBezierTo(-20, -40, -9, -34)
      ..lineTo(36, -7)
      ..quadraticBezierTo(48, 0, 36, 7)
      ..lineTo(-9, 34)
      ..quadraticBezierTo(-20, 40, -20, 28)
      ..close(),
    paint..color = const Color(0xff311a36),
  );
  canvas.restore();
}

/// Layered ridges and stars drawn at the size of the available space.
class StoreBackdrop extends CustomPainter {
  const StoreBackdrop({this.scene});
  final int? scene;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final hero = scene == null;
    final theme = const [
      [Color(0xffde884f), Color(0xff9d4f56), Color(0xff482e48)],
      [Color(0xff5cb8aa), Color(0xff377d92), Color(0xff253956)],
      [Color(0xff94a6fa), Color(0xff575996), Color(0xff312e62)],
      [Color(0xfffb8fa9), Color(0xff994473), Color(0xff352953)],
    ][scene ?? 3];
    final w = size.width, h = size.height;
    final radius = math.min(w, h);
    final focus = const [
      Offset(.67, .48),
      Offset(.58, .39),
      Offset(.70, .42),
      Offset(.56, .55),
    ][scene ?? 3];
    final center = Offset(w * focus.dx, h * focus.dy);
    final paint = Paint();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawRect(
      Offset.zero & size,
      paint
        ..shader = ui.Gradient.radial(center, radius * 1.12, [
          theme[0],
          theme[1].withValues(alpha: .04),
        ]),
    );
    paint.shader = null;
    if (!hero) {
      final sun = Rect.fromCircle(
        center: center,
        radius: radius * (scene == 0 ? .19 : .14),
      );
      final disk = Path()..addOval(sun);
      final moon = scene == 2
          ? Path.combine(
              PathOperation.difference,
              disk,
              Path()..addOval(sun.shift(Offset(radius * .09, -radius * .05))),
            )
          : disk;
      canvas.drawPath(moon, paint..color = const Color(0xffffe7cf));
    }
    for (var i = 1; i <= (hero ? 31 : 12); i++) {
      final x = ((i * 57 + (scene ?? 0) * 19) % 97) / 97 * w;
      final y = (.05 + (i * i * 17 % 43) / 78) * h;
      paint.color = const Color(
        0xfffbeafa,
      ).withValues(alpha: .35 + i % 4 * .17);
      if (i % 5 == 0) {
        final r = hero ? 6.0 : 3.5;
        canvas.drawPath(
          Path()
            ..moveTo(x, y - r)
            ..quadraticBezierTo(x, y, x + r * .75, y)
            ..quadraticBezierTo(x, y, x, y + r)
            ..quadraticBezierTo(x, y, x - r * .75, y)
            ..quadraticBezierTo(x, y, x, y - r),
          paint,
        );
      } else {
        canvas.drawCircle(Offset(x, y), .6 + i % 3 * .4, paint);
      }
    }
    void ridge(Color color, List<double> heights) {
      final path = Path()..moveTo(0, h);
      for (var i = 0; i < heights.length; i++) {
        path.lineTo(i / (heights.length - 1) * w, heights[i] * h);
      }
      path.lineTo(w, h);
      canvas.drawPath(path, paint..color = color);
    }

    ridge(theme[1], switch (scene) {
      1 => [.62, .44, .72, .41, .55, .66, .34, .46, .59],
      2 => [.4, .62, .55, .36, .65, .56, .62, .45, .37],
      _ => [.6, .3, .53, .47, .66, .6, .38, .52, .35],
    });
    ridge(Color.lerp(theme[1], theme[2], .55)!, [
      .4,
      .54,
      .45,
      .72,
      .65,
      .76,
      .59,
      .67,
      .49,
    ]);
    ridge(
      theme[2],
      scene == 1
          ? [.64, .85, .69, .58, .74, .79, .9, .73, .62]
          : [.57, .74, .64, .76, .82, .87, .77, .71, .55],
    );
    canvas.drawRect(
      Offset.zero & size,
      paint
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          const [Color(0x00000000), Color(0xffffffff)],
          const [.02, .54],
        ),
    );
    canvas.restore();
    if (hero) {
      paintStoreMark(
        canvas,
        Rect.fromCenter(
          center: Offset(w * .56, h * .49),
          width: radius * .94,
          height: radius * .94,
        ),
        tile: false,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(StoreBackdrop oldDelegate) => scene != oldDelegate.scene;
}
