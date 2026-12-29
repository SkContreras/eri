import 'package:flutter/material.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/cover.dart';

/// Source headers belong to the extension's own image, never to TMDB.
abstract final class DetailArtwork {
  static Cover background(ExtensionDetail? source, String? backdrop) {
    final url = DetailWork.image(backdrop, size: 'w1280');
    return Cover(
      alt: source?.title ?? '',
      url: url ?? source?.cover,
      noText: true,
      headers: url == null ? source?.headers : null,
    );
  }

  static Widget portrait(String? path, double diameter) {
    final url = DetailWork.image(path, size: 'w185');
    const fallback = Center(child: Icon(Icons.person_outline));
    return ClipOval(
      child: SizedBox.square(
        dimension: diameter,
        child: url == null
            ? fallback
            : CacheNetWorkImagePic(url, fallback: fallback),
      ),
    );
  }

  static List<String> backdrops(TMDBDetail? detail) {
    if (detail == null) return const [];
    final primary = detail.backdrop?.trim();
    return <String>{
      if (primary != null && DetailWork.isImagePath(primary)) primary,
      ...detail.images.map((path) => path.trim()).where(DetailWork.isImagePath),
    }.toList(growable: false);
  }
}

class DetailBackdropStrip extends StatelessWidget {
  const DetailBackdropStrip({
    super.key,
    required this.paths,
    required this.height,
  });

  final List<String> paths;
  final double height;

  @override
  Widget build(BuildContext context) {
    // Reserve space even while the image is still loading. Zero-width
    // placeholders cause a horizontal viewport to request the entire list.
    final width = height * 16 / 9;
    final pixels = width * MediaQuery.devicePixelRatioOf(context);
    final size = pixels <= 300
        ? 'w300'
        : pixels <= 780
        ? 'w780'
        : 'w1280';
    return SizedBox(
      height: height,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemExtent: width + 8,
        itemCount: paths.length,
        itemBuilder: (context, index) {
          final path = paths[index];
          final preview = DetailWork.image(path, size: size);
          if (preview == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: CacheNetWorkImagePic(
                preview,
                fullScreenUrl: DetailWork.image(path, size: 'original'),
              ),
            ),
          );
        },
      ),
    );
  }
}
