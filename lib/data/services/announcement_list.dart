import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/anime_announcement.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// A profile's announced titles are not playable extension favorites. Keep
/// just enough of the catalog entry to find them after the rail rotates.
class AnnouncementList {
  AnnouncementList(this.box);
  final Box<dynamic> box;
  static const key = SettingKey.announcementList;

  Map<int, Map<dynamic, dynamic>> get entries {
    final value = box.get(key);
    if (value is! Map) return {};
    return {
      for (final row in value.values.whereType<Map<dynamic, dynamic>>())
        if (row['id'] is int && row['title'] is Map && row['isAdult'] == false)
          row['id'] as int: row,
    };
  }

  static bool released(Map<dynamic, dynamic> row) =>
      const {'RELEASING', 'FINISHED', 'HIATUS'}.contains(row['status']);

  Future<void> update(
    Map<dynamic, dynamic> media, {
    bool? saved,
    bool? reminder,
    bool read = false,
  }) {
    final id = media['id'];
    if (id is! int || id <= 0 || media['isAdult'] != false || media['title'] is! Map) {
      throw const FormatException('Invalid announcement');
    }
    final all = entries;
    final old = all[id];
    final keep = saved ?? old?['saved'] == true;
    final notify = reminder ?? old?['reminder'] == true;
    if (!keep && !notify) {
      all.remove(id);
    } else {
      all[id] = {
        for (final field in [
          'id',
          'isAdult',
          'title',
          'format',
          'seasonYear',
          'startDate',
          'episodes',
          'status',
          'coverImage',
        ])
          field: media.containsKey(field) ? media[field] : old?[field],
        'saved': keep,
        'reminder': notify,
        if (notify && !read && old?['notice'] != null) 'notice': old?['notice'],
      };
    }
    return box.put(key, all);
  }

  /// The normal Home refresh drives notifications. No timers or background
  /// requests when discovery is disabled, and no requests for simple saves.
  Future<void> check(
    Iterable<Map<dynamic, dynamic>> catalog, {
    Future<List<Map<dynamic, dynamic>>> Function(List<int>) lookup =
        AnimeDiscovery.announcementUpdates,
  }) async {
    if (!box.isOpen || box.get(SettingKey.homeOnlineDiscovery) != true) return;
    final watched = entries
      ..removeWhere(
        (_, row) => row['reminder'] != true || released(row) || row['status'] == 'CANCELLED',
      );
    if (watched.isEmpty) return;
    final known = {
      for (final row in catalog)
        if (row['isAdult'] == false && watched.containsKey(row['id'])) row['id']: row,
    };
    final missing = watched.keys.where((id) => !known.containsKey(id)).toList();
    for (var i = 0; i < missing.length; i += 50) {
      final ids = missing.skip(i).take(50).toList();
      final result = await lookup(ids);
      for (final row in result) {
        if (row['isAdult'] == false && ids.contains(row['id'])) known[row['id']] = row;
      }
    }
    if (!box.isOpen || box.get(SettingKey.homeOnlineDiscovery) != true) return;
    final all = entries;
    var changed = false;
    for (final id in watched.keys) {
      final current = all[id], row = known[id];
      if (current == null || current['reminder'] != true || row == null) continue;
      final date = announcementDate(row);
      String? notice;
      if (released(row) || row['status'] == 'CANCELLED') {
        notice = 'status';
      } else if (date != null && date != announcementDate(current)) {
        notice = 'date';
      } else if (row['episodes'] is int && row['episodes'] != current['episodes']) {
        notice = 'episodes';
      }
      if (notice == null) continue;
      all[id] = {
        ...current,
        for (final key in ['startDate', 'episodes', 'status'])
          if (row.containsKey(key)) key: row[key],
        'notice': notice,
      };
      changed = true;
    }
    if (changed) await box.put(key, all);
  }
}
