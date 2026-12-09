import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/cover.dart';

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
    const accents = [Color(0xFF5AD5E6), Color(0xFFD481DC), Color(0xFF9A97F5)];
    final accent = accents[widget.title.hashCode % accents.length];
    final active = hover || focus;
    final radius = BorderRadius.circular(13);
    return Semantics(
      button: true, label: '${widget.title}, ${widget.subtitle}',
      child: ExcludeSemantics(child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: active ? 1 : .55),
          borderRadius: radius,
          boxShadow: [BoxShadow(color: accent.withValues(alpha: active ? .30 : .09),
              blurRadius: active ? 12 : 5)],
        ),
        child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF222239)),
            Cover(alt: widget.title, url: widget.cover, headers: widget.headers, noText: true, thumbnail: true),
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
      )),
      onTap: widget.onTap,
    );
  }
}
