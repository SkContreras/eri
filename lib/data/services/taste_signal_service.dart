/// Pure helpers for local taste signals. Playback coverage is measured in
/// media seconds, not the last seek position or the playlist length alone.
class TasteSignalService {
  static int recency(int weight, DateTime at, DateTime now) {
    final days = now.difference(at).inDays;
    return weight * (days <= 30 ? 3 : days <= 180 ? 2 : 1);
  }

  static int activityWeight({required int watchedSeconds,
      required int activeDays, required DateTime last, required DateTime now}) {
    if (watchedSeconds < 60) return 1;
    if (activeDays >= 3 && watchedSeconds >= 1800) return 3;
    return now.difference(last).inDays <= 30 ? 2 : 1;
  }

  /// Merge overlapping intervals, keeping a compact representation.
  static List<List<int>> mergeRanges(Iterable<List<int>> ranges) {
    final sorted = ranges.where((r) => r.length == 2 && r[0] >= 0 && r[1] > r[0])
        .map((r) => List<int>.of(r)).toList()
      ..sort((a,b) => a[0].compareTo(b[0]));
    final result = <List<int>>[];
    for (final range in sorted) {
      if (result.isEmpty || range[0] > result.last[1]) {
        result.add(range);
      } else if (range[1] > result.last[1]) {
        result.last[1] = range[1];
      }
    }
    return result;
  }

  static List<List<int>> readRanges(Object? value) {
    if (value is! List) return [];
    return value.whereType<List>().where((r) => r.length == 2 && r.every((n) => n is int))
        .map((r) => r.cast<int>().toList()).toList();
  }

  static int coveredSeconds(Iterable<List<int>> ranges) =>
      mergeRanges(ranges).fold(0, (sum, r) => sum + r[1] - r[0]);

  static bool episodeComplete(Iterable<List<int>> ranges, int duration) {
    if (duration <= 0) return false;
    final clipped = ranges.map((r) => [r[0].clamp(0,duration).toInt(),
        r[1].clamp(0,duration).toInt()]);
    return coveredSeconds(clipped) >= duration * .90;
  }

  /// Only a finished AniList work with a matching known episode count and
  /// coverage for every index in one source/group can count as completed.
  static bool seriesComplete(Map media, Iterable<Map> groups) {
    final count = media['episodes'];
    if (media['status'] != 'FINISHED' || count is! int || count < 1) return false;
    for (final group in groups) {
      if (group['count'] != count || group['episodes'] is! Map) continue;
      final episodes = group['episodes'] as Map;
      var all = true;
      for (var i = 0; i < count; i++) {
        final episode = episodes[i.toString()];
        if (episode is! Map || episode['duration'] is! int ||
            !episodeComplete(readRanges(episode['ranges']), episode['duration'] as int)) {
          all = false;
          break;
        }
      }
      if (all) return true;
    }
    return false;
  }
}
