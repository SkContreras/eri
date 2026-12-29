import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/services/windows_vanguard.dart';

typedef DiscoverLight = ({Color accent, Color alternate});
typedef DiscoverLightExtractor = Future<DiscoverLight?> Function(ui.Image);

abstract final class DiscoverArtworkColors {
  static const fallback = (accent: Color(0xFFFF82D9), alternate: Color(0xFF78E5FF));
  static const sampleWidth = 32, sampleHeight = 48;

  static String? key(String? url, Map<String, String>? headers) =>
      PublicCoverRequest.cacheKey(url, headers);

  static Color _accent(HSLColor color) => color
    .withSaturation(color.saturation.clamp(.58, .90).toDouble())
    .withLightness(color.lightness.clamp(.55, .69).toDouble()).toColor();

  /// Quantize the small RGBA sample, weighting frequent saturated colors.
  /// Dark/white/transparent pixels never create a neon tint by themselves.
  static DiscoverLight? fromPixels(Uint8List bytes, {int minPixels = 1, bool featured = false}) {
    var accepted = 0;
    final bins = <int, ({double weight, double r, double g, double b})>{};
    for (var i = 0; i + 3 < bytes.length; i += 4) {
      if (bytes[i + 3] < 224) continue;
      final r = bytes[i], g = bytes[i+1], b = bytes[i+2];
      final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
      if (hsl.saturation < .22 || hsl.lightness < .12 || hsl.lightness > .88) continue;
      // Group shadows and highlights of the same paint on the banner.
      // Chroma keeps a broad off-white wall from outweighing the artwork.
      final int key;
      final double weight;
      if (featured) {
        weight = (1 - (2 * hsl.lightness - 1).abs()) * hsl.saturation;
        if (weight < .08) continue;
        key = (hsl.hue / 22.5).round() % 16;
      } else {
        weight = .35 + hsl.saturation;
        key = (r >> 5) * 64 + (g >> 5) * 8 + (b >> 5);
      }
      accepted++;
      final old = bins[key];
      bins[key] = (weight: (old?.weight ?? 0.0) + weight,
        r: (old?.r ?? 0.0) + r * weight, g: (old?.g ?? 0.0) + g * weight,
        b: (old?.b ?? 0.0) + b * weight);
    }
    if (bins.isEmpty || accepted < minPixels) return null;
    final ranked = bins.values.toList()..sort((a,b) => b.weight.compareTo(a.weight));
    HSLColor hue(({double weight, double r, double g, double b}) bin) =>
        HSLColor.fromColor(Color.fromARGB(255, (bin.r / bin.weight).round(),
          (bin.g / bin.weight).round(), (bin.b / bin.weight).round()));
    final main = hue(ranked.first);
    double distance(double a, double b) {
      final d = (a-b).abs();
      return d > 180 ? 360-d : d;
    }
    HSLColor? secondary;
    for (final bin in ranked.skip(1)) {
      final candidate = hue(bin);
      if (bin.weight >= ranked.first.weight * .12 &&
          distance(candidate.hue, main.hue) >= 65) {
        secondary = candidate;
        break;
      }
    }
    // A single-color banner should not introduce an unrelated hue in
    // the title, highlights and shell.
    secondary ??= featured ? main.withLightness(.69) : main.withHue((main.hue + 140) % 360);
    return (accent: _accent(main), alternate: _accent(secondary));
  }

  /// The home banner is right-aligned and vertically centered. Many original
  /// banners are over twice as wide as the part the user can actually see.
  static Rect bannerRegion(int width, int height, double aspect) {
    final w = width.toDouble(), h = height.toDouble();
    if (!aspect.isFinite || aspect <= 0) return Rect.fromLTWH(0, 0, w, h);
    if (w > h * aspect) return Rect.fromLTWH(w - h * aspect, 0, h * aspect, h);
    return Rect.fromLTWH(0, (h - w / aspect) / 2, w, w / aspect);
  }

  static Future<DiscoverLight?> extract(ui.Image image, {bool Function()? cancelled, double? bannerAspect}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(image,
      bannerAspect == null ? Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble())
          : bannerRegion(image.width, image.height, bannerAspect),
      const Rect.fromLTWH(0, 0, 32, 48),
      Paint()..filterQuality = FilterQuality.low);
    final picture = recorder.endRecording();
    ui.Image? sample;
    try {
      sample = await picture.toImage(sampleWidth, sampleHeight);
      // Picture creation may finish after the policy or selection changes.
      if (cancelled?.call() ?? false) return null;
      final data = await sample.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data == null ? null : fromPixels(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        featured: bannerAspect != null, minPixels: bannerAspect == null ? 1 : 12);
    } finally {
      sample?.dispose();
      picture.dispose();
    }
  }
}

class _PaletteJob {
  _PaletteJob(this.key, this.image);
  final String key;
  final ui.Image image;
  final result = Completer<DiscoverLight?>();
}

/// Screen-owned LRU of colors, not decoded images. One active sample, a
/// bounded queue of borrowed-image clones, and shared requests for each key.
/// Clones share the existing thumbnail allocation and are always disposed.
class DiscoverPaletteCache {
  // A small cross-route cache for public cover request hashes. It never
  // contains image handles, raw media URLs, user selections or video frames.
  static final _recent = <String, DiscoverLight>{};
  final bool shareArtwork;

  DiscoverPaletteCache({DiscoverLightExtractor? extractor, this.shareArtwork = false,
    VanguardGuard? guard,
    int capacity = 96, int maxPending = 32})
    : assert(capacity >= 0), assert(maxPending >= 0),
      _capacity = capacity, _maxPending = maxPending,
      _guard = guard ?? VanguardGuard.shared, _extract = extractor;

  int _capacity, _maxPending;
  int get capacity => _capacity;
  int get maxPending => _maxPending;

  /// Reuse the same serialized worker across profile and visibility changes.
  /// A native readback already running may finish, but its obsolete result
  /// is discarded and it still occupies the sole extraction slot.
  void configure({required int capacity, required int maxPending}) {
    assert(capacity >= 0 && maxPending >= 0);
    if (_closed || (_capacity == capacity && _maxPending == maxPending)) return;
    cancelPending();
    _capacity = capacity;
    _maxPending = maxPending;
    while (_colors.length > _capacity) { _colors.remove(_colors.keys.first); }
  }
  final VanguardGuard _guard;
  final DiscoverLightExtractor? _extract;
  final _colors = LinkedHashMap<String, DiscoverLight?>();
  final _pending = <String, _PaletteJob>{};
  final _queue = Queue<_PaletteJob>();
  bool _closed = false, _running = false;
  int _epoch = 0;
  int get cachedCount => _colors.length;
  _PaletteJob? _activeJob;
  int get pendingCount {
    final active = _activeJob;
    return _pending.length + (active != null && !identical(_pending[active.key], active) ? 1 : 0);
  }

  DiscoverLight? lookup(String key) {
    if (_closed || capacity == 0) return null;
    if (!_colors.containsKey(key)) {
      if (!shareArtwork) return null;
      final saved = _recent.remove(key);
      if (saved != null) _recent[key] = saved;
      return saved;
    }
    final hit = _colors.remove(key);
    _colors[key] = hit;
    return hit;
  }

  void remember(String key, DiscoverLight light) {
    if (_closed || capacity == 0) return;
    _colors.remove(key);
    _colors[key] = light;
    while (_colors.length > capacity) { _colors.remove(_colors.keys.first); }
  }

  Future<DiscoverLight?> request(String key, ui.Image image) {
    if (_closed || capacity == 0 || maxPending == 0) return Future.value(null);
    final hit = lookup(key);
    if (hit != null || _colors.containsKey(key)) return Future.value(hit);
    // Cached colors and title-based fallbacks stay available, but never
    // clone a frame or start a GPU readback during Windows compatibility.
    if (_guard.protected) return Future.value(null);
    final pending = _pending[key];
    if (pending != null) return pending.result.future;
    if (pendingCount >= maxPending) return Future.value(null);
    final job = _PaletteJob(key, image.clone());
    _pending[key] = job;
    _queue.addLast(job);
    if (!_running) {
      _running = true;
      _guard.addListener(cancelPending);
      scheduleMicrotask(() => unawaited(_drain()));
    }
    return job.result.future;
  }

  Future<void> _drain() async {
    try {
      while (!_closed && _queue.isNotEmpty) {
        final job = _queue.removeFirst();
        _activeJob = job;
        final epoch = _epoch;
        DiscoverLight? light;
        try {
          final extract = _extract;
          light = await (extract != null ? extract(job.image)
              : DiscoverArtworkColors.extract(job.image,
                  cancelled: () => _closed || _epoch != epoch || _guard.protected));
        } catch (_) {
          // Missing or unusable colors never interrupt image rendering.
        } finally {
          job.image.dispose();
          _activeJob = null;
        }
        if (!_closed && epoch == _epoch) {
          _colors[job.key] = light;
          if (shareArtwork && light != null && job.key.startsWith('image-request-v2-')) {
            _recent.remove(job.key);
            _recent[job.key] = light;
            if (_recent.length > 48) _recent.remove(_recent.keys.first);
          }
          while (_colors.length > capacity) { _colors.remove(_colors.keys.first); }
        } else {
          light = null;
        }
        if (identical(_pending[job.key], job)) _pending.remove(job.key);
        if (!job.result.isCompleted) job.result.complete(light);
      }
    } finally {
      _guard.removeListener(cancelPending);
      _running = false;
    }
  }

  /// Drop queued work when the catalog changes; retain only finished colors.
  /// An in-flight readback cannot be interrupted, but may not publish a result.
  void cancelPending() {
    ++_epoch;
    while (_queue.isNotEmpty) {
      final job = _queue.removeFirst();
      job.image.dispose();
      if (!job.result.isCompleted) job.result.complete(null);
    }
    for (final job in _pending.values) {
      if (!job.result.isCompleted) job.result.complete(null);
    }
    _pending.clear();
  }

  void dispose() {
    _closed = true;
    cancelPending();
    _colors.clear();
  }
}
