import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Dimensions in Flutter logical pixels. Keep the whole 16:9 viewport
/// above the YouTube minimum on both axes, including its own controls.
class YouTubePreviewGeometry {
  const YouTubePreviewGeometry._(this.size, this.sideBySide);
  final Size size;
  final bool sideBySide;
  bool get fits => size.width >= 200 && size.height >= 200;
  bool get recommended => size.width >= 480 && size.height >= 270;

  static const double padding = 20;
  static const double gap = 20;
  static const double minInfoWidth = 300;

  static YouTubePreviewGeometry calculate(double width, double viewportHeight) {
    if (!width.isFinite || !viewportHeight.isFinite) {
      return const YouTubePreviewGeometry._(Size.zero, false);
    }
    final inner = math.max(0.0, width - 2 * padding);
    final height = math.max(0.0, viewportHeight - 2 * padding);
    final horizontal = inner >= minInfoWidth + gap + 480 && height >= 270;
    final available = horizontal ? inner - minInfoWidth - gap : inner;
    final videoWidth = math.min(960.0, math.min(available, height * 16 / 9));
    return YouTubePreviewGeometry._(Size(videoWidth, videoWidth * 9 / 16), horizontal);
  }
}

/// The native surface is a sibling of the information panel, not a layer
/// in the cinematic stack. Never animate opacity, clip or cover the player.
class YouTubePreviewLayout extends StatelessWidget {
  const YouTubePreviewLayout({super.key, required this.geometry,
    required this.surface, required this.information,
    required this.fallback, required this.onClose, required this.background});
  final YouTubePreviewGeometry geometry;
  final Widget surface, information, fallback;
  final VoidCallback onClose;
  final Color background;

  @override
  Widget build(BuildContext context) {
    if (!geometry.fits) return fallback;
    final player = SizedBox(
      key: const ValueKey('youtube-player-viewport'),
      width: geometry.size.width, height: geometry.size.height,
      child: surface,
    );
    final details = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        information,
        const SizedBox(height: 12),
        OutlinedButton(
          key: const ValueKey('youtube-close-preview'),
          onPressed: onClose,
          child: const Text('Cerrar avance'),
        ),
      ],
    );
    return ColoredBox(
      color: background,
      child: Padding(
        padding: const EdgeInsets.all(YouTubePreviewGeometry.padding),
        child: geometry.sideBySide
          ? Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(child: details),
              const SizedBox(width: YouTubePreviewGeometry.gap),
              player,
            ])
          : Column(mainAxisSize: MainAxisSize.min, children: [
              player,
              const SizedBox(height: YouTubePreviewGeometry.gap),
              details,
            ]),
      ),
    );
  }
}
