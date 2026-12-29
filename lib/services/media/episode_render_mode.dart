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

  /// Copy-back keeps decoded frames usable if a GPU texture is unavailable.
  /// Explicit Hardware on Windows still uses media_kit's native default.
  ({bool hardware, String? hwdec}) desktopConfiguration({
    required bool isLinux,
    required bool? windowsHasHardware,
  }) {
    if (this == EpisodeRenderMode.software ||
        (this == EpisodeRenderMode.auto &&
            !isLinux &&
            windowsHasHardware != true)) {
      return (hardware: false, hwdec: 'no');
    }
    final copyBack = isLinux || this == EpisodeRenderMode.auto;
    return (hardware: true, hwdec: copyBack ? 'auto-copy' : null);
  }
}

/// Compatibility takes precedence over both diagnostics and saved settings.
/// Invalid overrides do not replace a valid persisted preference.
EpisodeRenderMode resolveEpisodeRenderMode({
  required Object? saved,
  Map<String, String> environment = const {},
  bool requireSoftware = false,
}) {
  if (requireSoftware) return EpisodeRenderMode.software;
  final override = environment['SAMEERI_EPISODE_RENDER_MODE'];
  for (final mode in EpisodeRenderMode.values) {
    if (mode.name == override) return mode;
  }
  if (environment['SAMEERI_EPISODE_SOFTWARE_RENDER'] == '1') {
    return EpisodeRenderMode.software;
  }
  return EpisodeRenderMode.fromSetting(saved);
}
