import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/views/achievements/prize_art.dart';

import 'profile_art.dart';

enum BannerTone {
  original(null),
  cinema(
    ColorFilter.matrix([
      1.15,
      .03,
      .01,
      0,
      -22,
      .03,
      1.10,
      .02,
      0,
      -15,
      -.04,
      .02,
      .93,
      0,
      11,
      0,
      0,
      0,
      1,
      0,
    ]),
  ),
  dusk(
    ColorFilter.matrix([
      1.02,
      .13,
      .15,
      0,
      5,
      .08,
      .80,
      .05,
      0,
      -12,
      .08,
      .18,
      .76,
      0,
      23,
      0,
      0,
      0,
      1,
      0,
    ]),
  ),
  manga(
    ColorFilter.matrix([
      .32,
      .94,
      .12,
      0,
      -46,
      .32,
      .94,
      .12,
      0,
      -46,
      .32,
      .94,
      .12,
      0,
      -46,
      0,
      0,
      0,
      1,
      0,
    ]),
  );

  const BannerTone(this.filter);
  final ColorFilter? filter;
}

/// Immutable crop in normalized coordinates. Editing a crop never allocates
/// another frame. The editor owns and disposes the underlying image.
class BannerPanel {
  const BannerPanel(
    this.image,
    this.label, {
    this.source,
    this.zoom = 1,
    this.position = const Offset(.5, .5),
    this.poster = false,
  });

  final ui.Image image;
  final String label;
  final String? source;
  final double zoom;
  final Offset position;
  final bool poster;

  bool get portrait => image.width < image.height;

  BannerPanel adjust({double? zoom, Offset? position, bool? poster}) {
    final focus = position ?? this.position;
    return BannerPanel(
      image,
      label,
      source: source,
      zoom: (zoom ?? this.zoom).clamp(1.0, 2.5),
      position: Offset(focus.dx.clamp(0.0, 1.0), focus.dy.clamp(0.0, 1.0)),
      poster: poster ?? this.poster,
    );
  }

  BannerPanel reset() =>
      adjust(zoom: 1, position: Offset(.5, portrait ? .14 : .5));

  Size _fill(Size area) {
    final sourceSize = Size(image.width.toDouble(), image.height.toDouble());
    final fill = applyBoxFit(BoxFit.cover, sourceSize, area);
    return sourceSize * (zoom * fill.destination.width / fill.source.width);
  }

  BannerPanel drag(Offset delta, Size area) {
    final size = _fill(area);
    double shift(double amount, double extra) =>
        extra < .01 ? 0 : amount / extra;
    return adjust(
      position:
          position -
          Offset(
            shift(delta.dx, size.width - area.width),
            shift(delta.dy, size.height - area.height),
          ),
    );
  }

  void paint(Canvas canvas, Rect area, BannerTone tone) {
    final size = _fill(area.size);
    final origin =
        area.topLeft -
        Offset(
          position.dx * (size.width - area.width),
          position.dy * (size.height - area.height),
        );
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..colorFilter = tone.filter;
    if (poster) {
      paint.imageFilter = ui.ImageFilter.blur(
        sigmaX: 9,
        sigmaY: 9,
        tileMode: TileMode.clamp,
      );
    }
    canvas.drawImageRect(image, src, origin & size, paint);
    if (!poster) return;

    // A portrait without a panoramic backdrop can keep its full composition.
    canvas.drawRect(area, Paint()..color = const Color(0x55090717));
    final bounds = Rect.fromCenter(
      center: area.center,
      width: area.width * .86,
      height: area.height * .78,
    );
    final fitted = applyBoxFit(BoxFit.contain, src.size, bounds.size);
    final dst = Alignment.center.inscribe(fitted.destination, bounds);
    final frame = RRect.fromRectAndRadius(dst, const Radius.circular(6));
    canvas.drawShadow(Path()..addRRect(frame), Colors.black, 10, false);
    canvas.save();
    canvas.clipRRect(frame);
    canvas.drawImageRect(image, src, dst, paint..imageFilter = null);
    canvas.restore();
    canvas.drawRRect(
      frame,
      Paint()
        ..color = const Color(0x99ffffff)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }
}

/// Both the live canvas and the encoded PNG use this exact 3:1 composition.
class ProfileBannerPainter extends CustomPainter {
  const ProfileBannerPainter(
    this.panels,
    this.tone, {
    this.prizes = const [],
    this.prizePosition = const Offset(169, 144),
  }) : assert(panels.length <= 3);

  final List<BannerPanel> panels;
  final BannerTone tone;
  final List<Prize> prizes;
  final Offset prizePosition;

  Rect get prizeBounds {
    final width = 56.0 * prizes.length.clamp(0, 3);
    return Rect.fromCenter(
      center: Offset(
        prizePosition.dx.clamp(
          width / 2 + 6,
          profileCoverSize.width - width / 2 - 6,
        ),
        prizePosition.dy.clamp(34, profileCoverSize.height - 34),
      ),
      width: width,
      height: 56,
    );
  }

  static const _slant = 23.0;

  static Rect bounds(int index, int count) {
    final width = profileCoverSize.width / count;
    return Rect.fromLTRB(
      index == 0 ? 0 : width * index - _slant,
      0,
      index == count - 1
          ? profileCoverSize.width
          : width * (index + 1) + _slant,
      profileCoverSize.height,
    );
  }

  static int hit(Offset point, int count) {
    final skew = (point.dy / profileCoverSize.height * 2 - 1) * _slant;
    return ((point.dx + skew) * count / profileCoverSize.width).floor().clamp(
      0,
      count - 1,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(
      size.width / profileCoverSize.width,
      size.height / profileCoverSize.height,
    );
    final area = Offset.zero & profileCoverSize;
    canvas.clipRect(area);
    canvas.drawRect(area, Paint()..color = const Color(0xff141320));
    for (var i = 0; i < panels.length; i++) {
      final rect = bounds(i, panels.length);
      final left = i == 0 ? 0.0 : _slant * 2;
      final right = i == panels.length - 1 ? 0.0 : _slant * 2;
      final clip = Path()
        ..moveTo(rect.left + left, 0)
        ..lineTo(rect.right, 0)
        ..lineTo(rect.right - right, rect.bottom)
        ..lineTo(rect.left, rect.bottom)
        ..close();
      canvas.save();
      canvas.clipPath(clip);
      panels[i].paint(canvas, rect, tone);
      canvas.restore();
      if (i > 0) {
        canvas.drawLine(
          rect.topLeft + Offset(left, 0),
          rect.bottomLeft,
          Paint()
            ..color = const Color(0xd9ffffff)
            ..strokeWidth = 3,
        );
      }
    }
    // Paint only the chosen decorations, never the underlying progress data.
    final strip = prizeBounds;
    for (var i = 0; i < prizes.length && i < 3; i++) {
      final center = Offset(strip.left + 28 + i * 56, strip.center.dy);
      canvas.drawCircle(
        center,
        26,
        Paint()
          ..color = const Color(0xbb171424)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
      drawPrize(canvas, center, 54, prizes[i]);
    }
    canvas.restore();
  }

  Future<Uint8List> encode() =>
      renderProfilePicture(profileCoverSize, profileCoverLimit, paint);

  @override
  bool shouldRepaint(ProfileBannerPainter oldDelegate) =>
      panels != oldDelegate.panels ||
      tone != oldDelegate.tone ||
      prizes != oldDelegate.prizes ||
      prizePosition != oldDelegate.prizePosition;
}
