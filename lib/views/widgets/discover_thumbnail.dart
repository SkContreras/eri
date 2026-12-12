import 'dart:io';
import 'dart:ui' as ui;

import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/image_disk_cache.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/pages/search/discover_effects.dart';

/// Decode only what a catalog card needs; full-size detail/fullscreen artwork
/// retains the original loader. Bucket sizes prevent new cache keys for every
/// pixel of a window resize, and ResizeImagePolicy.fit preserves aspect ratio.
class DiscoverThumbnail extends StatelessWidget {
  const DiscoverThumbnail({super.key, required this.url, this.headers,
    this.onDecoded, this.paletteRequest = 0, this.localFile,this.errorFallback,
    this.loadedOverlay});
  final String url;
  // Only callers handling stored local library/history records provide this.
  final File? localFile;
  final Widget? errorFallback;
  final Widget? loadedOverlay;
  final Map<String, String>? headers;
  final ValueChanged<ui.Image>? onDecoded;
  final int paletteRequest;
  static const maxWidth = 384;
  static const maxHeight = 576;

  static int _bucket(double logical, double ratio, int maximum) {
    final physical = logical.isFinite && logical > 0 && ratio.isFinite && ratio > 0
        ? logical * ratio : maximum.toDouble();
    return ((physical.clamp(64, maximum).toDouble() / 64).ceil() * 64)
        .clamp(64, maximum).toInt();
  }

  static ({int width, int height}) decodeSize(Size size, double ratio,
      {DiscoverEffects? effects}) => (
    width: _bucket(size.width, ratio, effects?.thumbnailWidth ?? maxWidth),
    height: _bucket(size.height, ratio, effects?.thumbnailHeight ?? maxHeight),
  );

  static ImageProvider<Object> provider(String url, Map<String, String>? headers,
      Size size, double ratio, {DiscoverEffects? effects}) {
    final safe = PublicCoverRequest.headers(url, headers);
    return resize(ExtendedNetworkImageProvider(url, headers: safe, cache: true,
      cacheKey: ImageDiskCache.requested(PublicCoverRequest.cacheKey(url, safe))),
      size, ratio, effects: effects);
  }

  static ImageProvider<Object> resize(ImageProvider<Object> image,
      Size size, double ratio, {DiscoverEffects? effects}) {
    final dimensions = decodeSize(size, ratio, effects: effects);
    return ResizeImage(
      image,
      width: dimensions.width,
      height: dimensions.height,
      policy: ResizeImagePolicy.fit,
      allowUpscaling: false,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) return const SizedBox.shrink();
    final scope = DiscoverEffectsScope.maybeOf(context);
    final effects = scope?.effects;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final file = localFile;
    final imageProvider = file == null
      ? provider(url, headers, constraints.biggest, ratio, effects: effects)
      : resize(FileImage(file), constraints.biggest, ratio, effects: effects);
    return Image(
      image: imageProvider,
      width: double.infinity, height: double.infinity, fit: BoxFit.cover,
      filterQuality: effects == DiscoverEffects.economy ? FilterQuality.low : FilterQuality.medium,
      excludeFromSemantics: true,
      errorBuilder: (_, error, stack) => errorFallback??const Center(child: Icon(Icons.broken_image_outlined)),
      frameBuilder: (_, child, frame, synchronous) {
        if (!synchronous && frame == null) return const SizedBox.expand();
        final callback = scope?.active == false || effects?.dynamicLighting == false ? null : onDecoded;
        final overlay = loadedOverlay;
        final artwork = overlay == null ? child : Stack(
          fit: StackFit.expand, children: [child, overlay]);
        return callback == null ? artwork : DecodedCoverProbe(
          provider: imageProvider, request: paletteRequest, onDecoded: callback, child: artwork);
      },
    );
  });
}

/// Observe the already displayed thumbnail's exact ImageProvider and first
/// frame. Resolve after layout, share its live stream, then detach immediately.
/// No independent image download or full-resolution image provider is used.
class DecodedCoverProbe extends StatefulWidget {
  const DecodedCoverProbe({required this.provider, required this.request,
    required this.onDecoded, required this.child});
  final ImageProvider<Object> provider;
  final int request;
  final ValueChanged<ui.Image> onDecoded;
  final Widget child;

  @override
  State<DecodedCoverProbe> createState() => _DecodedCoverProbeState();
}

class _DecodedCoverProbeState extends State<DecodedCoverProbe> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant DecodedCoverProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.provider != widget.provider || oldWidget.request != widget.request) _schedule();
  }

  void _detach() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _listener = null;
    _stream = null;
  }

  void _schedule() {
    _detach();
    final generation = ++_generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation) return;
      final stream = widget.provider.resolve(createLocalImageConfiguration(
        context, size: const Size(double.infinity, double.infinity)));
      final listener = ImageStreamListener((info, synchronous) {
        _detach();
        try {
          if (mounted && generation == _generation) widget.onDecoded(info.image);
        } finally {
          info.dispose();
        }
      }, onError: (Object error, StackTrace? stack) => _detach());
      _stream = stream;
      _listener = listener;
      stream.addListener(listener);
    });
  }

  @override
  void dispose() {
    ++_generation;
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
