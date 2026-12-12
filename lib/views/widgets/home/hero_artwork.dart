import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Returns the largest proportional image area without excessive upscaling.
Size heroArtworkSize(Size pixels, Size viewport, double dpr, {bool cover = true}) {
  if (pixels.isEmpty || viewport.isEmpty) return Size.zero;
  final ratioX = viewport.width / pixels.width;
  final ratioY = viewport.height / pixels.height;
  final requested = cover
      ? (ratioX > ratioY ? ratioX : ratioY)
      : (ratioX < ratioY ? ratioX : ratioY);
  final maximum = 1.35 / (dpr > 0 ? dpr : 1);
  final scale = requested.clamp(0.0, maximum).toDouble();
  return Size(pixels.width * scale, pixels.height * scale);
}

class HeroArtwork extends StatefulWidget {
  const HeroArtwork({super.key, required this.provider,
    required this.onFailure, this.onDecoded, this.cover = true, this.gapless = false,
    this.alignment = Alignment.centerRight});
  final ImageProvider<Object> provider;
  final VoidCallback onFailure;
  final ValueChanged<ui.Image>? onDecoded;
  final bool cover, gapless;
  final Alignment alignment;

  @override
  State<HeroArtwork> createState() => _HeroArtworkState();
}

class _HeroArtworkState extends State<HeroArtwork> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageInfo? _info;
  int _generation = 0;

  void _releaseImage() {
    final previous = _info;
    _info = null;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  void _publish(ImageInfo info) {
    if (widget.onDecoded == null) return;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _generation && identical(info, _info)) {
        widget.onDecoded?.call(info.image);
      }
    });
  }

  void _resolve() {
    final stream = widget.provider.resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key) return;
    if (_listener != null) _stream?.removeListener(_listener!);
    // Opt-in only for an identity-keyed artwork, not arbitrary callers.
    if (!widget.gapless) _releaseImage();
    _stream = stream;
    final generation = ++_generation;
    _listener = ImageStreamListener((info, synchronous) {
      if (!mounted || generation != _generation) { info.dispose(); return; }
      _releaseImage();
      _info = info;
      _publish(info);
      if (!synchronous) setState(() {});
    }, onError: (error, stack) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _generation) widget.onFailure();
      });
    });
    stream.addListener(_listener!);
  }

  @override
  void didChangeDependencies() { super.didChangeDependencies(); _resolve(); }

  @override
  void didUpdateWidget(covariant HeroArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.provider != widget.provider) {
      _resolve();
    } else if (oldWidget.onDecoded == null && _info != null) {
      _publish(_info!);
    }
  }

  @override
  void dispose() {
    ++_generation;
    if (_listener != null) _stream?.removeListener(_listener!);
    _releaseImage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info == null) return const SizedBox.expand();
    return LayoutBuilder(builder: (context, constraints) {
      final size = heroArtworkSize(
        Size(info.image.width.toDouble(), info.image.height.toDouble()),
        constraints.biggest, MediaQuery.devicePixelRatioOf(context), cover: widget.cover);
      return ClipRect(child: OverflowBox(
        alignment: widget.alignment,
        minWidth: size.width, maxWidth: size.width,
        minHeight: size.height, maxHeight: size.height,
        child: RawImage(image: info.image, fit: BoxFit.contain,
          filterQuality: FilterQuality.medium),
      ));
    });
  }
}
