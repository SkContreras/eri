import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';
import 'package:extended_image/extended_image.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/utils/image_request_identity.dart';
import 'package:jiruhub/data/services/image_disk_cache.dart';
import 'package:jiruhub/models/extension.dart';
import 'official_anime_structure.dart';

/// 64 horizontal differences from a 9x8 thumbnail. Images stay on device.
abstract final class DetailCoverHash {
  static int? hash(List<int> pixels) {
    if (pixels.length != 72) return null;
    var bits = 0, edges = 0;
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        final i = y * 9 + x;
        final diff = pixels[i] - pixels[i + 1];
        if (diff.abs() >= 8) edges++;
        bits = (bits << 1) | (diff > 0 ? 1 : 0);
      }
    }
    return edges < 10 ? null : bits;
  }

  static int? closest(int? source, List<int?> covers) {
    if (source == null ||
        covers.length < 2 ||
        covers.length > 3 ||
        covers.contains(null))
      return null;
    final distances = [for (final c in covers) unsignedDistance(c! ^ source)];
    final sorted = distances.toList()..sort();
    return sorted.first <= 6 && sorted[1] - sorted.first >= 10
        ? distances.indexOf(sorted.first)
        : null;
  }

  static int unsignedDistance(int value) {
    var n = 0;
    for (var i = 0; i < 64; i++) {
      n += value & 1;
      value = value >>> 1;
    }
    return n;
  }

  static Future<int?> _read(String? raw, {Map<String, String>? headers}) async {
    final url = PublicCoverRequest.url(raw);
    if (url == null || !url.startsWith('https://')) return null;
    final safe = PublicCoverRequest.headers(url, headers);
    final provider = ExtendedNetworkImageProvider(
      url,
      headers: safe,
      cache: true,
      cacheKey: ImageDiskCache.requested(imageRequestCacheKey(url, safe)),
      retries: 0,
      timeLimit: const Duration(seconds: 3),
    );
    final stream = ResizeImage(
      provider,
      width: 9,
      height: 8,
    ).resolve(ImageConfiguration.empty);
    final done = Completer<int?>();
    final listener = ImageStreamListener(
      (image, _) async {
        try {
          final data = await image.image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (data == null || data.lengthInBytes != 288) return;
          final gray = [
            for (int i = 0; i < 288; i += 4)
              (299 * data.getUint8(i) +
                      587 * data.getUint8(i + 1) +
                      114 * data.getUint8(i + 2)) ~/
                  1000,
          ];
          if (!done.isCompleted) done.complete(hash(gray));
        } catch (_) {
          // A failed or unsupported image is never positive evidence.
        } finally {
          image.dispose();
          if (!done.isCompleted) done.complete(null);
        }
      },
      onError: (Object error, StackTrace? stack) {
        if (!done.isCompleted) done.complete(null);
      },
    );
    try {
      stream.addListener(listener);
      return await done.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
    } finally {
      stream.removeListener(listener);
    }
  }

  static Future<int?> match(
    ExtensionDetail detail,
    List<OfficialInstallment> rows,
  ) async {
    if (rows.length < 2 ||
        rows.length > 3 ||
        detail.cover == null ||
        rows.any((r) => r.cover == null))
      return null;
    try {
      final hashes = await Future.wait([
        _read(detail.cover, headers: detail.headers),
        for (final r in rows) _read(r.cover),
      ]);
      final index = closest(hashes.first, hashes.skip(1).toList());
      return index == null ? null : rows[index].id;
    } catch (_) {
      return null;
    }
  }
}
