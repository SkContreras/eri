import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:path_drawing/path_drawing.dart' show parseSvgPathData;

part 'insignia.dart';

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

// Pin coordinates use a 128-unit artboard centered on the attachment point.
// All motifs share an 80-unit drawing grid. No bitmap or font is required.
void drawPrize(
  Canvas c,
  Offset center,
  double diameter,
  Prize p, {
  bool locked = false,
}) {
  if (diameter <= 0) return;
  c.save();
  c.translate(center.dx, center.dy);
  c.scale(diameter / 128);
  final legendary = p == Prize.legend;
  final tint = locked
      ? const Color(0xff8194ae)
      : legendary
      ? const Color(0xff2de3b5)
      : Color(p.tint);
  final metal = locked
      ? const [
          Color(0xff62728c),
          Color(0xff9cb1ca),
          Color(0xff44506a),
          Color(0xff8091ab),
        ]
      : p.kind == PrizeKind.emblem
      ? [tint, Colors.white, Color.lerp(_night, tint, .65)!, tint]
      : const [
          Color(0xfff39c47),
          Color(0xfffffcd4),
          Color(0xffc3722e),
          Color(0xffffe897),
        ];
  final brass = _fill(tint)
    ..shader = ui.Gradient.linear(
      const Offset(-28, -54),
      const Offset(24, 54),
      metal,
      [0, .28, .69, 1],
    );
  final deep = Color.lerp(_night, tint, .38)!;
  final shine = locked ? metal[1] : _ivory;
  void mount(Path shape, Paint color, [double edge = 4]) {
    c.drawPath(
      shape.shift(const Offset(0, 3)),
      _pen(const Color(0xff080e25), edge + 2),
    );
    c.drawPath(shape, _pen(_night, edge));
    c.drawPath(shape, color);
  }

  final medal = p.kind == PrizeKind.medal;
  final trophy = p.kind == PrizeKind.trophy;
  if (medal) {
    for (final s in [-1.0, 1.0]) {
      mount(
        _poly([5 * s, 25, 29 * s, 20, 43 * s, 55, 26 * s, 51, 16 * s, 62]),
        _fill(deep),
      );
      c.drawPath(
        _poly([10 * s, 31, 23 * s, 26, 34 * s, 53, 26 * s, 51, 20 * s, 58]),
        _fill(tint),
      );
      c.drawLine(Offset(22 * s, 36), Offset(28 * s, 50), _pen(shine, 2));
    }
  }
  if (trophy) {
    for (final s in [-1.0, 1.0]) {
      c.save();
      c.scale(s, 1);
      if (legendary) {
        mount(
          _path('M21 -31 L42 -54 L42 -34 L57 -32 L55 18 L36 37 L36 19Z'),
          _fill(deep),
        );
        c.drawPath(
          _path('M31 -32 L40 -47 L38 -30Z M41 13 L52 11 L39 29Z'),
          _fill(tint),
        );
      }
      mount(
        _path(
          'M32 -30 Q49 -32 61 -44 Q60 -23 51 -17 L59 -20 Q56 -5 48 0 L55 -1 Q50 15 31 21Z',
        ),
        brass,
      );
      c.drawPath(
        _path(
          'M39 -20 L56 -33 L40 -13 M41 -4 L52 -12 L40 1 M38 9 L48 5 L38 15',
        ),
        _fill(deep),
      );
      c.restore();
    }
    mount(
      _path('M-16 31 H16 L18 46 L30 50 L34 59 H-34 L-30 50 L-18 46Z'),
      brass,
    );
    c.drawPath(_poly([-27, 51, 27, 51, 29, 56, -29, 56]), _fill(deep));
    c.drawLine(
      const Offset(-12, 53.5),
      const Offset(12, 53.5),
      _pen(shine, 1.8),
    );
  }
  c.translate(0, medal || trophy ? -8 : -2);
  final edge = switch (p.kind) {
    PrizeKind.medal =>
      Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 49)),
    PrizeKind.emblem => _path(
      'M0 -55 L45 -35 L45 10 Q41 37 0 57 Q-41 37 -45 10 L-45 -35Z',
    ),
    PrizeKind.trophy => legendary ? _star(8, 55, 44) : _star(12, 53, 46),
  };
  mount(edge, brass);
  c.save();
  c.scale(.928);
  c.drawPath(edge, _fill(deep));
  c.drawPath(edge, _pen(shine, 1.6));
  c.scale(.938);
  c.drawPath(
    edge,
    _fill(tint)
      ..shader = ui.Gradient.radial(
        const Offset(-12, -25),
        70,
        [
          Color.lerp(_night, tint, .58)!,
          _night,
          Color.lerp(_night, tint, .26)!,
        ],
        [0, .74, 1],
      ),
  );
  c.drawPath(edge, _pen(trophy ? shine : tint, 1.7));
  c.restore();
  if (legendary) {
    c.save();
    for (var i = 0; i < 8; i++) {
      c.drawPath(_star(4, 6, 3).shift(const Offset(0, -42)), _fill(shine));
      c.drawCircle(const Offset(0, -42), 2.2, _fill(tint));
      c.rotate(math.pi / 4);
    }
    c.restore();
  } else if (medal || trophy) {
    c.save();
    for (var i = 0; i < 24; i++) {
      c.drawCircle(
        const Offset(0, -38.8),
        i.isEven ? 1.25 : .75,
        _fill(shine.withValues(alpha: .74)),
      );
      c.rotate(math.pi / 12);
    }
    c.restore();
  } else {
    c.drawPath(_poly([0, -50, 8, -44, 0, -39, -8, -44]), _fill(shine));
    c.drawPath(_poly([0, 50, 7, 43, 0, 39, -7, 43]), _fill(tint));
  }
  c.save();
  c.translate(-40, -40);
  _Enamel(c, locked).draw(p.symbol);
  c.restore();
  if (!locked) {
    c.drawPath(
      _star(4, 9, 2.8).shift(const Offset(-34, -31)),
      _fill(Colors.white),
    );
    c.drawPath(_star(4, 6, 1.8).shift(const Offset(33, 25)), _fill(_ivory));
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
