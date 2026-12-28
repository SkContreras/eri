import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:jiruhub/services/achievements/catalog.dart';

const _night = Color(0xff111836);
const _ivory = Color(0xfffff7da);
Paint _fill(Color c) => Paint()..color = c;
Paint _pen(Color c, double width) => _fill(c)
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..style = PaintingStyle.stroke;
Path _poly(List<double> a) {
  final path = Path()..moveTo(a[0], a[1]);
  for (var n = 2; n < a.length; n += 2) {
    path.lineTo(a[n], a[n + 1]);
  }
  return path..close();
}

Path _star(int points, double outer, double inner) {
  final p = Path();
  for (var i = 0; i < points * 2; i++) {
    final a = i * math.pi / points, r = i.isEven ? outer : inner;
    if (i == 0) {
      p.moveTo(0, -outer);
    } else {
      p.lineTo(math.sin(a) * r, -math.cos(a) * r);
    }
  }
  return p..close();
}

void _symbol(Canvas c, Insignia mark, Color light, Color tint) {
  final ink = _fill(light),
      cut = _fill(_night),
      line = _pen(light, 3.4),
      accent = _fill(tint);
  void dot(double x, double y, double r, [Paint? p]) =>
      c.drawCircle(Offset(x, y), r, p ?? ink);
  void glint(double x, double y, double r) =>
      c.drawPath(_star(4, r, r * .32).shift(Offset(x, y)), ink);
  void ring(double radius) => c.drawCircle(Offset.zero, radius, line);
  void stroke(double x, double y, double u, double v) =>
      c.drawLine(Offset(x, y), Offset(u, v), line);
  void polygon(List<double> a, [Paint? p]) => c.drawPath(_poly(a), p ?? ink);
  c.save();
  switch (mark) {
    case Insignia.sprout:
      c.drawPath(
        Path()
          ..moveTo(0, 0)
          ..quadraticBezierTo(-3, -17, -20, -15)
          ..quadraticBezierTo(-19, 2, 0, 0),
        accent,
      );
      c.drawPath(
        Path()
          ..moveTo(0, 0)
          ..quadraticBezierTo(1, -19, 19, -20)
          ..quadraticBezierTo(21, -2, 0, 0),
        ink,
      );
      stroke(0, -1, 0, 15);
      stroke(-12, 16, 12, 16);
      glint(-13, 8, 5);
    case Insignia.ticket:
      c.rotate(-.32);
      final ticket = Path()
        ..fillType = PathFillType.evenOdd
        ..addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(-21, -13, 21, 13),
            const Radius.circular(3),
          ),
        );
      c.drawPath(ticket, ink);
      for (final x in [-21.0, 21.0]) {
        dot(x, 0, 4, cut);
      }
      for (var y = -10.0; y < 12; y += 5) {
        dot(9, y, 1, cut);
      }
      polygon([-9, -8, 3, 0, -9, 8], cut);
    case Insignia.star:
      c.drawPath(_star(5, 22, 11), ink);
      polygon([0, -22, 0, 1, 10, -4], accent);
      glint(15, -16, 5);
    case Insignia.fox:
      polygon([-21, -21, -6, -11, 6, -11, 21, -21, 17, 7, 0, 21, -17, 7]);
      polygon([
        -15,
        -11,
        -3,
        2,
        0,
        9,
        3,
        2,
        15,
        -11,
        9,
        8,
        0,
        14,
        -9,
        8,
      ], accent);
      for (final s in [-1.0, 1.0]) {
        polygon([15 * s, 0, 6 * s, 4, 4 * s, 8, 12 * s, 6], cut);
      }
      polygon([-4, 11, 4, 11, 0, 15], cut);
    case Insignia.blossom:
      for (var i = 0; i < 5; i++) {
        c.drawPath(
          Path()
            ..moveTo(0, 0)
            ..quadraticBezierTo(-14, -12, -4, -22)
            ..lineTo(0, -18)
            ..lineTo(4, -22)
            ..quadraticBezierTo(14, -12, 0, 0),
          ink,
        );
        c.rotate(2 * math.pi / 5);
      }
      dot(0, 0, 6, cut);
      dot(0, 0, 3, accent);
    case Insignia.crown:
      polygon([-21, -11, -10, -3, 0, -17, 10, -3, 21, -11, 16, 10, -16, 10]);
      stroke(-15, 15, 15, 15);
      for (final x in [-20.0, 0.0, 20.0]) {
        dot(x, x == 0 ? -18 : -12, 3, accent);
      }
      polygon([0, -6, 4, 1, 0, 7, -4, 1], cut);
    case Insignia.dawn:
      c.drawArc(
        const Rect.fromLTRB(-13, -10, 13, 16),
        math.pi,
        math.pi,
        true,
        ink,
      );
      stroke(-20, 6, 20, 6);
      stroke(-12, 12, 12, 12);
      stroke(-5, 18, 5, 18);
      for (var i = 0; i < 5; i++) {
        final a = (i + 1) * math.pi / 6;
        stroke(
          17 * math.cos(a),
          2 - 17 * math.sin(a),
          22 * math.cos(a),
          2 - 22 * math.sin(a),
        );
      }
    case Insignia.moon:
      c.drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addOval(const Rect.fromLTRB(-20, -20, 20, 20)),
          Path()..addOval(const Rect.fromLTRB(-6, -24, 26, 8)),
        ),
        ink,
      );
      glint(9, -8, 10);
      glint(17, -17, 4);
    case Insignia.compass:
      ring(18);
      c.rotate(.55);
      polygon([0, -25, -7, 0, 0, 25, 7, 0]);
      polygon([0, -25, 0, 25, 7, 0], accent);
      dot(0, 0, 3, cut);
    case Insignia.summit:
      dot(11, -11, 8, accent);
      polygon([-24, 14, -6, -17, 4, 0, 10, -6, 23, 14]);
      polygon([-16, 10, -6, -6, 0, 5, -6, 2], cut);
    case Insignia.planet:
      c.rotate(-.43);
      dot(0, 0, 15);
      const oval = Rect.fromLTRB(-24, -6, 24, 6);
      c.drawArc(oval, 0, math.pi, false, _pen(_night, 6));
      c.drawArc(oval, -.95, 5.04, false, _pen(tint, 3));
      glint(22, -10, 5);
    case Insignia.cloud:
      dot(-12, 3, 9);
      dot(0, -3, 13);
      dot(12, 4, 8);
      stroke(-10, 10, 12, 10);
      stroke(-7, 17, 4, 17);
      glint(16, -13, 6);
    case Insignia.lantern:
      stroke(-8, -17, 8, -17);
      stroke(-8, 14, 8, 14);
      stroke(0, 14, 0, 21);
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(-15, -13, 15, 10),
          const Radius.circular(9),
        ),
        ink,
      );
      c.drawPath(_star(4, 10, 3).shift(const Offset(0, -1)), cut);
    case Insignia.twin:
      for (final s in [-1.0, 1.0]) {
        c.drawPath(_star(4, 14, 5).shift(Offset(10 * s, 6 * s)), ink);
      }
      glint(14, -14, 5);
      glint(-14, 14, 5);
    case Insignia.kite:
      polygon([-22, -15, 23, -15, -5, 11, -5, 21, -11, 7], ink);
      polygon([-11, 7, 23, -15, -5, 11, -5, 21], accent);
      polygon([-20, -14, 9, -12, -12, 1], cut);
    case Insignia.cup:
      c.drawCircle(const Offset(13, 2), 7, line);
      c.drawPath(
        Path()
          ..moveTo(-17, -5)
          ..lineTo(14, -5)
          ..quadraticBezierTo(14, 13, 0, 13)
          ..quadraticBezierTo(-17, 13, -17, -5),
        ink,
      );
      stroke(-14, 17, 14, 17);
      stroke(-7, -11, -4, -17);
      stroke(2, -11, 5, -17);
    case Insignia.wave:
      c.drawPath(
        Path()
          ..moveTo(-23, 11)
          ..cubicTo(-4, 11, -12, -23, 13, -14)
          ..lineTo(19, -6)
          ..quadraticBezierTo(1, -13, 7, 4)
          ..quadraticBezierTo(10, 14, 23, 7)
          ..quadraticBezierTo(3, 25, -23, 11),
        ink,
      );
      dot(16, 1, 3, accent);
      dot(-14, -6, 2, accent);
    case Insignia.reel:
      dot(-2, -1, 18);
      stroke(-2, 16, 20, 16);
      for (var i = 0; i < 5; i++) {
        final a = i * math.pi * .4;
        dot(-2 + 10 * math.sin(a), -1 - 10 * math.cos(a), 4.2, cut);
      }
      dot(-2, -1, 2, cut);
    case Insignia.diamond:
      polygon([-22, -5, -12, -17, 12, -17, 22, -5, 0, 20]);
      polygon([-17, -5, 17, -5, 0, 14], accent);
      polygon([-7, -5, 7, -5, 0, 14], cut);
      polygon([0, -16, 7, -8, -7, -8], accent);
    case Insignia.comet:
      c.drawPath(_star(5, 15, 7).shift(const Offset(-7, 6)), ink);
      stroke(-6, -13, 0, -19);
      stroke(4, -7, 17, -20);
      stroke(11, -1, 20, -10);
  }
  c.restore();
}

/// Medal face, heraldic shield or winged trophy. Coordinates are shared by
/// the collection, the profile widget and the exported raster cover.
void drawPrize(
  Canvas c,
  Offset center,
  double diameter,
  Prize p, {
  bool locked = false,
}) {
  final tint = locked ? const Color(0xff8591ab) : Color(p.tint);
  final light = locked ? const Color(0xffacbdd0) : _ivory;
  final shadow = Color.lerp(tint, _night, .65)!;
  final metal = Paint()
    ..shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [light, tint, shadow, tint, light, tint],
      stops: const [0, .24, .47, .69, .75, 1],
    ).createShader(const Rect.fromLTRB(-45, -50, 45, 50));
  c.save();
  c.translate(center.dx, center.dy);
  c.scale(diameter / 128);
  if (p.kind == PrizeKind.medal) {
    c.translate(0, -8);
    for (final s in [-1.0, 1.0]) {
      c.drawPath(
        _poly([0, 26, 28 * s, 17, 38 * s, 60, 20 * s, 54, 9 * s, 68]),
        _fill(shadow),
      );
      c.drawPath(
        _poly([7 * s, 32, 20 * s, 22, 28 * s, 56, 20 * s, 54, 14 * s, 61]),
        _fill(tint),
      );
    }
  } else if (p.kind == PrizeKind.trophy) {
    for (final s in [-1.0, 1.0]) {
      for (var j = 0.0; j < 3; j++) {
        final x = 64 - j * 5, y = -35 + j * 17;
        c.drawPath(
          _poly([
            s * 31,
            y + 14,
            x * s,
            y,
            (x - 9) * s,
            y + 16,
            s * 28,
            y + 31,
          ]),
          metal,
        );
      }
    }
    c.drawPath(
      _poly([
        -12,
        31,
        12,
        31,
        17,
        48,
        29,
        50,
        31,
        57,
        -31,
        57,
        -29,
        50,
        -17,
        48,
      ]),
      metal,
    );
    c.translate(0, -6);
  }
  final shape = switch (p.kind) {
    PrizeKind.medal => Path()..addOval(const Rect.fromLTRB(-45, -45, 45, 45)),
    PrizeKind.emblem => _poly([
      0,
      -55,
      46,
      -32,
      41,
      17,
      27,
      37,
      0,
      55,
      -27,
      37,
      -41,
      17,
      -46,
      -32,
    ]),
    PrizeKind.trophy => _star(12, 48, 41),
  };
  c.drawPath(shape.shift(const Offset(0, 4)), _pen(_night, 5));
  c.drawPath(shape, metal);
  c.save();
  c.scale(.88);
  c.drawPath(shape, _fill(shadow));
  c.drawPath(shape, _pen(light, 1.4));
  c.restore();
  c.drawCircle(
    Offset.zero,
    34,
    Paint()
      ..shader = RadialGradient(
        center: const Alignment(-.3, -.7),
        radius: .95,
        colors: [shadow, _night],
      ).createShader(const Rect.fromLTRB(-34, -34, 34, 34)),
  );
  c.drawCircle(Offset.zero, 34, _pen(tint, 2));
  for (var n = 0; n < 24; n++) {
    final a = n * math.pi / 12;
    c.drawCircle(
      Offset(30 * math.sin(a), 30 * math.cos(a)),
      n % 6 == 0 ? 1.6 : .8,
      _fill(tint),
    );
  }
  _symbol(c, p.symbol, light, tint);
  if (!locked) {
    c.drawPath(
      _star(4, 10, 2.6).shift(const Offset(-32, -29)),
      _fill(Colors.white),
    );
    c.drawPath(_star(4, 6, 1.6).shift(const Offset(34, 22)), _fill(light));
  }
  c.restore();
}

class PrizeFace extends CustomPainter {
  const PrizeFace(this.prize, {this.locked = false});
  final Prize prize;
  final bool locked;
  @override
  void paint(Canvas canvas, Size size) => drawPrize(
    canvas,
    size.center(Offset.zero),
    size.shortestSide,
    prize,
    locked: locked,
  );
  @override
  bool shouldRepaint(PrizeFace old) =>
      prize != old.prize || locked != old.locked;
}

class TrophyPanorama extends CustomPainter {
  TrophyPanorama(this.sky, Iterable<Prize> selected)
    : pieces = List.unmodifiable(selected.take(3));
  final Scenery sky;
  final List<Prize> pieces;
  static const pixels = Size(864, 288);

  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.clipRect(Offset.zero & size);
    c.scale(size.width / 864, size.height / 288);
    final tint = Color(sky.tint);
    final depth = Color.lerp(_night, tint, .19)!;
    final haze = Color.lerp(tint, _ivory, .25)!;
    c.drawRect(
      Offset.zero & pixels,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_night, depth, tint, haze],
          stops: const [0, .4, .82, 1],
        ).createShader(Offset.zero & pixels),
    );
    final random = math.Random(71);
    final sparkles = _fill(_ivory.withValues(alpha: .72));
    for (var n = 0; n < 95; n++) {
      final dot = Offset(random.nextDouble() * 864, random.nextDouble() * 190);
      if (n % 10 == 0) {
        c.drawPath(_star(4, 5, 1.2).shift(dot), sparkles);
      } else {
        c.drawCircle(dot, .4 + random.nextDouble() * 1.3, sparkles);
      }
    }
    c.drawCircle(const Offset(709, 96), 49, _fill(haze));
    if (sky == Scenery.cosmos || sky == Scenery.tide) {
      c.drawCircle(const Offset(693, 83), 46, _fill(depth));
    }
    if (sky == Scenery.cosmos) {
      for (var i = 0; i < 3; i++) {
        final p = Offset(65.0 + i * 94, 94.0 - i * 19);
        c.drawLine(p, p + const Offset(105, -48), _pen(haze, 1.7));
        c.drawPath(_star(4, 8, 2).shift(p), _fill(_ivory));
      }
    }
    // Distant ridges with a cut-out valley behind the display.
    c.drawPath(
      _poly([
        0,
        104,
        65,
        161,
        189,
        99,
        354,
        195,
        471,
        188,
        584,
        209,
        734,
        134,
        780,
        163,
        864,
        111,
        864,
        288,
        0,
        288,
      ]),
      _fill(Color.lerp(depth, tint, .34)!),
    );
    c.drawPath(
      _poly([
        0,
        159,
        104,
        120,
        264,
        208,
        375,
        234,
        574,
        196,
        670,
        209,
        797,
        118,
        864,
        143,
        864,
        288,
        0,
        288,
      ]),
      _fill(depth),
    );
    if (sky == Scenery.ridge) {
      c.drawPath(
        _poly([48, 141, 104, 120, 171, 157, 112, 141, 96, 150, 90, 137]),
        _fill(haze),
      );
      c.drawPath(
        _poly([730, 166, 797, 118, 864, 143, 817, 142, 807, 152, 789, 138]),
        _fill(haze),
      );
      for (var i = 0; i < 32; i++) {
        final x = i * 28.0,
            h = (x - 432).abs() * .28 + random.nextDouble() * 39;
        c.drawPath(
          _poly([x - 22, 278, x, 266 - h, x + 22, 278]),
          _fill(_night),
        );
      }
    } else {
      c.drawRect(
        const Rect.fromLTRB(0, 216, 864, 288),
        _fill(Color.lerp(depth, _night, .5)!),
      );
      for (var i = 0; i < 90; i++) {
        final x = random.nextDouble() * 864, y = 218 + random.nextDouble() * 70;
        c.drawLine(
          Offset(x, y),
          Offset(x + random.nextDouble() * 38, y),
          _pen(tint.withValues(alpha: .32), 1.6),
        );
      }
    }
    if (sky == Scenery.bloom) {
      for (final s in [false, true]) {
        c.save();
        if (s) {
          c.translate(864, 0);
          c.scale(-1, 1);
        }
        c.drawPath(
          Path()
            ..moveTo(-4, 4)
            ..quadraticBezierTo(40, 75, 160, 48),
          _pen(_night, 10),
        );
        for (var j = 0; j < 79; j++) {
          final x = random.nextDouble() * 166;
          c.drawCircle(
            Offset(
              x,
              45 + math.sin(x * .02) * 10 + random.nextDouble() * 56 - 28,
            ),
            3 + random.nextDouble() * 9,
            _fill([tint, haze, depth][j % 3]),
          );
        }
        for (var i = 0; i < 25; i++) {
          c.drawOval(
            Rect.fromCenter(
              center: Offset(
                random.nextDouble() * 200,
                90 + random.nextDouble() * 160,
              ),
              width: 8,
              height: 4,
            ),
            _fill(haze),
          );
        }
        c.restore();
      }
    }
    if (sky == Scenery.sunset || sky == Scenery.tide) {
      final ink = _fill(_night);
      c.drawPath(
        _poly([48, 98, 107, 108, 178, 98, 166, 113, 106, 122, 60, 113]),
        ink,
      );
      for (final x in [74.0, 140.0]) {
        c.drawRect(Rect.fromLTWH(x, 110, 11, 109), ink);
      }
      c.drawRect(const Rect.fromLTRB(54, 130, 171, 138), ink);
      c.drawRect(const Rect.fromLTRB(106, 117, 117, 132), ink);
    }
    c.drawPath(
      _poly([
        0,
        205,
        58,
        217,
        119,
        209,
        196,
        253,
        333,
        283,
        532,
        271,
        679,
        253,
        756,
        222,
        816,
        228,
        864,
        182,
        864,
        288,
        0,
        288,
      ]),
      _fill(_night),
    );
    for (final r in [105.0, 112.0]) {
      c.drawCircle(
        const Offset(432, 134),
        r,
        _pen(haze.withValues(alpha: .44), 1),
      );
    }
    for (final x in [208.0, 656.0]) {
      c.drawPath(_star(4, 9, 2.5).shift(Offset(x, 125)), _fill(_ivory));
    }
    if (pieces.length >= 2) {
      drawPrize(c, const Offset(572, 122), 134, pieces[1]);
    }
    if (pieces.length >= 3) {
      drawPrize(c, const Offset(292, 122), 134, pieces[2]);
    }
    if (pieces.isNotEmpty) {
      drawPrize(c, const Offset(432, 134), 202, pieces.first);
    }
    c.restore();
  }

  /// Reuse the existing, explicitly saved 864 × 288 community cover contract.
  Future<Uint8List> png() async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder), pixels);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(864, 288);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null || bytes.lengthInBytes > 960000) {
          throw const FormatException('cover');
        }
        return bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        );
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  @override
  bool shouldRepaint(TrophyPanorama old) =>
      old.sky != sky || !listEquals(old.pieces, pieces);
}
