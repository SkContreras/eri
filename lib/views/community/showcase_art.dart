import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/views/achievements/prize_art.dart';

extension ShowcaseLabels on ShowcaseKind {
  String label(bool es) => switch (this) {
    ShowcaseKind.achievement => es ? 'Logros' : 'Achievements',
    ShowcaseKind.medal => es ? 'Medallas' : 'Medals',
    ShowcaseKind.banner => es ? 'Estandartes' : 'Banners',
    ShowcaseKind.frame => es ? 'Marcos' : 'Frames',
    ShowcaseKind.decoration => es ? 'Decoraciones' : 'Decorations',
    ShowcaseKind.title => es ? 'Títulos' : 'Titles',
  };
}

extension ShowcaseTone on ShowcaseRarity {
  String label(bool es) => switch (this) {
    ShowcaseRarity.common => es ? 'Común' : 'Common',
    ShowcaseRarity.rare => es ? 'Raro' : 'Rare',
    ShowcaseRarity.epic => es ? 'Épico' : 'Epic',
    ShowcaseRarity.legendary => es ? 'Legendario' : 'Legendary',
    ShowcaseRarity.special => es ? 'Especial' : 'Special',
  };

  Color get color => switch (this) {
    ShowcaseRarity.common => const Color(0xff69ebce),
    ShowcaseRarity.rare => const Color(0xff77caff),
    ShowcaseRarity.epic => const Color(0xffc39aff),
    ShowcaseRarity.legendary => const Color(0xffffc567),
    ShowcaseRarity.special => const Color(0xffff8ead),
  };
}

extension ShowcasePiece on ShowcaseItem {
  Color get tint => prize == null ? rarity.color : Color(prize!.tint);
  String caption(bool es) => switch (prize?.kind) {
    PrizeKind.emblem => es ? 'Emblema' : 'Emblem',
    PrizeKind.trophy => es ? 'Trofeo' : 'Trophy',
    PrizeKind.medal => es ? 'Medalla' : 'Medal',
    null => rarity.label(es),
  };
}

/// The same slot renders the final transparent art and a built-in fallback.
/// Artwork is never tinted, cut into a circle or stretched out of proportion.
class ShowcaseArt extends StatelessWidget {
  const ShowcaseArt(
    this.item, {
    super.key,
    this.size = 72,
    this.overlay = false,
  });
  final ShowcaseItem item;
  final double size;
  final bool overlay;

  IconData get _glyph => switch (item.glyph) {
    'moon' => Icons.nightlight_round,
    'fire' => Icons.local_fire_department_rounded,
    'music' => Icons.music_note_rounded,
    'star' => Icons.star_rounded,
    'spark' => Icons.auto_awesome_rounded,
    'bolt' => Icons.bolt_rounded,
    'flower' => Icons.local_florist_rounded,
    'heart' => Icons.favorite_rounded,
    'rocket' => Icons.rocket_launch_rounded,
    _ => switch (item.kind) {
      ShowcaseKind.banner => Icons.auto_awesome_rounded,
      ShowcaseKind.achievement => Icons.emoji_events_rounded,
      ShowcaseKind.title => Icons.diamond_outlined,
      _ => Icons.star_rounded,
    },
  };

  @override
  Widget build(BuildContext context) {
    final tone = item.tint;
    final banner = item.kind == ShowcaseKind.banner;
    final frame = item.kind == ShowcaseKind.frame;
    final decoration = item.kind == ShowcaseKind.decoration;
    final title = item.kind == ShowcaseKind.title;
    final icon = item.icon;
    final fallback = CustomPaint(
      painter: _Mount(item.kind, tone),
      child: decoration || frame
          ? null
          : Align(
              alignment: Alignment(
                0,
                banner
                    ? -.08
                    : item.kind == ShowcaseKind.medal
                    ? -.16
                    : 0,
              ),
              child: Icon(
                _glyph,
                color: Color.lerp(tone, Colors.white, .38),
                size:
                    size *
                    (title
                        ? .88
                        : banner
                        ? .29
                        : .38),
                shadows: const [
                  Shadow(
                    blurRadius: 4,
                    color: Color(0x8c000000),
                    offset: Offset(0, 2),
                  ),
                ],
              ),
            ),
    );
    final art = item.prize != null
        ? CustomPaint(painter: PrizeFace(item.prize!))
        : icon == null
        ? fallback
        : Image.asset(
            '${ShowcaseItem.assetDirectory}$icon',
            fit: BoxFit.contain,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => fallback,
          );
    return ExcludeSemantics(
      child: overlay
          ? art
          : SizedBox.square(
              dimension: size,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      tone.withValues(alpha: .29),
                      tone.withValues(alpha: 0),
                    ],
                  ),
                ),
                child: art,
              ),
            ),
    );
  }
}

/// A generic display mount while the collection has no icon files. The
/// geometry stays static. No particle ticker or per-icon image filters.
class _Mount extends CustomPainter {
  const _Mount(this.kind, this.color);
  final ShowcaseKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || kind == ShowcaseKind.title) return;
    final w = size.width, h = size.height;
    final light = Color.lerp(color, Colors.white, .66)!;
    final dark = Color.lerp(color, const Color(0xff110d23), .8)!;
    final deep = Color.lerp(color, const Color(0xff0d0a1e), .55)!;
    void diamond(Offset p, double r) {
      final path = Path()
        ..moveTo(p.dx, p.dy - r)
        ..lineTo(p.dx + .24 * r, p.dy - .22 * r)
        ..lineTo(p.dx + .74 * r, p.dy)
        ..lineTo(p.dx + .24 * r, p.dy + .22 * r)
        ..lineTo(p.dx, p.dy + r)
        ..lineTo(p.dx - .24 * r, p.dy + .22 * r)
        ..lineTo(p.dx - .74 * r, p.dy)
        ..lineTo(p.dx - .24 * r, p.dy - .22 * r)
        ..close();
      canvas.drawPath(path, Paint()..color = light);
    }

    if (kind == ShowcaseKind.decoration) {
      final unit = math.min(w, h);
      for (final (x, y, scale) in const [
        (.065, .45, .046),
        (.18, .34, .016),
        (.13, .55, .026),
        (.31, .45, .027),
        (.49, .19, .033),
        (.54, .28, .014),
        (.79, .70, .033),
        (.91, .56, .047),
        (.94, .45, .018),
      ]) {
        diamond(Offset(x * w, y * h), scale * unit);
      }
      return;
    }

    final side = math.min(w, h);
    canvas.translate(w / 2, h / 2);
    canvas.scale(side / 100);
    const box = Rect.fromLTWH(-46, -46, 92, 92);
    Paint gradient(List<Color> colors, [Rect bounds = box]) => Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors,
      ).createShader(bounds);
    final metal = gradient([light, color, deep, light, color, deep]);
    final face = gradient([deep, dark, deep]);
    final edge = Paint()
      ..color = light
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    if (kind == ShowcaseKind.frame) {
      canvas.drawCircle(
        Offset.zero,
        45,
        metal
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5,
      );
      canvas.drawCircle(Offset.zero, 48, edge..strokeWidth = .65);
      for (final angle in [-.7, -.4, math.pi - .7, math.pi - .4]) {
        diamond(Offset.fromDirection(angle, 46), angle.abs() == .4 ? 2.6 : 4.5);
      }
      return;
    }
    if (kind == ShowcaseKind.banner) {
      // The top edge of the pennant attaches to the upper rim of the cover.
      final halfHeight = (h / side) * 50;
      final halfWidth = math.min(halfHeight * .62, 48.0);
      Path pennant(double inset) {
        final x = halfWidth - inset;
        final y = halfHeight - inset;
        return Path()
          ..moveTo(-x, -halfHeight)
          ..lineTo(x, -halfHeight)
          ..lineTo(x, y - 21)
          ..lineTo(0, y - 1)
          ..lineTo(-x, y - 21)
          ..close();
      }

      canvas.drawShadow(pennant(0), Colors.black, 6, true);
      canvas.drawPath(pennant(0), metal);
      canvas.drawPath(pennant(2), gradient([dark, deep, dark]));
      canvas.drawPath(
        pennant(6),
        edge
          ..strokeWidth = .8
          ..color = color,
      );
      diamond(Offset(0, halfHeight - 21), 5);
      diamond(Offset(0, -halfHeight * .66), 4);
      return;
    }
    if (kind == ShowcaseKind.medal) {
      for (final sign in [-1, 1]) {
        canvas.save();
        canvas.scale(sign.toDouble(), 1);
        final ribbon = Path()
          ..moveTo(3, 17)
          ..lineTo(23, 11)
          ..lineTo(35, 43)
          ..lineTo(21, 39)
          ..lineTo(13, 49)
          ..close();
        canvas.drawPath(ribbon, gradient([dark, deep, color]));
        canvas.drawPath(
          ribbon,
          edge
            ..strokeWidth = 1
            ..color = color,
        );
        canvas.restore();
      }
      canvas.translate(0, -6);
      canvas.drawCircle(Offset.zero, 35, metal);
      canvas.drawCircle(Offset.zero, 30, face);
      canvas.drawCircle(Offset.zero, 27, edge..color = color);
      for (var i = 0; i < 24; i++) {
        canvas.drawCircle(
          Offset.fromDirection(i * math.pi / 12, 32.5),
          .92,
          Paint()..color = light,
        );
      }
    } else {
      Path crest(double radius) => Path()
        ..addPolygon([
          for (int i = 0; i < 6; i++)
            Offset.fromDirection(math.pi / 3 * i - math.pi / 2, radius),
        ], true);
      canvas.drawPath(crest(44), metal);
      canvas.drawPath(crest(38), face);
      canvas.drawPath(
        crest(33),
        edge
          ..color = color
          ..strokeWidth = 1.6,
      );
      for (final sign in [-1.0, 1.0]) {
        canvas.drawLine(
          Offset(sign * 38, -9),
          Offset(sign * 44, -15),
          Paint()
            ..color = color
            ..strokeWidth = 2,
        );
      }
    }
    diamond(const Offset(-26, -24), 6);
    diamond(const Offset(31, 16), 4);
  }

  @override
  bool shouldRepaint(_Mount old) => old.color != color || old.kind != kind;
}
