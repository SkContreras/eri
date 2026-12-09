import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'discover_glass_theme.dart';
import 'discover_lighting.dart';
import 'discover_poster_caption.dart';
import 'discover_motion.dart';
import 'discover_effects.dart';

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
  bool hover = false, focus = false, _pressed = false;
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
    if (!mounted || ((hovered ?? hover) == hover && (focused ?? focus) == focus)) return;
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

  void _changePressed(bool value) {
    if (mounted && _pressed != value) setState(() => _pressed = value);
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
    final active = hover || focus;
    final scope = DiscoverEffectsScope.maybeOf(context);
    final effects = scope?.effects;
    final renderEffects = scope?.active ?? true;
    final enabled = DiscoverMotion.enabled(context);
    final target = (light: light, emphasis: active ? 1.0 : 0.0, press: _pressed ? 1.0 : 0.0);
    // The caption is laid out only when the poster's actual data changes,
    // not on every hover/press animation frame. Palette changes retain the
    // high-contrast reading surface; the rim still interpolates its colors.
    final caption = Positioned.fill(child: IgnorePointer(child: DiscoverPosterCaption(
      title: widget.title, subtitle: widget.subtitle, light: light,
    )));
    final interaction = Material(type: MaterialType.transparency, child: InkWell(
      onTap: widget.onTap, onHover: (v) => _changeHighlight(hovered: v),
      onFocusChange: (v) => _changeHighlight(focused: v), onHighlightChanged: _changePressed,
      splashFactory: enabled ? null : NoSplash.splashFactory,
      hoverColor: Colors.transparent, focusColor: Colors.transparent,
      highlightColor: const Color(0x10000000),
    ));
    return Semantics(
      button: true, label: '${widget.title}, ${widget.subtitle}',
      child: ExcludeSemantics(child: Tooltip(
        message: widget.subtitle.isEmpty ? widget.title : '${widget.title}\n${widget.subtitle}',
        excludeFromSemantics: true, waitDuration: const Duration(milliseconds: 700),
        child: TweenAnimationBuilder<DiscoverPosterVisual>(
          tween: DiscoverPosterVisualTween(target),
          duration: DiscoverMotion.duration(context, _pressed ? DiscoverMotion.press
            : active ? DiscoverMotion.enter : DiscoverMotion.leave),
          curve: DiscoverMotion.curve,
          // This exact child is reused on animation ticks. Its layout and
          // image provider remain unchanged, including the H3 sampling probe.
          child: Cover(alt: widget.title, url: widget.cover, headers: widget.headers,
            noText: true, thumbnail: true,
            onThumbnailDecoded: renderEffects && effects?.dynamicLighting != false &&
              widget.paletteCache != null && _light == null ? _onDecoded : null,
            paletteRequest: _paletteRequest),
          builder: (context, value, artwork) {
            final visual = enabled ? value : target;
            final emphasis = visual.emphasis;
            final zoom = enabled
              ? 1 + ((effects?.zoom ?? DiscoverMotion.maximumZoom) - 1) * emphasis * (1 - .55 * visual.press)
              : 1.0;
            return CustomPaint(
              foregroundPainter: DiscoverGlassRim(radius: DiscoverGlassTheme.posterRadius,
                accent: visual.light.accent, alternate: visual.light.alternate,
                active: active, emphasis: emphasis,
                highlights: !renderEffects || effects == DiscoverEffects.economy ? 0
                  : effects == DiscoverEffects.balanced ? 1 : 2),
              child: DecoratedBox(
                decoration: DiscoverGlassTheme.posterFrame(visual.light.accent,
                  alternate: visual.light.alternate, active: active, emphasis: emphasis,
                  shadows: renderEffects && (effects?.shadows ?? true)),
                child: Padding(padding: const EdgeInsets.all(DiscoverGlassTheme.posterInset),
                  child: ClipRRect(borderRadius: BorderRadius.circular(
                    DiscoverGlassTheme.posterRadius - DiscoverGlassTheme.posterInset),
                    child: Stack(fit: StackFit.expand, children: [
                      const ColoredBox(color: Color(0xFF222239)),
                      Transform.scale(key: const ValueKey('discover-artwork-transform'),
                        scale: zoom, transformHitTests: false, child: artwork!),
                      Positioned(top: 0, left: 0, right: 0, height: 42,
                        child: IgnorePointer(child: renderEffects && effects != DiscoverEffects.economy
                          ? const DecoratedBox(decoration: DiscoverGlassTheme.posterSheen)
                          : const SizedBox.expand())),
                      IgnorePointer(child: ColoredBox(
                        key: const ValueKey('discover-press-feedback'),
                        color: Colors.black.withValues(alpha: .12 * visual.press))),
                      caption,
                      interaction,
                    ]),
                  ),
                ),
              ),
            );
          },
        ),
      )),
      onTap: widget.onTap,
    );
  }
}
