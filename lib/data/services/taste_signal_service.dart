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

  static bool groupComplete(Map group, int count) {
    if (count < 1 || group['count'] != count || group['episodes'] is! Map) return false;
    final episodes = group['episodes'] as Map;
    if (episodes.length < count) return false;
    for (var i = 0; i < count; i++) {
      final episode = episodes[i.toString()];
      if (episode is! Map || episode['duration'] is! int ||
          !episodeComplete(readRanges(episode['ranges']), episode['duration'] as int)) return false;
    }
    return true;
  }

  static ({int seconds, int days, DateTime? last}) activity(Iterable<Map> groups, DateTime now) {
    final perDay = <String,int>{};
    DateTime? last;
    final cutoff = now.toUtc().subtract(const Duration(days:90)).toIso8601String().substring(0,10);
    for (final group in groups) {
      final at = group['at'];
      if (at is int) {
        final date = DateTime.fromMillisecondsSinceEpoch(at);
        if (last == null || date.isAfter(last)) last = date;
      }
      final days = group['days'];
      if (days is Map) {
        for (final entry in days.entries) {
          if (entry.key is! String || entry.value is! int) continue;
          final day = entry.key as String;
          if (day.compareTo(cutoff) < 0) continue;
          final seconds = entry.value as int;
          if (seconds > (perDay[day] ?? 0)) perDay[day] = seconds;
        }
      }
    }
    return (seconds: perDay.values.fold(0, (sum,v) => sum + v),
      days: perDay.values.where((v) => v >= 60).length, last: last);
  }

  /// Distinct covered media seconds in the best documented source/group.
  /// Do not sum duplicate copies of the same series across servers.
  static int coverageSeconds(Iterable<Map> groups) {
    var best = 0;
    for (final group in groups) {
      final count = group['count'];
      final episodes = group['episodes'];
      if (count is! int || count < 1 || episodes is! Map) continue;
      var total = 0;
      for (final entry in episodes.entries) {
        final index = int.tryParse(entry.key.toString());
        final episode = entry.value;
        if (index == null || index < 0 || index >= count ||
            episode is! Map || episode['duration'] is! int) continue;
        final duration = episode['duration'] as int;
        if (duration <= 0) continue;
        final ranges = readRanges(episode['ranges']).map((r) =>
            [r[0].clamp(0, duration).toInt(), r[1].clamp(0, duration).toInt()]);
        total += coveredSeconds(ranges);
      }
      if (total > best) best = total;
    }
    return best;
  }

  /// Re-rank at meaningful progress increments, not every playback write.
  static int activityBucket(int seconds) => seconds < 60 ? 0 : 1 + seconds ~/ 900;

  /// Only a finished AniList work with a matching known episode count and
  /// coverage for every index in one source/group can count as completed.
  static bool seriesComplete(Map media, Iterable<Map> groups) {
    final count = media['episodes'];
    if (media['status'] != 'FINISHED' || count is! int || count < 1) return false;
    return groups.any((group) => groupComplete(group, count));
  }
}
