import 'dart:ui' as ui;
import 'package:jiruhub/services/accounts/appearance.dart';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/theme/artwork_colors.dart';

/// A visible destination may tint the desktop chrome without changing Home.
/// Clear only our own tint when another destination covers or replaces us.
class ArtworkTint {
  SameeriPalette? _published;
  PaletteController? _shell;
  bool _disposed = false;

  void show(SameeriPalette? next, {String? identity}) {
    if (_disposed || identical(next, _published)) return;
    _published = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !identical(next, _published) ||
          !Get.isRegistered<PaletteController>()) return;
      _shell ??= Get.find<PaletteController>();
      _shell!.showArtwork(this, next, identity: identity);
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
  final _cache = DiscoverPaletteCache(capacity: 8, maxPending: 3, shareArtwork: true);
  String? _artKey;
  DiscoverLight? _lastLight;
  SameeriPalette? _local, _fallback;
  String? _identity;
  final _tint = ArtworkTint();
  bool _artVisible = false;
  int _revision = 0;
  int get paletteRevision => _revision;
  late SameeriPalette colors;

  void _setArtwork(String? key, bool visible) {
    if (_artKey == key && _artVisible == visible) return;
    _artVisible = visible;
    _artKey = key;
    _revision++;
    _cache.cancelPending();
  }

  /// Retained pages may skip building their content while offstage.
  void hideArtwork() {
    _setArtwork(_artKey, false);
    _tint.show(null);
  }

  void useArtwork(String? key, {
    String? identity,
    SameeriPalette? live,
    bool tintShell = true,
    BuildContext? scope,
  }) {
    if (identity != _identity) {
      _identity = identity;
      _fallback = identity == null ? null : SameeriPalette.forTitle(identity);
    }
    final host = scope ?? context;
    final visible = TickerMode.valuesOf(host).enabled &&
        (ModalRoute.isCurrentOf(host) ?? true);
    _setArtwork(key, visible);
    final light = key == null ? null : _cache.lookup(key);
    if (light != _lastLight) {
      _lastLight = light;
      _local = light == null ? null :
          SameeriPalette.fromArtwork(light.accent, light.alternate);
    }
    final active = live ?? _local ?? _fallback;
    colors = Appearance.shared.palette ?? active ?? SameeriPalette.inherited(host);
    _tint.show(visible && tintShell ? active : null, identity: identity);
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
