import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:jiruhub/utils/public_cover_request.dart';

typedef DiscoverLight = ({Color accent, Color alternate});
typedef DiscoverLightExtractor = Future<DiscoverLight?> Function(ui.Image);

abstract final class DiscoverArtworkColors {
  static const fallback = (accent: Color(0xFFFF82D9), alternate: Color(0xFF78E5FF));
  static const sampleWidth = 32, sampleHeight = 48;

  static String? key(String? url, Map<String, String>? headers) {
    final address = PublicCoverRequest.url(url);
    if (address == null) return null;
    final safe = PublicCoverRequest.headers(address, headers) ?? const <String, String>{};
    final names = safe.keys.toList()..sort();
    return jsonEncode([address, for (final name in names) [name, safe[name]]]);
  }

  static Color _accent(HSLColor color) => color
    .withSaturation(color.saturation.clamp(.58, .90).toDouble())
    .withLightness(color.lightness.clamp(.55, .69).toDouble()).toColor();

  /// Quantize the small RGBA sample, weighting frequent saturated colors.
  /// Dark/white/transparent pixels never create a neon tint by themselves.
  static DiscoverLight? fromPixels(Uint8List bytes) {
    final bins = <int, ({double weight, double r, double g, double b})>{};
    for (var i = 0; i + 3 < bytes.length; i += 4) {
      if (bytes[i + 3] < 224) continue;
      final r = bytes[i], g = bytes[i+1], b = bytes[i+2];
      final hsl = HSLColor.fromColor(Color.fromARGB(255, r, g, b));
      if (hsl.saturation < .22 || hsl.lightness < .12 || hsl.lightness > .88) continue;
      final key = (r >> 5) * 64 + (g >> 5) * 8 + (b >> 5);
      final weight = .35 + hsl.saturation;
      final old = bins[key];
      bins[key] = (weight: (old?.weight ?? 0.0) + weight,
        r: (old?.r ?? 0.0) + r * weight, g: (old?.g ?? 0.0) + g * weight,
        b: (old?.b ?? 0.0) + b * weight);
    }
    if (bins.isEmpty) return null;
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
    secondary ??= main.withHue((main.hue + 140) % 360);
    return (accent: _accent(main), alternate: _accent(secondary));
  }

  static Future<DiscoverLight?> extract(ui.Image image) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      const Rect.fromLTWH(0, 0, 32, 48),
      Paint()..filterQuality = FilterQuality.low);
    final picture = recorder.endRecording();
    ui.Image? sample;
    try {
      sample = await picture.toImage(sampleWidth, sampleHeight);
      final data = await sample.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data == null ? null : fromPixels(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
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
  DiscoverPaletteCache({DiscoverLightExtractor? extractor,
    int capacity = 96, int maxPending = 32})
    : assert(capacity >= 0), assert(maxPending >= 0),
      _capacity = capacity, _maxPending = maxPending,
      _extract = extractor ?? DiscoverArtworkColors.extract;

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
  final DiscoverLightExtractor _extract;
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
    if (!_colors.containsKey(key)) return null;
    final hit = _colors.remove(key);
    _colors[key] = hit;
    return hit;
  }

  Future<DiscoverLight?> request(String key, ui.Image image) {
    if (_closed || capacity == 0 || maxPending == 0) return Future.value(null);
    if (_colors.containsKey(key)) return Future.value(lookup(key));
    final pending = _pending[key];
    if (pending != null) return pending.result.future;
    if (pendingCount >= maxPending) return Future.value(null);
    final job = _PaletteJob(key, image.clone());
    _pending[key] = job;
    _queue.addLast(job);
    if (!_running) {
      _running = true;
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
          light = await _extract(job.image);
        } catch (_) {
          // Missing or unusable colors never interrupt image rendering.
        } finally {
          job.image.dispose();
          _activeJob = null;
        }
        if (!_closed && epoch == _epoch) {
          _colors[job.key] = light;
          while (_colors.length > capacity) { _colors.remove(_colors.keys.first); }
        } else {
          light = null;
        }
        if (identical(_pending[job.key], job)) _pending.remove(job.key);
        if (!job.result.isCompleted) job.result.complete(light);
      }
    } finally {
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

/// Local to Discover. Hover wins over keyboard focus; both restore the
/// default light on exit. Deferred notification avoids rebuilds during layout.
class DiscoverAmbientController extends ValueNotifier<DiscoverLight> {
  DiscoverAmbientController() : super(DiscoverArtworkColors.fallback);
  final _active = LinkedHashMap<Object, ({DiscoverLight light, bool hover, bool focus})>();
  bool _scheduled = false, _closed = false;
  DiscoverLight? _idle;

  // Use the first successful artwork color for this catalog session. Hover
  // and focus override it; a new query/category starts with the default.
  void seed(DiscoverLight light) {
    if (_closed || _idle != null) return;
    _idle = light;
    _publish();
  }

  void highlight(Object owner, DiscoverLight light, {required bool hover, required bool focus}) {
    if (_closed) return;
    _active.remove(owner);
    if (hover || focus) _active[owner] = (light: light, hover: hover, focus: focus);
    _publish();
  }

  void remove(Object owner) {
    if (_closed) return;
    if (_active.remove(owner) != null) _publish();
  }

  void reset() {
    if (_closed) return;
    _active.clear();
    _idle = null;
    _publish();
  }

  void _publish() {
    if (_closed || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (_closed) return;
      final rows = _active.values.toList().reversed;
      final hovered = rows.where((entry) => entry.hover).firstOrNull;
      final focused = rows.where((entry) => entry.focus).firstOrNull;
      value = (hovered ?? focused)?.light ?? _idle ?? DiscoverArtworkColors.fallback;
    });
  }

  @override
  void dispose() {
    _closed = true;
    _active.clear();
    super.dispose();
  }
}
