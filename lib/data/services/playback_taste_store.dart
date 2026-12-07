import 'dart:convert';
import 'package:jiruhub/data/services/taste_signal_service.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class PlaybackTasteStore {
  static bool get enabled =>
    JiruHubStorage.getSetting(SettingKey.homeOnlineDiscovery) == true;

  static Map read() {
    final value = JiruHubStorage.getSetting(SettingKey.homePlaybackTaste);
    return enabled && value is Map ? Map.of(value) : {};
  }

  static String key(String package, String url, int group) =>
      jsonEncode([package, url, group]);

  static Future<void> record({
    required String package, required String url, required String title,
    required int group, required int count, required int episode,
    required int duration, required List<List<int>> ranges,
    required int watchedSeconds, required DateTime now,
  }) async {
    if (!enabled || count < 1 || count > 2000 || episode < 0 ||
        episode >= count || duration <= 0 || ranges.isEmpty ||
        watchedSeconds <= 0) return;
    final all = read();
    final k = key(package, url, group);
    final old = all.remove(k);
    final row = old is Map && old['count'] == count && old['title'] == title
      ? Map.of(old) : <dynamic,dynamic>{};
    final eps = row['episodes'] is Map ? Map.of(row['episodes'] as Map) : {};
    final previous = eps[episode.toString()];
    final prior = previous is Map && previous['duration'] is int &&
        ((previous['duration'] as int) - duration).abs() <= 5
      ? TasteSignalService.readRanges(previous['ranges']) : <List<int>>[];
    final merged = TasteSignalService.mergeRanges([...prior, ...ranges]);
    // Bound fragmented data; dropping excess ranges is conservative.
    eps[episode.toString()] = {'duration':duration, 'ranges':merged.take(256).toList()};
    final days = row['days'] is Map ? Map.of(row['days'] as Map) : {};
    final day = now.toUtc().toIso8601String().substring(0,10);
    days[day] = ((days[day] is int ? days[day] as int : 0) + watchedSeconds).clamp(0,86400).toInt();
    final cutoff = now.toUtc().subtract(const Duration(days: 90)).toIso8601String().substring(0,10);
    days.removeWhere((k,v) => k is! String || k.compareTo(cutoff) < 0);
    all[k] = {'package':package, 'url':url, 'title':title, 'count':count,
      'episodes':eps, 'days':days, 'at':now.millisecondsSinceEpoch};
    while (all.length > 200) { all.remove(all.keys.first); }
    if (enabled) await JiruHubStorage.setSetting(SettingKey.homePlaybackTaste, all);
  }

  static Future<void> remove(String package, String url) async {
    final all = read();
    all.removeWhere((_, row) => row is Map && row['package'] == package && row['url'] == url);
    if (enabled) await JiruHubStorage.setSetting(SettingKey.homePlaybackTaste, all);
  }

  static Future<void> clear() async {
    await JiruHubStorage.settings.delete(SettingKey.homePlaybackTaste);
  }
}
