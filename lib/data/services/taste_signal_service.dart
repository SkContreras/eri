/// Pure helpers for local taste signals. Playback coverage is measured in
/// media seconds, not the last seek position or the playlist length alone.
class TasteSignalService {
  static int recency(int weight, DateTime at, DateTime now) {
    final days = now.difference(at).inDays;
    return weight *
        (days <= 30
            ? 3
            : days <= 180
            ? 2
            : 1);
  }

  static int activityWeight({
    required int watchedSeconds,
    required int activeDays,
    required DateTime last,
    required DateTime now,
  }) {
    if (watchedSeconds < 60) return 1;
    if (activeDays >= 3 && watchedSeconds >= 1800) return 3;
    return now.difference(last).inDays <= 30 ? 2 : 1;
  }

  static const maxRanges = 256;

  /// The video controller owns this growable, sorted list until a checkpoint
  /// hands it off. A normal playback tick extends just the last interval.
  static void recordRange(List<List<int>> ranges, int start, int end) {
    if (start < 0 || end <= start) return;
    if (ranges.isEmpty || start > ranges.last[1]) {
      if (ranges.length < maxRanges) ranges.add([start, end]);
      return;
    }
    if (start >= ranges.last[0]) {
      if (end > ranges.last[1]) ranges.last[1] = end;
      return;
    }
    // A backward seek can connect several previously disjoint intervals.
    final merged = mergeRanges([
      ...ranges,
      [start, end],
    ]);
    ranges
      ..clear()
      ..addAll(merged.take(maxRanges));
  }

  /// Merge without mutating the caller's intervals. Stored ranges are already
  /// ordered in normal use, but legacy data and seeks can arrive out of order.
  static List<List<int>> mergeRanges(
    Iterable<List<int>> ranges, {
    int? duration,
  }) {
    if (duration != null && duration <= 0) return [];
    final result = <List<int>>[];
    var sorted = true;
    for (final range in ranges) {
      if (range.length != 2) continue;
      final start = duration == null ? range[0] : range[0].clamp(0, duration);
      final end = duration == null ? range[1] : range[1].clamp(0, duration);
      if (start < 0 || end <= start) continue;
      if (result.isNotEmpty && start < result.last[0]) sorted = false;
      result.add([start, end]);
    }
    if (result.length < 2) return result;
    if (!sorted) result.sort((a, b) => a[0].compareTo(b[0]));
    var last = 0;
    for (var i = 1; i < result.length; i++) {
      final next = result[i];
      if (next[0] > result[last][1]) {
        result[++last] = next;
      } else if (next[1] > result[last][1]) {
        result[last][1] = next[1];
      }
    }
    result.length = last + 1;
    return result;
  }

  static List<List<int>> readRanges(Object? value) {
    if (value is! List<Object?>) return [];
    return [
      for (final row in value)
        if (row case [int start, int end]) [start, end],
    ];
  }

  static int coveredSeconds(Iterable<List<int>> ranges, {int? duration}) =>
      mergeRanges(
        ranges,
        duration: duration,
      ).fold(0, (sum, range) => sum + range[1] - range[0]);

  static bool episodeComplete(Iterable<List<int>> ranges, int duration) =>
      duration > 0 &&
      coveredSeconds(ranges, duration: duration) >= duration * .90;

  static bool groupComplete(Map<Object?, Object?> group, int count) {
    if (count < 1 || group['count'] != count || group['episodes'] is! Map) {
      return false;
    }
    final episodes = group['episodes'] as Map;
    if (episodes.length < count) return false;
    for (var i = 0; i < count; i++) {
      final episode = episodes[i.toString()];
      if (episode is! Map ||
          episode['duration'] is! int ||
          !episodeComplete(
            readRanges(episode['ranges']),
            episode['duration'] as int,
          )) {
        return false;
      }
    }
    return true;
  }

  static ({int seconds, int days, DateTime? last}) activity(
    Iterable<Map<Object?, Object?>> groups,
    DateTime now,
  ) {
    final perDay = <String, int>{};
    DateTime? last;
    final cutoff = now
        .toUtc()
        .subtract(const Duration(days: 90))
        .toIso8601String()
        .substring(0, 10);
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
    return (
      seconds: perDay.values.fold(0, (sum, v) => sum + v),
      days: perDay.values.where((v) => v >= 60).length,
      last: last,
    );
  }

  /// Distinct covered media seconds in the best documented source/group.
  /// Do not sum duplicate copies of the same series across servers.
  static int coverageSeconds(Iterable<Map<Object?, Object?>> groups) {
    var best = 0;
    for (final group in groups) {
      final count = group['count'];
      final episodes = group['episodes'];
      if (count is! int || count < 1 || episodes is! Map) continue;
      var total = 0;
      for (final entry in episodes.entries) {
        final index = int.tryParse(entry.key.toString());
        final episode = entry.value;
        if (index == null ||
            index < 0 ||
            index >= count ||
            episode is! Map ||
            episode['duration'] is! int) {
          continue;
        }
        final duration = episode['duration'] as int;
        if (duration <= 0) continue;
        total += coveredSeconds(
          readRanges(episode['ranges']),
          duration: duration,
        );
      }
      if (total > best) best = total;
    }
    return best;
  }

  /// Re-rank at meaningful progress increments, not every playback write.
  static int activityBucket(int seconds) =>
      seconds < 60 ? 0 : 1 + seconds ~/ 900;

  /// Only a finished AniList work with a matching known episode count and
  /// coverage for every index in one source/group can count as completed.
  static bool seriesComplete(
    Map<Object?, Object?> media,
    Iterable<Map<Object?, Object?>> groups,
  ) {
    final count = media['episodes'];
    if (media['status'] != 'FINISHED' || count is! int || count < 1) {
      return false;
    }
    return groups.any((group) => groupComplete(group, count));
  }
}
