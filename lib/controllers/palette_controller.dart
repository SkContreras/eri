import 'dart:ui' as ui;
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:get/get.dart';
import 'package:jiruhub/theme/artwork_colors.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

class PaletteController extends GetxController {
  final palette = SameeriPalette.fallback.obs;
  final _overlay = Rxn<SameeriPalette>();
  Object? _owner;
  SameeriPalette get chrome => Appearance.shared.palette ?? _overlay.value ?? palette.value;
  SameeriPalette get current => Appearance.shared.palette ?? palette.value;

  void showArtwork(Object owner, SameeriPalette? colors) {
    if (colors == null && !identical(_owner, owner)) return;
    _owner = colors == null ? null : owner;
    _overlay.value = colors;
  }

  final _cache = DiscoverPaletteCache(capacity: 64, maxPending: 2);
  String? _title, _image;
  int _generation = 0;
  bool _sampled = false;

  void selectFeatured(String title, String? image) {
    if (title == _title && image == _image) return;
    _generation++;
    _cache.cancelPending();
    _title = title;
    _image = image;
    final light = image == null ? null : _cache.lookup(image);
    _sampled = light != null;
    palette.value = light == null
        ? SameeriPalette.forTitle(title)
        : SameeriPalette.fromArtwork(light.accent, light.alternate);
  }

  /// HeroArtwork lends its already decoded frame. A slow image can never
  /// replace the palette of a newer carousel selection.
  Future<void> sampleFeatured(String title, String image, ui.Image frame) async {
    if (_sampled || title != _title || image != _image) return;
    final generation = _generation;
    final light = await _cache.request(image, frame);
    if (generation != _generation || light == null || _sampled) return;
    _sampled = true;
    palette.value = SameeriPalette.fromArtwork(light.accent, light.alternate);
  }

  @override
  void onClose() {
    _generation++;
    _cache.dispose();
    super.onClose();
  }
}
