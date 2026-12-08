/// Linux episode texture-rendering policy. This does not change decoding.
enum EpisodeRenderMode {
  auto,
  hardware,
  software;

  static EpisodeRenderMode fromSetting(Object? value) =>
      EpisodeRenderMode.values.firstWhere(
        (mode) => mode.name == value,
        orElse: () => EpisodeRenderMode.auto,
      );

  /// Auto is intentionally conservative during the EGL migration: the
  /// software path was validated on the affected machine, hardware was not.
  /// The native plugin may still fall back if a hardware request fails.
  bool get requestHardware => this == EpisodeRenderMode.hardware;
}

/// Explicit diagnostic override, then the old software flag, then settings.
/// Invalid overrides do not replace a valid persisted preference.
EpisodeRenderMode resolveEpisodeRenderMode({
  required Object? saved,
  Map<String, String> environment = const {},
}) {
  final override = environment['SAMEERI_EPISODE_RENDER_MODE'];
  for (final mode in EpisodeRenderMode.values) {
    if (mode.name == override) return mode;
  }
  if (environment['SAMEERI_EPISODE_SOFTWARE_RENDER'] == '1') {
    return EpisodeRenderMode.software;
  }
  return EpisodeRenderMode.fromSetting(saved);
}
