enum HomePerformanceProfile {
  economy, balanced, cinematic;

  static HomePerformanceProfile parse(Object? value) =>
      values.firstWhere((profile) => profile.name == value,
          orElse: () => balanced);

  bool get autoplay => this != economy;
  bool get animations => this != economy;
  int get imageWidth => switch (this) {
    economy => 768, balanced => 1280, cinematic => 1920,
  };
  int get preloadCount => this == economy ? 0 : 1;
  Duration get previewLimit => switch (this) {
    economy => Duration.zero,
    balanced => const Duration(seconds: 20),
    cinematic => const Duration(seconds: 30),
  };
}
