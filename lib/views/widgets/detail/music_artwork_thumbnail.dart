import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:jiruhub/data/services/anime_themes_artwork.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

class MusicArtworkThumbnail extends StatefulWidget {
  const MusicArtworkThumbnail({
    super.key,
    required this.theme,
    required this.accent,
    required this.allowNetwork,
    this.onDecoded,
    this.paletteRequest = 0,
  });

  final AnimeTheme theme;
  final Color accent;
  final bool allowNetwork;
  final ValueChanged<ui.Image>? onDecoded;
  final int paletteRequest;

  @override
  State<MusicArtworkThumbnail> createState() => _MusicArtworkThumbnailState();
}

class _MusicArtworkThumbnailState extends State<MusicArtworkThumbnail> {
  ScrollPosition? _scroll;
  DiscoverCancellation? _request;
  Uint8List? _frame;
  bool _routeVisible = true;
  bool _started = false;
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_schedule);
      _scroll = scroll;
      scroll?.addListener(_schedule);
    }
    _routeVisible =
        (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.of(context);
    if (!_routeVisible && _request != null) _reset();
    _schedule();
  }

  @override
  void didUpdateWidget(MusicArtworkThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.theme.key != oldWidget.theme.key ||
        widget.theme.videoUrl != oldWidget.theme.videoUrl ||
        widget.theme.artworkUrl != oldWidget.theme.artworkUrl ||
        widget.allowNetwork != oldWidget.allowNetwork) {
      _reset();
    }
    _schedule();
  }

  void _reset() {
    _request?.cancel();
    _request = null;
    _started = false;
    _frame = null;
  }

  void _schedule() {
    if (_scheduled || _started || !widget.allowNetwork || !_routeVisible) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !widget.allowNetwork || !_routeVisible || !_isVisible()) {
        return;
      }
      setState(() => _started = true);
      unawaited(_load());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _isVisible() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return true;
    final bounds = MatrixUtils.transformRect(
      box.getTransformTo(viewport),
      box.paintBounds,
    );
    return bounds.overlaps(viewport.paintBounds);
  }

  Future<void> _load() async {
    final request = DiscoverCancellation();
    _request = request;
    final bytes = await AnimeThemesArtwork.shared.load(widget.theme, request);
    if (!mounted || !identical(_request, request)) return;
    _request = null;
    if (bytes != null) setState(() => _frame = bytes);
  }

  @override
  void dispose() {
    _request?.cancel();
    _scroll?.removeListener(_schedule);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent;
    final ending = widget.theme.slug.startsWith('ED');
    final shade = Color.lerp(const Color(0xFF121D28), accent, ending ? .26 : .16)!;
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [shade, const Color(0xFF121D28)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          color: accent.withValues(alpha: .7),
        ),
      ),
    );
    final artwork = _started && widget.allowNetwork
        ? AnimeTheme.artworkUri(widget.theme.artworkUrl)
        : null;
    final fallback = artwork == null
        ? placeholder
        : Stack(
            fit: StackFit.expand,
            children: [
              placeholder,
              DiscoverThumbnail(
                url: artwork.toString(),
                onDecoded: widget.onDecoded,
                paletteRequest: widget.paletteRequest,
                errorFallback: placeholder,
              ),
            ],
          );
    final frame = _frame;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: RepaintBoundary(
          child: frame != null
              ? Image.memory(
                  frame,
                  frameBuilder: (context, child, index, synchronous) {
                    final sample = widget.onDecoded;
                    if (index == null || sample == null) return child;
                    return DecodedCoverProbe(
                      provider: MemoryImage(frame),
                      request: widget.paletteRequest,
                      onDecoded: sample,
                      child: child,
                    );
                  },
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => fallback,
                )
              : fallback,
        ),
      ),
    );
  }
}
