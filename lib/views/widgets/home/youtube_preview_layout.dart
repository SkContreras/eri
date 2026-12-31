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

  Alignment get alignment => sideBySide ? Alignment.centerRight : Alignment.topCenter;

  Rect playerBounds(Size hero) =>
      alignment.inscribe(size, (Offset.zero & hero).deflate(padding));

  static const double padding = 20;
  static const double gap = 20;
  static const double minInfoWidth = 300;

  // Leave room below a stacked player for scrollable details and the close button.
  static const double minInfoHeight = 96;

  static YouTubePreviewGeometry calculate(double width, double availableHeight) {
    if (!width.isFinite || !availableHeight.isFinite) {
      return const YouTubePreviewGeometry._(Size.zero, false);
    }
    final inner = math.max(0.0, width - 2 * padding);
    final height = math.max(0.0, availableHeight - 2 * padding);
    final horizontal = inner >= minInfoWidth + gap + 480 && height >= 200;
    final available = horizontal ? inner - minInfoWidth - gap : inner;
    final videoHeight = horizontal ? height : math.max(0.0, height - gap - minInfoHeight);
    final videoWidth = math.min(960.0, math.min(available, videoHeight * 16 / 9));
    return YouTubePreviewGeometry._(Size(videoWidth, videoWidth * 9 / 16), horizontal);
  }
}

/// The artwork stays mounted behind both layouts. The native viewport is a
/// sibling of the details so its controls stay visible and interactive.
class YouTubePreviewLayout extends StatelessWidget {
  const YouTubePreviewLayout({
    super.key,
    required this.height,
    required this.geometry,
    required this.backdrop,
    required this.surface,
    required this.information,
    required this.fallback,
    required this.onClose,
  });

  final double height;
  final YouTubePreviewGeometry geometry;
  final Widget backdrop, information, fallback;
  final Widget? surface;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final player = surface;
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          backdrop,
          if (player != null && geometry.fits) _preview(player) else fallback,
        ],
      ),
    );
  }

  Widget _preview(Widget surface) {
    final player = SizedBox(
      key: const ValueKey('youtube-player-viewport'),
      width: geometry.size.width,
      height: geometry.size.height,
      child: surface,
    );
    final details = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(child: information),
        const SizedBox(height: 12),
        OutlinedButton(
          key: const ValueKey('youtube-close-preview'),
          onPressed: onClose,
          child: const Text('Cerrar avance'),
        ),
      ],
    );
    // The native viewport stays at the same element position when crossing
    // the responsive breakpoint. Changing Row to Column used to reparent it.
    return Padding(
      padding: const EdgeInsets.all(YouTubePreviewGeometry.padding),
      child: Stack(fit: StackFit.expand, children: [
        Positioned(
          key: const ValueKey('youtube-details-position'),
          left: 0,
          right: geometry.sideBySide ? geometry.size.width + YouTubePreviewGeometry.gap : 0,
          top: geometry.sideBySide ? 0 : geometry.size.height + YouTubePreviewGeometry.gap,
          bottom: 0,
          child: Align(alignment: geometry.sideBySide ? Alignment.centerLeft : Alignment.topCenter,
            child: geometry.sideBySide
                ? SizedBox(width: double.infinity, child: details) : details),
        ),
        Align(
          key: const ValueKey('youtube-player-position'),
          alignment: geometry.alignment,
          child: player,
        ),
      ]),
    );
  }
}

/// Reserve a separate action strip, even when a 16:9 frame is too short
/// for YouTube's 200px minimum. The iframe handles letterboxing itself.
Rect? mobilePreviewBounds(Size card, double viewportHeight) {
  final height = math.min(card.height - 60, viewportHeight);
  if (card.width < 200 || height < 200) return null;
  return Rect.fromLTWH(0,0,card.width,height);
}

class MobileTrailerCard extends StatelessWidget {
  const MobileTrailerCard({super.key,required this.height,required this.bounds,
    required this.player,required this.title,required this.accent,required this.onView,required this.onClose});
  final double height;
  final Rect bounds;
  final Widget player;
  final String title;
  final Color accent;
  final VoidCallback onView,onClose;
  @override
  Widget build(BuildContext context) => SizedBox(
    height:height, child:ClipRRect(borderRadius:BorderRadius.circular(18),
      child:ColoredBox(color:Color.alphaBlend(accent.withValues(alpha:.14), const Color(0xff0e1017)),
        child:Column(children:[
          SizedBox.fromSize(size:bounds.size,child:player),
          Expanded(child:Row(children:[
            Expanded(child:TextButton.icon(
              onPressed:onView,style:TextButton.styleFrom(foregroundColor:Colors.white),
              icon:const Icon(Icons.play_arrow_rounded),
              label:Text(title,maxLines:1,overflow:TextOverflow.ellipsis))),
            IconButton(tooltip:'Volver a la portada',onPressed:onClose,
              icon:const Icon(Icons.close_rounded,color:Colors.white)),
            const SizedBox(width:6)
          ]))
        ]))));
}
