import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'discover_glass_theme.dart';

class DiscoverPoster extends StatefulWidget {
  const DiscoverPoster({super.key, required this.title, required this.subtitle,
      required this.cover, required this.headers, required this.onTap});
  final String title, subtitle;
  final String? cover;
  final Map<String, String>? headers;
  final VoidCallback onTap;

  @override
  State<DiscoverPoster> createState() => _DiscoverPosterState();
}

class _DiscoverPosterState extends State<DiscoverPoster> {
  bool hover = false, focus = false;

  @override
  Widget build(BuildContext context) {
    final accent = DiscoverGlassTheme.posterAccent(widget.title);
    final active = hover || focus;
    return Semantics(
      button: true, label: '${widget.title}, ${widget.subtitle}',
      child: ExcludeSemantics(child: CustomPaint(
        foregroundPainter: DiscoverGlassRim(radius: DiscoverGlassTheme.posterRadius,
          accent: accent, active: active),
        child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(DiscoverGlassTheme.posterInset),
        decoration: DiscoverGlassTheme.posterFrame(accent, active: active),
        child: ClipRRect(borderRadius: BorderRadius.circular(
          DiscoverGlassTheme.posterRadius - DiscoverGlassTheme.posterInset), child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF222239)),
            Cover(alt: widget.title, url: widget.cover, headers: widget.headers, noText: true, thumbnail: true),
            const Positioned(top: 0, left: 0, right: 0, height: 42,
              child: IgnorePointer(child: DecoratedBox(decoration: DiscoverGlassTheme.posterSheen))),
            const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter,
              colors: [Colors.transparent, Color(0x1A121325), Color(0xE0161425), Color(0xFF151424)],
              stops: [0, .52, .81, 1],
            ))),
            Positioned(left: 12, right: 10, bottom: 11, child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(widget.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Color(0xFFDDDAEB), fontSize: 12, height: 1.15)),
              ],
            )),
            Material(type: MaterialType.transparency, child: InkWell(
              onTap: widget.onTap, onHover: (v) => setState(() => hover = v),
              onFocusChange: (v) => setState(() => focus = v),
            )),
          ],
        )),
      ))),
      onTap: widget.onTap,
    );
  }
}
