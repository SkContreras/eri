import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:jiruhub/data/services/image_disk_cache.dart';
import 'package:jiruhub/theme/artwork_colors.dart';

/// The provider has finished writing this banner before the decoded-frame
/// callback. In compatibility mode use the encoded file, never the texture.
abstract final class CachedBannerColors {
  static Future<DiscoverLight?> read(String key, double aspect) async {
    try {
      final path = await ImageDiskCache.cachedPath(key);
      if (path == null) return null;
      final pixels = await Isolate.run(
        () => _sample(path, aspect),
        debugName: 'Eri banner colors',
      );
      if (pixels == null) return null;
      return DiscoverArtworkColors.fromPixels(
        pixels,
        minPixels: 12,
        featured: true,
      );
    } catch (_) {
      // Cache eviction, unsupported encodings or a damaged file are harmless.
      return null;
    }
  }

  static Uint8List? _sample(String path, double aspect) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final input = File(path).openSync();
    final Uint8List bytes;
    try {
      final length = input.lengthSync();
      if (length < 12 || length > 6 * 1024 * 1024) return null;
      bytes = input.readSync(length);
    } finally {
      input.closeSync();
    }
    final img.Decoder? decoder = switch (bytes.first) {
      0xff => img.JpegDecoder(),
      0x89 => img.PngDecoder(),
      0x52 => img.WebPDecoder(),
      _ => null,
    };
    if (decoder == null) return null;
    final info = decoder.startDecode(bytes);
    if (info == null ||
        info.width < 1 ||
        info.height < 1 ||
        info.width > 4096 ||
        info.height > 4096 ||
        info.width * info.height > 4096 * 2160 ||
        info.numFrames > 1) {
      return null;
    }
    final image = decoder.decodeFrame(0);
    if (image == null) return null;
    final rect = DiscoverArtworkColors.bannerRegion(
      image.width,
      image.height,
      aspect,
    );
    const w = DiscoverArtworkColors.sampleWidth;
    const h = DiscoverArtworkColors.sampleHeight;
    final sample = Uint8List(w * h * 4);
    var i = 0;
    for (var y = 0; y < h; y++) {
      final sy = (rect.top + (y + .5) * rect.height / h).floor();
      for (var x = 0; x < w; x++) {
        final sx = (rect.left + (x + .5) * rect.width / w).floor();
        final pixel = image.getPixel(sx, sy);
        sample[i++] = (pixel.rNormalized * 255).round();
        sample[i++] = (pixel.gNormalized * 255).round();
        sample[i++] = (pixel.bNormalized * 255).round();
        sample[i++] = (pixel.aNormalized * 255).round();
      }
    }
    return sample;
  }
}
