import 'dart:ui' as ui;
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:get/get.dart';
import 'package:jiruhub/theme/artwork_colors.dart';
import 'package:jiruhub/theme/cached_banner_colors.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

class PaletteController extends GetxController {
  PaletteController({
    VanguardGuard? guard,
    this.readBanner = CachedBannerColors.read,
  }) : _guard = guard ?? VanguardGuard.shared;

  final VanguardGuard _guard;
  final Future<DiscoverLight?> Function(String key, double aspect) readBanner;
  static const _neutral = SameeriPalette(
    background: ui.Color(0xff11141a),
    surface: ui.Color(0xff20242c),
    accent: ui.Color(0xffc4cad6),
    accentSoft: ui.Color(0xffe2e5ea),
    accentAlt: ui.Color(0xffabb6c7),
  );
  final palette = SameeriPalette.fallback.obs;
  final _overlay = Rxn<SameeriPalette>();
  Object? _owner;
  SameeriPalette get chrome =>
      Appearance.shared.palette ?? _overlay.value ?? palette.value;
  SameeriPalette get current => Appearance.shared.palette ?? palette.value;

  // Keep only colors, so the player can reuse the detail artwork after
  // navigation hides its route. Never retain a cover image or its URL.
  final _recent = <String, SameeriPalette>{};

  SameeriPalette episodeColors(String title, String aniListId) {
    final id = int.tryParse(aniListId);
    final key = id != null && id > 0 ? 'anilist:$id' : 'title:$title';
    return Appearance.shared.palette ?? _recent[key] ?? SameeriPalette.forTitle(key);
  }

  void showArtwork(Object owner, SameeriPalette? colors, {String? identity}) {
    if (colors != null && identity != null) {
      _recent.remove(identity);
      _recent[identity] = colors;
      if (_recent.length > 24) _recent.remove(_recent.keys.first);
    }
    if (colors == null && !identical(_owner, owner)) return;
    _owner = colors == null ? null : owner;
    _overlay.value = colors;
  }

  late final _cache = DiscoverPaletteCache(
    capacity: 64,
    maxPending: 2,
    guard: _guard,
    extractor: (image) => DiscoverArtworkColors.extract(
      image,
      bannerAspect: _aspect,
      cancelled: () => _guard.protected,
    ),
  );
  double _aspect = 2;
  Future<DiscoverLight?> _worker = Future.value(null);
  String? _title, _image;
  int _generation = 0;
  bool _sampled = false, _sampling = false;

  void selectFeatured(String title, String? image) {
    if (title == _title && image == _image) return;
    _generation++;
    _cache.cancelPending();
    _title = title;
    _image = image;
    final light = image == null ? null : _cache.lookup(image);
    _sampling = false;
    _sampled = light != null;
    palette.value = light == null
        ? _neutral
        : SameeriPalette.fromArtwork(light.accent, light.alternate);
  }

  /// HeroArtwork lends its already decoded frame. A slow image can never
  /// replace the palette of a newer carousel selection.
  Future<void> sampleFeatured(
    String title,
    String image,
    ui.Image? frame, {
    double aspect = 2,
  }) async {
    if (_sampled || _sampling || title != _title || image != _image) return;
    final generation = _generation;
    _sampling = true;
    _aspect = aspect;
    try {
      DiscoverLight? light;
      if (frame != null && !_guard.protected) {
        light = await _cache.request(image, frame);
      }
      if (generation != _generation) return;
      if (light == null && (frame == null || _guard.protected)) {
        // Serialize CPU decoding and skip superseded carousel entries.
        _worker = _worker.then((_) async {
          if (generation != _generation) return null;
          try {
            return await readBanner(image, aspect);
          } catch (_) {
            return null;
          }
        });
        light = await _worker;
        if (generation != _generation || light == null) return;
        _cache.remember(image, light);
      }
      if (light == null) return;
      _sampled = true;
      palette.value = SameeriPalette.fromArtwork(light.accent, light.alternate);
    } finally {
      if (generation == _generation) _sampling = false;
    }
  }

  @override
  void onClose() {
    _generation++;
    _cache.dispose();
    super.onClose();
  }
}
