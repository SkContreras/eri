import 'dart:io';
import 'dart:ui' as ui;

import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/services/thumbnail_reuse.dart';
import 'package:jiruhub/data/services/image_disk_cache.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/pages/search/discover_effects.dart';

/// Decode only what a catalog card needs; full-size detail/fullscreen artwork
/// retains the original loader. ResizeImagePolicy.fit preserves aspect ratio
/// inside the physical bounds of the card and the selected profile.
class DiscoverThumbnail extends StatelessWidget {
  const DiscoverThumbnail({super.key, required this.url, this.headers,
    this.onDecoded, this.paletteRequest = 0, this.localFile,this.errorFallback,
    this.loadedOverlay, this.portraitCover = false});
  final String url;
  // Only callers handling stored local library/history records provide this.
  final File? localFile;
  final Widget? errorFallback;
  final Widget? loadedOverlay;
  final bool portraitCover;
  final Map<String, String>? headers;
  final ValueChanged<ui.Image>? onDecoded;
  final int paletteRequest;
  static const maxWidth = 384;
  static const maxHeight = 576;

  static int _pixels(double logical, double ratio, int maximum) {
    final physical = logical * ratio;
    if (!physical.isFinite || logical <= 0 || ratio <= 0) return maximum;
    return physical.clamp(1, maximum).ceil();
  }

  static ({int width, int height}) decodeSize(Size size, double ratio,
      {DiscoverEffects? effects}) => (
    width: _pixels(size.width, ratio, effects?.thumbnailWidth ?? maxWidth),
    height: _pixels(size.height, ratio, effects?.thumbnailHeight ?? maxHeight),
  );

  static ImageProvider<Object> provider(String url, Map<String, String>? headers,
      Size size, double ratio, {DiscoverEffects? effects}) {
    final safe = PublicCoverRequest.headers(url, headers);
    return resize(ExtendedNetworkImageProvider(url, headers: safe, cache: true,
      retries: 0, printError: false,
      cacheKey: ImageDiskCache.requested(PublicCoverRequest.cacheKey(url, safe))),
      size, ratio, effects: effects);
  }

  static ImageProvider<Object> resize(ImageProvider<Object> image,
      Size size, double ratio, {DiscoverEffects? effects}) {
    final dimensions = decodeSize(size, ratio, effects: effects);
    return _ThumbnailResize(
      image,
      width: dimensions.width,
      height: dimensions.height,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) return const SizedBox.shrink();
    // Offstage tabs keep their scroll state. Unmount Image too, otherwise it
    // keeps the decoded frame alive even with its ticker disabled.
    if (!TickerMode.valuesOf(context).enabled) return const SizedBox.expand();
    final scope = DiscoverEffectsScope.maybeOf(context);
    final effects = scope?.effects;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final file = localFile;
    // A portrait poster cropped into a wide music card still needs enough
    // source pixels across its width. The normal decode budget still applies.
    final size = portraitCover && constraints.maxHeight < constraints.maxWidth * 1.55
        ? Size(constraints.maxWidth, constraints.maxWidth * 1.55) : constraints.biggest;
    final imageProvider = file == null
      ? provider(url, headers, size, ratio, effects: effects)
      : resize(FileImage(file), size, ratio, effects: effects);
    return Image(
      image: imageProvider,
      width: double.infinity, height: double.infinity, fit: BoxFit.cover,
      filterQuality: effects == DiscoverEffects.economy ? FilterQuality.low : FilterQuality.medium,
      excludeFromSemantics: true,
      errorBuilder: (_, error, stack) => errorFallback??const Center(child: Icon(Icons.broken_image_outlined)),
      frameBuilder: (_, child, frame, synchronous) {
        if (!synchronous && frame == null) return const SizedBox.expand();
        final callback = scope?.active == false || effects?.dynamicLighting == false ? null : onDecoded;
        final artwork = callback == null ? child : DecodedCoverProbe(
          provider: imageProvider, request: paletteRequest, onDecoded: callback, child: child);
        final overlay = loadedOverlay;
        return overlay == null ? artwork : Stack(
          fit: StackFit.expand, children: [artwork, overlay]);
      },
    );
  });
}

/// Share Flutter's stream until the last listener detaches.
/// A pending load still has the cache's own listener, so
/// a late first frame is released as soon as that listener goes away.
class _ThumbnailResize extends ResizeImage {
  const _ThumbnailResize(super.imageProvider, {required super.width, required super.height})
      : super(policy: ResizeImagePolicy.fit);

  // A stream can be resolved repeatedly during layout or by multiple cards.
  // Register once without retaining the stream or its key in a global map.
  static final _observed = Expando<bool>();

  @override
  void resolveStreamForKey(ImageConfiguration configuration, ImageStream stream,
      ResizeImageKey key, ImageErrorListener handleError) {
    super.resolveStreamForKey(configuration, stream, key, handleError);
    final reuse = ThumbnailReuse.of(PaintingBinding.instance.imageCache);
    reuse.attached(key);
    final completer = stream.completer;
    if (completer == null || _observed[completer] == true) return;
    _observed[completer] = true;
    completer.addOnLastListenerRemovedCallback(() {
      _observed[completer] = null;
      reuse.detached(key, width! * height! * 4);
    });
  }
}

/// Sample the displayed frame after layout. If the frame is wrapped (e.g.
/// in Semantics), use the same provider and detach after the first sample.
class DecodedCoverProbe extends StatefulWidget {
  const DecodedCoverProbe({super.key, required this.provider, required this.request,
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
      // With reduced motion Image can stop listening after the first frame.
      // Re-resolving here could start a second load. Borrow the displayed
      // image for this synchronous callback, leaving ownership with Image.
      final child = widget.child;
      if (child is RawImage && child.image != null) {
        widget.onDecoded(child.image!);
        return;
      }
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
