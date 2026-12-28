import 'package:flutter/widgets.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Per-player measurements, independent of the native texture being resized.
/// Only the attached session listens, and it coalesces changes outside layout.
class EpisodeViewport {
  Size? _pixels;
  Size? _screen;
  BoxFit _fit = BoxFit.contain;
  VoidCallback? onChanged;
  VoidCallback? onCompare;
  VoidCallback? onQuickCompare;
  final comparison =
      ValueNotifier<
        ({bool original, String effect, double? renderMs, int? dropped})?
      >(null);
  bool get showingOriginal => comparison.value?.original ?? false;

  void compare() {
    final toggle = onQuickCompare;
    if (toggle != null) {
      toggle();
      return;
    }
    setOriginal(!showingOriginal);
    if (comparison.value != null) onCompare?.call();
  }

  void setOriginal(bool original) {
    final current = comparison.value;
    if (current == null || onCompare == null || original == current.original) return;
    comparison.value = (
      original: original,
      effect: current.effect,
      renderMs: null,
      dropped: null,
    );
  }

  void setEffect(String name) {
    comparison.value = (
      original: showingOriginal,
      effect: name,
      renderMs: null,
      dropped: null,
    );
  }

  void reportPerformance(double? renderMs, int? dropped) {
    final current = comparison.value;
    if (current == null || current.original) return;
    comparison.value = (
      original: false,
      effect: current.effect,
      renderMs: renderMs,
      dropped: dropped,
    );
  }

  bool get ready => _pixels != null;

  void report(Size logical, double dpr, BoxFit fit, {Size? screen}) {
    if (logical.isEmpty || !logical.isFinite || !dpr.isFinite || dpr <= 0) {
      return;
    }
    final pixels = logical * dpr;
    if (_pixels == pixels && _fit == fit && _screen == screen) return;
    _pixels = pixels;
    _screen = screen;
    _fit = fit;
    onChanged?.call();
  }

  Size? bounds(Size input, Size? fallbackScreen) {
    final pixels = _pixels;
    if (pixels == null) return null;
    // Cover crops the source. Size the whole frame, including the crop.
    // Fill stretches the axes independently in Flutter. Preserve aspect in mpv.
    final fit = _fit == BoxFit.fill ? BoxFit.cover : _fit;
    final fitted = applyBoxFit(fit, input, pixels);
    if (fitted.source.isEmpty) return null;
    final full = input * (fitted.destination.width / fitted.source.width);
    final screen = _screen ?? fallbackScreen;
    if (screen == null || screen.isEmpty || !screen.isFinite) return full;
    return Size(
      full.width.clamp(0.0, screen.width).toDouble(),
      full.height.clamp(0.0, screen.height).toDouble(),
    );
  }
}

/// Measure the available space, never the ID or dimensions of the last frame.
class EpisodeVideoSurface extends StatelessWidget {
  const EpisodeVideoSurface({
    super.key,
    required this.viewport,
    required this.child,
  });

  final EpisodeViewport viewport;
  final Video child;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final display = View.of(context).display.size;
    return LayoutBuilder(
      builder: (_, constraints) {
        viewport.report(constraints.biggest, dpr, child.fit, screen: display);
        return child;
      },
    );
  }
}
