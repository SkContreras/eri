import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'discover_glass_theme.dart';
import 'discover_lighting.dart';

class DiscoverPoster extends StatefulWidget {
  const DiscoverPoster({super.key, required this.title, required this.subtitle,
      required this.cover, required this.headers, required this.onTap,
      this.paletteCache, this.ambient, this.lightingSession});
  final String title, subtitle;
  final String? cover;
  final Map<String, String>? headers;
  final VoidCallback onTap;
  final DiscoverPaletteCache? paletteCache;
  final DiscoverAmbientController? ambient;
  final Object? lightingSession;

  @override
  State<DiscoverPoster> createState() => _DiscoverPosterState();
}

class _DiscoverPosterState extends State<DiscoverPoster> {
  bool hover = false, focus = false;
  String? _artKey;
  DiscoverLight? _light;
  int _generation = 0, _paletteRequest = 0;
  bool _pending = false;
  DiscoverLight get _current => _light ?? (
    accent: DiscoverGlassTheme.posterAccent(widget.title),
    alternate: DiscoverGlassTheme.posterAccent(widget.title) == DiscoverGlassTheme.pink
      ? DiscoverGlassTheme.cyan : DiscoverGlassTheme.pink,
  );

  @override
  void initState() {
    super.initState();
    _refreshArtwork();
  }

  void _refreshArtwork() {
    ++_generation;
    ++_paletteRequest;
    _pending = false;
    _artKey = DiscoverArtworkColors.key(widget.cover, widget.headers);
    final key = _artKey;
    _light = key == null ? null : widget.paletteCache?.lookup(key);
    final light = _light;
    if (light != null) widget.ambient?.seed(light);
  }

  @override
  void didUpdateWidget(covariant DiscoverPoster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_artKey != DiscoverArtworkColors.key(widget.cover, widget.headers) ||
        oldWidget.paletteCache != widget.paletteCache ||
        oldWidget.ambient != widget.ambient ||
        oldWidget.lightingSession != widget.lightingSession) {
      oldWidget.ambient?.remove(this);
      _refreshArtwork();
      _publishHighlight();
    }
  }

  void _publishHighlight() =>
      widget.ambient?.highlight(this, _current, hover: hover, focus: focus);

  void _changeHighlight({bool? hovered, bool? focused}) {
    if (!mounted) return;
    final wasActive = hover || focus;
    setState(() {
      hover = hovered ?? hover;
      focus = focused ?? focus;
      // A full queue may have deferred this card. Retry only on interaction,
      // never continuously during scrolling or rebuilding.
      if (!wasActive && (hover || focus) && _light == null && !_pending) ++_paletteRequest;
    });
    _publishHighlight();
  }

  void _onDecoded(ui.Image image) {
    final key = _artKey, cache = widget.paletteCache;
    if (key == null || cache == null || _light != null || _pending) return;
    final generation = _generation;
    _pending = true;
    unawaited(cache.request(key, image).then((light) {
      if (!mounted || generation != _generation) return;
      _pending = false;
      if (light == null || light == _light) return;
      setState(() => _light = light);
      widget.ambient?.seed(light);
      _publishHighlight();
    }));
  }

  @override
  void dispose() {
    ++_generation;
    widget.ambient?.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = _current;
    final accent = light.accent;
    final active = hover || focus;
    return Semantics(
      button: true, label: '${widget.title}, ${widget.subtitle}',
      child: ExcludeSemantics(child: CustomPaint(
        foregroundPainter: DiscoverGlassRim(radius: DiscoverGlassTheme.posterRadius,
          accent: accent, alternate: light.alternate, active: active),
        child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(DiscoverGlassTheme.posterInset),
        decoration: DiscoverGlassTheme.posterFrame(accent, alternate: light.alternate, active: active),
        child: ClipRRect(borderRadius: BorderRadius.circular(
          DiscoverGlassTheme.posterRadius - DiscoverGlassTheme.posterInset), child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF222239)),
            Cover(alt: widget.title, url: widget.cover, headers: widget.headers, noText: true, thumbnail: true,
              onThumbnailDecoded: widget.paletteCache != null && _light == null ? _onDecoded : null,
              paletteRequest: _paletteRequest),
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
              onTap: widget.onTap, onHover: (v) => _changeHighlight(hovered: v),
              onFocusChange: (v) => _changeHighlight(focused: v),
            )),
          ],
        )),
      ))),
      onTap: widget.onTap,
    );
  }
}
