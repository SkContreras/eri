import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'discover_lighting.dart';

/// Typography follows the application's inherited font and language fallback.
/// Only size, hierarchy, line height and foreground colors are overridden.
class DiscoverPosterTypography {
  const DiscoverPosterTypography._({
    required this.titleSize, required this.sourceSize,
    required this.horizontalPadding, required this.bottomPadding,
  });

  final double titleSize, sourceSize, horizontalPadding, bottomPadding;
  static const titleHeight = 1.16, sourceHeight = 1.18, labelGap = 4.0;
  static const titleColor = Color(0xFFFDFBFF);
  static const sourceColor = Color(0xFFE2DDED);

  factory DiscoverPosterTypography.forWidth(double width) {
    if (width >= 180) {
      return const DiscoverPosterTypography._(titleSize: 16.5, sourceSize: 13,
        horizontalPadding: 12, bottomPadding: 12);
    }
    if (width >= 144) {
      return const DiscoverPosterTypography._(titleSize: 15.5, sourceSize: 12.5,
        horizontalPadding: 10, bottomPadding: 11);
    }
    return const DiscoverPosterTypography._(titleSize: 14, sourceSize: 12,
      horizontalPadding: 8, bottomPadding: 8);
  }

  TextStyle get titleStyle => TextStyle(
    color: titleColor, fontSize: titleSize, height: titleHeight,
    fontWeight: FontWeight.w700, letterSpacing: -.12,
  );

  TextStyle get sourceStyle => TextStyle(
    color: sourceColor, fontSize: sourceSize, height: sourceHeight,
    fontWeight: FontWeight.w500, letterSpacing: .1,
  );
}

/// Tint the dark reading surface with the artwork's actual palette. A minimum
/// 90% opacity beneath the text keeps the labels legible on bright artwork.
/// The two gradients meet at exactly the same color, with no hard divider.
abstract final class DiscoverCaptionGlass {
  static Color top(DiscoverLight light) => Color.lerp(
    const Color(0xFF101222), light.accent, .085)!.withValues(alpha: .90);
  static Color bottom(DiscoverLight light) => Color.lerp(
    const Color(0xFF111220), light.alternate, .055)!.withValues(alpha: .98);

  static LinearGradient fade(DiscoverLight light) {
    final start = top(light);
    return LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [start.withValues(alpha: 0), start.withValues(alpha: .25),
        start.withValues(alpha: .65), start],
      stops: const [0, .42, .75, 1]);
  }

  static LinearGradient surface(DiscoverLight light) => LinearGradient(
    begin: Alignment.topCenter, end: Alignment.bottomCenter,
    colors: [top(light), bottom(light)],
  );
}

/// The reading region is bottom-aligned and grows with actual text layout.
/// The fade starts above the title, not at a fixed percentage of the poster.
/// It does not resize, clip, decode or blur the underlying artwork.
class DiscoverPosterCaption extends StatelessWidget {
  const DiscoverPosterCaption({super.key, required this.title,
    required this.subtitle, required this.light, this.progressLabel, this.progress});
  final String title, subtitle;
  final DiscoverLight light;
  final String? progressLabel;
  final double? progress;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final width = constraints.maxWidth, height = constraints.maxHeight;
    // Pathologically small windows may have a sub-pixel grid cell. The full
    // accessible label still belongs to the enclosing DiscoverPoster.
    if (width < 24 || height < 32) return const SizedBox.shrink();
    final type = DiscoverPosterTypography.forWidth(width);
    final scaler = MediaQuery.textScalerOf(context);
    final hasSubtitle = subtitle.trim().isNotEmpty;
    final estimatedText = scaler.scale(type.titleSize) *
        DiscoverPosterTypography.titleHeight * 2 +
        (hasSubtitle ? scaler.scale(type.sourceSize) *
          DiscoverPosterTypography.sourceHeight + DiscoverPosterTypography.labelGap : 0) +
        (progressLabel == null ? 0 : scaler.scale(type.sourceSize) * DiscoverPosterTypography.sourceHeight + 14);
    final horizontal = math.min(type.horizontalPadding, width / 4);
    final bottom = math.min(type.bottomPadding, height / 8);
    final fade = math.min((height * .17).clamp(22.0, 46.0).toDouble(),
      math.max(0.0, height - estimatedText - bottom - 8));

    return Align(alignment: Alignment.bottomCenter, child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: fade, child: DecoratedBox(
          key: const ValueKey('discover-caption-fade'),
          decoration: BoxDecoration(gradient: DiscoverCaptionGlass.fade(light)),
        )),
        Flexible(child: DecoratedBox(
          key: const ValueKey('discover-caption-surface'),
          decoration: BoxDecoration(gradient: DiscoverCaptionGlass.surface(light)),
          child: Padding(padding: EdgeInsets.fromLTRB(horizontal, 3, horizontal, bottom),
            child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
              Flexible(flex: 2, child: Text(title, maxLines: 2,
                overflow: TextOverflow.ellipsis, style: type.titleStyle)),
              if (hasSubtitle) ...[
                const SizedBox(height: DiscoverPosterTypography.labelGap),
                Flexible(child: Text(subtitle, maxLines: 1,
                  overflow: TextOverflow.ellipsis, style: type.sourceStyle)),
              ],
              if (progressLabel != null) ...[
                const SizedBox(height: 4),
                Flexible(child: Text(progressLabel!, maxLines: 2,
                  overflow: TextOverflow.ellipsis, style: type.sourceStyle)),
                if (progress != null && progress!.isFinite) ...[
                  const SizedBox(height: 4),
                  ClipRRect(borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      key: const ValueKey('media-poster-progress'),
                      value: progress!.clamp(0.0, 1.0).toDouble(),
                      color: light.accent, backgroundColor: const Color(0x33FFFFFF),
                      minHeight: 4)),
                ],
              ],
            ]),
          ),
        )),
      ],
    ));
  });
}
