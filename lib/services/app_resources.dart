import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/thumbnail_reuse.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';

/// Budgets for disposable work only. User-selected media quality and network
/// concurrency stay independent of the number of logical processors.
class ResourceBudget {
  const ResourceBudget(this.imageMiB, this.workers);
  final int imageMiB;
  final int workers;

  factory ResourceBudget.forDevice({
    required int processors,
    int? memoryMiB,
    bool lowRam = false,
  }) {
    final ram = memoryMiB != null && memoryMiB > 0 ? memoryMiB : null;
    final small = lowRam || (ram != null && ram <= 4096);
    final medium = ram != null && ram <= 8192;
    final images = small
        ? 24
        : medium
        ? 48
        : (ram != null && ram >= 16384)
        ? 100
        : 72;
    return ResourceBudget(images, small || processors < 4 ? 1 : 2);
  }

  static int? linuxMiB(String info) {
    final value = RegExp(
      r'^MemTotal:\s+(\d+)\s+kB\s*$',
      multiLine: true,
    ).firstMatch(info)?.group(1);
    final kib = value == null ? null : int.tryParse(value);
    return kib == null || kib < 1024 ? null : kib ~/ 1024;
  }

  static Future<int?> linuxMemory() async {
    if (!Platform.isLinux) return null;
    try {
      return linuxMiB(await File('/proc/meminfo').readAsString());
    } on FileSystemException {
      return null;
    }
  }
}

bool appVisible(AppLifecycleState? state) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    state == AppLifecycleState.inactive;

/// Short focus changes (including an embedded browser) are not a hide event.
/// A real memory warning takes precedence over every visibility transition.
class AppResources with WidgetsBindingObserver {
  AppResources(
    this.budget, {
    ImageCache? images,
    ExtensionParsePool? pool,
    this.memoryLow,
  }) : _images = images ?? PaintingBinding.instance.imageCache,
       _pool = pool ?? ExtensionParsePool.shared;
  final ResourceBudget budget;
  // null means that no native reading is available. Keep Flutter's
  // memory-pressure observer working independently of platform polling.
  final bool? Function(bool restricted)? memoryLow;
  final ImageCache _images;
  final ExtensionParsePool _pool;
  late final int _originalBytes = _images.maximumSizeBytes;
  late final int _originalWorkers = _pool.scheduler.concurrency;
  Timer? _hide, _recover, _monitor;
  bool _active = false, _hidden = false, _pressure = false;

  void start() {
    if (_active) return;
    _active = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    if (isTvEdition) PlaybackIsolation.shared.addListener(_apply);
    _apply();
    final state = binding.lifecycleState;
    if (state != null) didChangeAppLifecycleState(state);
    if (memoryLow != null) {
      _sampleMemory();
      _monitor = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _sampleMemory(),
      );
    }
  }

  void _sampleMemory() {
    if (memoryLow?.call(_pressure) == true) {
      if (_pressure) {
        _scheduleRecovery();
      } else {
        didHaveMemoryPressure();
      }
    }
  }

  void _apply() {
    final playing = isTvEdition && PlaybackIsolation.shared.episodeReserved;
    final restricted = _pressure || _hidden || playing;
    final mib = restricted
        ? math.min(16, budget.imageMiB ~/ 3)
        : budget.imageMiB;
    _images.maximumSizeBytes = math.min(_originalBytes, mib * 1024 * 1024);
    // Keep a fraction of the existing cache warm for quick tab returns.
    // Low-memory devices and pressure events always release immediately.
    ThumbnailReuse.of(_images).configure(
      restricted || budget.imageMiB <= 24 ? 0 : _images.maximumSizeBytes ~/ 6,
    );
    _pool.scheduler.setConcurrency(
      restricted ? 1 : math.min(_originalWorkers, budget.workers),
    );
    if (restricted) _pool.closeIdle();
    if (playing) {
      // Evict only disposable responses. The active view still holds its
      // current results, episode list and scroll position.
      CatalogPageCache.shared.clear();
      CatalogDetailCache.shared.clear();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_active) return;
    if (!appVisible(state)) {
      if (!_hidden) {
        _hide ??= Timer(const Duration(seconds: 10), () {
          _hide = null;
          _hidden = true;
          _apply();
        });
      }
    } else {
      _hide?.cancel();
      _hide = null;
      if (_hidden) {
        _hidden = false;
        _apply();
      }
    }
  }

  @override
  void didHaveMemoryPressure() {
    if (!_active) return;
    _pressure = true;
    _recover?.cancel();
    _apply();
    CatalogPageCache.shared.clear();
    CatalogDetailCache.shared.clear();
    _scheduleRecovery();
  }

  void _scheduleRecovery() {
    _recover?.cancel();
    _recover = Timer(const Duration(seconds: 45), () {
      if (memoryLow?.call(true) == true) {
        _scheduleRecovery();
        return;
      }
      _pressure = false;
      _recover = null;
      _apply();
    });
  }

  void dispose() {
    if (!_active) return;
    _active = false;
    if (isTvEdition) PlaybackIsolation.shared.removeListener(_apply);
    WidgetsBinding.instance.removeObserver(this);
    _hide?.cancel();
    _recover?.cancel();
    _monitor?.cancel();
    _hide = _recover = _monitor = null;
    _hidden = _pressure = false;
    ThumbnailReuse.of(_images).configure(0);
    _images.maximumSizeBytes = _originalBytes;
    _pool.scheduler.setConcurrency(_originalWorkers);
    _pool.closeIdle();
  }
}

/// No periodic wakeups for a retained route that the user cannot see.
class VisibleRefresh {
  VisibleRefresh(this.refresh, {this.period = const Duration(minutes: 2)});
  final VoidCallback refresh;
  final Duration period;
  Timer? _timer;
  bool _disposed = false;
  bool get active => _timer != null;
  void show(bool visible) {
    if (_disposed) return;
    if (visible) {
      _timer ??= Timer.periodic(period, (_) => refresh());
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void dispose() {
    show(false);
    _disposed = true;
  }
}
