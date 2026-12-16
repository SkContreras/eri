import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Local playlists do not mutate the user's remote collections. Filtering a
/// view must never remove hidden songs when an unrelated change is written.
class MusicPlaylists {
  MusicPlaylists(this._box);
  final Box<dynamic> _box;
  Future<void> _tail = Future.value();
  Map<String, List<AnimeTheme>> read({required bool allowNsfw}) {
    final raw = _box.get(SettingKey.musicPlaylists);
    if (raw is! Map) return {};
    return {
      for (final row in raw.entries)
        if (row.key is String && row.value is List)
          row.key as String: [
            for (final data in row.value as List)
              if (AnimeTheme.fromJson(data, allowNsfw: allowNsfw)
                  case final theme?)
                theme,
          ],
    };
  }

  static String? name(String input) {
    final value = input.trim().replaceAll(RegExp(r'\s+'), ' ');
    return value.isEmpty ||
            value.length > 60 ||
            RegExp(r'[\x00-\x1f]').hasMatch(value)
        ? null
        : value;
  }

  Future<void> _edit(void Function(Map<String, List<AnimeTheme>>) operation) {
    final task = _tail.then((_) async {
      final lists = read(allowNsfw: true);
      operation(lists);
      await _box.put(SettingKey.musicPlaylists, {
        for (final row in lists.entries)
          row.key: [for (final track in row.value) track.toJson()],
      });
    });
    _tail = task.catchError((Object _) {});
    return task;
  }

  Future<void> create(String title, {Iterable<AnimeTheme> tracks = const []}) =>
      _edit((lists) {
        final label = name(title);
        if (label == null || lists.containsKey(label)) {
          throw const FormatException('Invalid playlist name');
        }
        final entries = <String, AnimeTheme>{};
        for (final theme in tracks) {
          final safe = AnimeTheme.fromJson(theme.toJson(), allowNsfw: true);
          if (safe != null) entries[safe.key] = safe;
        }
        lists[label] = entries.values.toList();
      });
  Future<void> rename(String old, String title) => _edit((lists) {
    final label = name(title);
    if (label == old) return;
    if (label == null || lists.containsKey(label) || !lists.containsKey(old)) {
      throw const FormatException('Invalid playlist name');
    }
    lists[label] = lists.remove(old)!;
  });
  Future<void> delete(String title) => _edit((lists) {
    lists.remove(title);
  });
  Future<void> add(String title, AnimeTheme theme) => _edit((lists) {
    final row = lists[title];
    final safe = AnimeTheme.fromJson(theme.toJson(), allowNsfw: true);
    if (row == null || safe == null) {
      throw const FormatException('Playlist or track unavailable');
    }
    if (!row.any((x) => x.key == safe.key)) row.add(safe);
  });
  Future<void> remove(String title, String key) => _edit((lists) {
    lists[title]?.removeWhere((x) => x.key == key);
  });
  Future<void> move(String title, String key, String target) => _edit((lists) {
    final row = lists[title];
    if (row == null) return;
    final index = row.indexWhere((t) => t.key == key);
    final pos = row.indexWhere((t) => t.key == target);
    if (index < 0 || pos < 0 || index == pos) return;
    row.insert(pos, row.removeAt(index));
  });
}
