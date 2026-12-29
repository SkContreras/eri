import 'dart:async';
import 'package:jiruhub/data/services/detail_preview_cache.dart';
import 'package:jiruhub/data/services/discover_cover.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/pages/search/discover_glass_theme.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'package:jiruhub/views/pages/search/discover_poster_caption.dart';
import 'package:jiruhub/views/pages/search/discover_motion.dart';
import 'package:jiruhub/views/pages/search/discover_effects.dart';

class MediaPoster extends StatefulWidget {
  const MediaPoster({super.key, required this.title, required this.subtitle,
      required this.cover, required this.headers, required this.onTap,
      this.detailTarget, this.paletteCache, this.ambient, this.lightingSession,
      this.localArtwork, this.badge, this.progressLabel, this.progress, this.onRate, this.fallbackCover});
  final String title, subtitle;
  final (String, String)? detailTarget;
  final String? cover;
  final CoverSource? fallbackCover;
  final Map<String, String>? headers;
  final VoidCallback onTap;
  final DiscoverPaletteCache? paletteCache;
  final DiscoverAmbientController? ambient;
  final Object? lightingSession;
  final File? localArtwork;
  final String? badge, progressLabel;
  final double? progress;
  final VoidCallback? onRate;

  @override
  State<MediaPoster> createState() => _MediaPosterState();
}

class _MediaPosterState extends State<MediaPoster> {
  bool hover = false, focus = false, _pressed = false;
  String? _artKey;
  Timer? _intent;
  DiscoverLight? _light;
  int _generation = 0, _paletteRequest = 0;
  bool _pending = false;
  DiscoverLight get _current => _light ?? (
    accent: DiscoverGlassTheme.posterAccent(widget.title),
    alternate: DiscoverGlassTheme.posterAccent(widget.title) == DiscoverGlassTheme.pink
      ? DiscoverGlassTheme.cyan : DiscoverGlassTheme.pink,
  );

  String? get _artworkKey => widget.localArtwork == null
      ? DiscoverArtworkColors.key(widget.cover, widget.headers)
      : 'stored-local:${widget.localArtwork!.path}';

  @override
  void initState() {
    super.initState();
    _refreshArtwork();
  }

  void _refreshArtwork() {
    ++_generation;
    ++_paletteRequest;
    _pending = false;
    _artKey = _artworkKey;
    final key = _artKey;
    _light = key == null ? null : widget.paletteCache?.lookup(key);
    final light = _light;
    if (light != null) widget.ambient?.seed(light);
  }

  @override
  void didUpdateWidget(covariant MediaPoster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.detailTarget != widget.detailTarget) _intent?.cancel();
    if (_artKey != _artworkKey ||
        oldWidget.paletteCache != widget.paletteCache ||
        oldWidget.ambient != widget.ambient ||
        oldWidget.lightingSession != widget.lightingSession) {
      // A retained tab drops its palette jobs when offstage. Its mounted
      // posters can keep their two colors without keeping any image alive.
      final sameSession = widget.lightingSession != null &&
          oldWidget.lightingSession == widget.lightingSession;
      final saved = sameSession && _artKey == _artworkKey ? _light : null;
      oldWidget.ambient?.remove(this);
      _refreshArtwork();
      if (saved != null && _light == null) {
        _light = saved;
        widget.ambient?.seed(saved);
      }
      _publishHighlight();
    }
  }

  void _publishHighlight() =>
      widget.ambient?.highlight(this, _current, hover: hover, focus: focus);

  void _changeHighlight({bool? hovered, bool? focused}) {
    if (!mounted || ((hovered ?? hover) == hover && (focused ?? focus) == focus)) return;
    final wasActive = hover || focus;
    final target = widget.detailTarget;
    if (!(hovered ?? hover) && !(focused ?? focus)) {
      _intent?.cancel();
    } else if (!wasActive && target != null) {
      _intent = Timer(const Duration(milliseconds: 320), () {
        if (mounted && TickerMode.valuesOf(context).enabled && (hover || focus)) {
          unawaited(DetailPreviewCache.warm(target.$1, target.$2));
        }
      });
    }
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
    _intent?.cancel();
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
    // Only animated cards need extra layers. Keep text and its gradient
    // together while the rim interpolates.
    Widget staticLayer(Widget child) =>
        enabled ? RepaintBoundary(child: child) : child;
    final caption = Positioned.fill(
      child: IgnorePointer(
        child: staticLayer(
          DiscoverPosterCaption(
            title: widget.title, subtitle: widget.subtitle, light: light,
            progressLabel: widget.progressLabel, progress: widget.progress,
          ),
        ),
      ),
    );
    final interaction = Material(type: MaterialType.transparency, child: InkWell(
      onTap: widget.onTap, onHover: (v) => _changeHighlight(hovered: v),
      onFocusChange: (v) => _changeHighlight(focused: v), onHighlightChanged: _changePressed,
      splashFactory: enabled ? null : NoSplash.splashFactory,
      hoverColor: Colors.transparent, focusColor: Colors.transparent,
      highlightColor: const Color(0x10000000),
    ));
    final callback = renderEffects && effects?.dynamicLighting != false &&
        widget.paletteCache != null && _light == null ? _onDecoded : null;
    final file = widget.localArtwork;
    final backup = widget.fallbackCover;
    final label = [widget.title, widget.subtitle, if (widget.badge != null) widget.badge!,
      if (widget.progressLabel != null) widget.progressLabel!].join(', ');
    final card = Semantics(
      button: true, label: label,
      child: ExcludeSemantics(child: Tooltip(
        message: [widget.title, if (widget.subtitle.isNotEmpty) widget.subtitle,
          if (widget.progressLabel != null) widget.progressLabel!].join('\n'),
        excludeFromSemantics: true, waitDuration: const Duration(milliseconds: 700),
        child: TweenAnimationBuilder<DiscoverPosterVisual>(
          tween: DiscoverPosterVisualTween(target),
          duration: DiscoverMotion.duration(context, _pressed ? DiscoverMotion.press
            : active ? DiscoverMotion.enter : DiscoverMotion.leave),
          curve: DiscoverMotion.curve,
          // Keep the artwork layer inside the zoom transform. The rim can
          // repaint and the scale can change without redrawing the bitmap.
          child: staticLayer(
            file == null
              ? Cover(alt: widget.title, url: widget.cover, headers: widget.headers,
                  noText: true, thumbnail: true, onThumbnailDecoded: callback,
                  thumbnailFallback: backup == null ? null :
                      DiscoverThumbnail(url: backup.url, headers: backup.headers),
                  paletteRequest: _paletteRequest)
              : DiscoverThumbnail(url: '', localFile: file, onDecoded: callback,
                  paletteRequest: _paletteRequest),
          ),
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
                      if (widget.badge != null)
                        Positioned(top: 8, right: 8, left: 8, child: Align(
                          alignment: Alignment.topRight,
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: const Color(0xB512101D),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white24)),
                            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              child: Text(widget.badge!, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white,
                                  fontSize: 11, fontWeight: FontWeight.w600))),
                          ),
                        )),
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
    // The independent rating action stays outside the primary card's excluded
    // semantics and hit target. Keyboard users can reach both actions.
    if (widget.onRate == null) return card;
    return Stack(fit: StackFit.expand, children: [card,
      Positioned(top: 6, right: 6, child: Material(
        color: const Color(0xDD171A2D), shape: const CircleBorder(),
        child: IconButton(tooltip: 'Valorar anime', onPressed: widget.onRate,
          color: Colors.white, icon: const Icon(Icons.star_outline_rounded),
          iconSize: 20),
      )),
    ]);
  }
}

/// Backwards-compatible name for the same widget type used by Discover.
typedef DiscoverPoster = MediaPoster;
