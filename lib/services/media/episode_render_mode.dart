/// Preferences for video acceleration in the desktop episode player.
enum EpisodeRenderMode {
  auto,
  hardware,
  software;

  static EpisodeRenderMode fromSetting(Object? value) =>
      EpisodeRenderMode.values.firstWhere(
        (mode) => mode.name == value,
        orElse: () => EpisodeRenderMode.auto,
      );

  /// Linux tries EGL with a copy-back decoder so frames remain usable if
  /// the native plugin falls back to a software texture. Windows keeps its
  /// software default and lets MediaKit choose the decoder in Hardware mode.
  ({bool hardware, String? hwdec}) desktopConfiguration({required bool isLinux}) {
    final accelerated = this == EpisodeRenderMode.hardware ||
        (isLinux && this == EpisodeRenderMode.auto);
    if (!accelerated) return (hardware: false, hwdec: 'no');
    return (hardware: true, hwdec: isLinux ? 'auto-copy' : null);
  }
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
