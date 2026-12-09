import 'package:flutter/widgets.dart';
import 'package:jiruhub/models/home_performance_profile.dart';

/// The existing persisted HomePerformanceProfile also governs Discover.
/// Caps refer to decoded thumbnails, not the entire process/GPU allocation.
enum DiscoverEffects {
  economy, balanced, cinematic;

  static DiscoverEffects fromProfile(HomePerformanceProfile profile) =>
      values.byName(profile.name);

  bool get dynamicLighting => this != economy;
  bool get fullLighting => this == cinematic;
  bool get shadows => this != economy;
  int get paletteCapacity => switch (this) {
    economy => 0, balanced => 64, cinematic => 96,
  };
  int get maxPendingPalettes => switch (this) {
    economy => 0, balanced => 12, cinematic => 32,
  };
  int get thumbnailWidth => switch (this) {
    economy => 256, balanced => 320, cinematic => 384,
  };
  int get thumbnailHeight => switch (this) {
    economy => 384, balanced => 512, cinematic => 576,
  };
  double get cacheExtent => switch (this) {
    economy => 100, balanced => 220, cinematic => 220,
  };
  double get zoom => switch (this) {
    economy => 1, balanced => 1.028, cinematic => 1.04,
  };
  Duration get ambientDuration => switch (this) {
    economy => Duration.zero,
    balanced => const Duration(milliseconds: 240),
    cinematic => const Duration(milliseconds: 420),
  };
}

/// Local scope: no global image cache eviction or changes to full-size covers.
/// Outside Discover retain the historic decoder limits and interaction styling.
class DiscoverEffectsScope extends InheritedWidget {
  const DiscoverEffectsScope({super.key, required this.effects,
    required this.active, required this.animations, required super.child});
  final DiscoverEffects effects;
  final bool active, animations;

  static DiscoverEffectsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DiscoverEffectsScope>();

  @override
  bool updateShouldNotify(DiscoverEffectsScope oldWidget) =>
      effects != oldWidget.effects || active != oldWidget.active ||
      animations != oldWidget.animations;
}
