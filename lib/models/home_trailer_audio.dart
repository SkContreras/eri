/// Audio preferences are shared across trailers, independent of episodes.
/// A new installation starts audible at the player's maximum normal volume.
class HomeTrailerAudio {
  const HomeTrailerAudio({this.volume = 100, this.muted = false})
    : assert(volume >= 0 && volume <= 100);

  final int volume;
  final bool muted;

  bool get soundEnabled => !muted && volume > 0;

  // Preserve the player's chosen volume across mute/unmute. A slider at
  // zero needs an audible value only when sound is explicitly re-enabled.
  HomeTrailerAudio withSound(bool enabled) => HomeTrailerAudio(
    volume: enabled && volume == 0 ? 100 : volume,
    muted: !enabled,
  );

  static HomeTrailerAudio parse(Object? raw) {
    if (raw is! Map) return const HomeTrailerAudio();
    final volume = raw['volume'], muted = raw['muted'];
    return HomeTrailerAudio(
      volume: volume is int && volume >= 0 && volume <= 100 ? volume : 100,
      muted: muted is bool ? muted : false,
    );
  }

  /// Exact untrusted bridge schema. Never interpret arbitrary values as audio.
  static HomeTrailerAudio? decode(Object? raw) {
    if (raw is! Map || raw.length != 2) return null;
    final volume = raw['volume'], muted = raw['muted'];
    if (volume is! int || volume < 0 || volume > 100 || muted is! bool) return null;
    return HomeTrailerAudio(volume: volume, muted: muted);
  }

  Map<String, Object> toMap() => {'volume': volume, 'muted': muted};
  @override
  bool operator ==(Object other) =>
      other is HomeTrailerAudio && other.volume == volume && other.muted == muted;
  @override
  int get hashCode => Object.hash(volume, muted);
}
