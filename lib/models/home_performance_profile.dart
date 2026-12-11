enum HomePerformanceProfile {
  economy, balanced, cinematic;

  static HomePerformanceProfile parse(Object? value) =>
      values.firstWhere((profile) => profile.name == value,
          orElse: () => balanced);

  bool get autoplay => this != economy;
  int get maxPreviewPlayers => this == economy ? 0 : 1;
  bool get previewStartsMuted => false;
  bool get animations => this != economy;
  int get imageWidth => switch (this) {
    economy => 768, balanced => 1280, cinematic => 1920,
  };
  int get preloadCount => this == economy ? 0 : 1;
  Duration get previewDelay => const Duration(seconds: 3);
  Duration get previewSetupTimeout => const Duration(seconds: 18);
  Duration get previewLoadTimeout => const Duration(seconds: 14);
  Duration get previewStartTimeout => const Duration(seconds: 12);
  Duration get previewBufferTimeout => const Duration(seconds: 8);
  Duration get previewResolveTimeout => const Duration(seconds: 8);
  static const previewResolverMargin = Duration(milliseconds: 250);

  Duration remainingPreviewResolveTime(Duration elapsed) {
    final remaining = previewResolveTimeout - elapsed;
    return remaining.isNegative ? Duration.zero : remaining;
  }

  /// Leaves time for the controller to receive and handle partial results.
  Duration previewResolverBudget(Duration elapsed) =>
      remainingPreviewResolveTime(elapsed + previewResolverMargin);

  Duration get previewWatchdog => previewDelay + previewResolveTimeout +
      previewSetupTimeout + previewLoadTimeout + previewStartTimeout +
      previewLimit + const Duration(seconds: 10);
  Duration get previewLimit => switch (this) {
    economy => Duration.zero,
    balanced => const Duration(seconds: 20),
    cinematic => const Duration(seconds: 30),
  };
}
