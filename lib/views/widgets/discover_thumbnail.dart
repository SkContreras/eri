import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';

/// Decode only what a catalog card needs; full-size detail/fullscreen artwork
/// retains the original loader. Bucket sizes prevent new cache keys for every
/// pixel of a window resize, and ResizeImagePolicy.fit preserves aspect ratio.
class DiscoverThumbnail extends StatelessWidget {
  const DiscoverThumbnail({super.key, required this.url, this.headers});
  final String url;
  final Map<String, String>? headers;
  static const maxWidth = 384;
  static const maxHeight = 576;

  static int _bucket(double logical, double ratio, int maximum) {
    final physical = logical.isFinite && logical > 0 && ratio.isFinite && ratio > 0
        ? logical * ratio : maximum.toDouble();
    return ((physical.clamp(64, maximum).toDouble() / 64).ceil() * 64)
        .clamp(64, maximum).toInt();
  }

  static ({int width, int height}) decodeSize(Size size, double ratio) => (
    width: _bucket(size.width, ratio, maxWidth),
    height: _bucket(size.height, ratio, maxHeight),
  );

  static ImageProvider<Object> provider(String url, Map<String, String>? headers,
      Size size, double ratio) {
    final dimensions = decodeSize(size, ratio);
    return ResizeImage(
      ExtendedNetworkImageProvider(url, headers: headers, cache: true),
      width: dimensions.width,
      height: dimensions.height,
      policy: ResizeImagePolicy.fit,
      allowUpscaling: false,
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) return const SizedBox.shrink();
    return Image(
      image: provider(url, headers, constraints.biggest, MediaQuery.devicePixelRatioOf(context)),
      width: double.infinity, height: double.infinity, fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: true,
      errorBuilder: (_, error, stack) => const Center(child: Icon(Icons.broken_image_outlined)),
      frameBuilder: (_, child, frame, synchronous) =>
          synchronous || frame != null ? child : const SizedBox.expand(),
    );
  });
}
