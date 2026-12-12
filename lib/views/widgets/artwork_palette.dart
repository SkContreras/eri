import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';

/// A visible destination may tint the desktop chrome without changing Home.
/// Clear only our own tint when another destination covers or replaces us.
class ArtworkTint {
  SameeriPalette? _published;
  PaletteController? _shell;
  bool _disposed = false;

  void show(SameeriPalette? next) {
    if (_disposed || identical(next, _published)) return;
    _published = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !identical(next, _published) ||
          !Get.isRegistered<PaletteController>()) return;
      _shell ??= Get.find<PaletteController>();
      _shell!.showArtwork(this, next);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void dispose() {
    _disposed = true;
    final shell = _shell;
    if (shell != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => shell.showArtwork(this, null));
    }
  }
}

/// Sample the image already displayed by the view. The small, per-route cache
/// also covers returning to an earlier season without retaining image handles.
mixin ArtworkPalette<T extends StatefulWidget> on State<T> {
  final _cache = DiscoverPaletteCache(capacity: 8, maxPending: 3);
  String? _artKey;
  DiscoverLight? _lastLight;
  SameeriPalette? _local;
  final _tint = ArtworkTint();
  bool _artVisible = false;
  int _revision = 0;
  int get paletteRevision => _revision;
  late SameeriPalette colors;

  void useArtwork(String? key, {bool tintShell = true, BuildContext? scope}) {
    final host = scope ?? context;
    final visible = TickerMode.valuesOf(host).enabled &&
        (ModalRoute.isCurrentOf(host) ?? true);
    if (_artKey != key || visible != _artVisible) {
      _artVisible = visible;
      _artKey = key;
      _revision++;
      _cache.cancelPending();
    }
    final light = key == null ? null : _cache.lookup(key);
    if (light != _lastLight) {
      _lastLight = light;
      _local = light == null ? null :
          SameeriPalette.fromArtwork(light.accent, light.alternate);
    }
    colors = _local ?? SameeriPalette.inherited(host);
    _tint.show(visible && tintShell ? _local : null);
  }

  ValueChanged<ui.Image>? get sampleArtwork {
    final key = _artKey;
    if (!_artVisible || key == null || _local != null) return null;
    final revision = _revision;
    return (image) async {
      if (!mounted || revision != _revision) return;
      final light = await _cache.request(key, image);
      if (!mounted || revision != _revision || light == null || light == _lastLight) return;
      setState(() {});
    };
  }

  @override
  void dispose() {
    _cache.dispose();
    _tint.dispose();
    super.dispose();
  }
}
