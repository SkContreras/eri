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

  /// Auto uses the software texture path for desktop compatibility.
  /// The native plugin may fall back to software if a hardware request fails.
  bool get requestHardware => this == EpisodeRenderMode.hardware;

  /// Choose a supported copy-back decoder (e.g. VA-API or NVDEC), keeping frames
  /// compatible with the software texture fallback. mpv falls back to CPU
  /// decoding when no supported hardware decoder is available.
  String get linuxHwdec => requestHardware ? 'auto-copy' : 'no';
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
