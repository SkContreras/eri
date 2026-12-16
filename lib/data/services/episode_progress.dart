/// Local playback history, independent of recommendation consent. A stable
/// source/title/episode identity is required; never infer earlier episodes
/// from the last watched index. No video URL is sent outside the device.
class EpisodeProgress {
  const EpisodeProgress(
    this.position,
    this.duration, {
    this.completed = false,
    this.manual = false,
    this.savedAt = 0,
    this.edition,
    this.scope,
  });
  final int position, duration, savedAt;
  final bool completed, manual;
  final String? edition, scope;
  double get fraction => completed
      ? 1
      : duration <= 0
      ? 0
      : (position / duration).clamp(0.0, 1.0).toDouble();
  static EpisodeProgress? decode(Object? raw) {
    if (raw is! Map || raw['position'] is! int || raw['duration'] is! int) {
      return null;
    }
    final position = raw['position'] as int, duration = raw['duration'] as int;
    if (duration < 0 ||
        position < 0 ||
        (duration == 0 && (position != 0 || raw['manual'] != true))) {
      return null;
    }
    return EpisodeProgress(
      position.clamp(0, duration).toInt(),
      duration,
      completed: raw['completed'] == true,
      manual: raw['manual'] == true,
      savedAt: raw['savedAt'] is int ? raw['savedAt'] as int : 0,
      edition: raw['edition'] is String ? raw['edition'] as String : null,
      scope: raw['scope'] is String ? raw['scope'] as String : null,
    );
  }

  Map<String, Object> toMap() => {
    'position': position,
    'duration': duration,
    'completed': completed,
    'savedAt': savedAt,
    if (manual) 'manual': true,
    if (edition != null) 'edition': edition!,
    if (scope != null) 'scope': scope!,
  };
}
