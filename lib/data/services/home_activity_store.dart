import 'dart:convert';

import 'package:jiruhub/utils/serial_task_queue.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

/// Local, on-demand storage. Only a group's payload is decoded for a write.
/// Serializing access also prevents concurrent checkpoints from losing ranges.
class HomeActivityStore {
  HomeActivityStore(this.box);
  final LazyBox<dynamic> box;
  static const playbackPrefix = 'playback:';
  static const feedbackKey = 'feedback';
  static const exposureKey = 'exposure';
  static const recommendationInteractionsKey = 'recommendation_interactions';

  // Hive string keys are length-limited; source URLs are not.
  static String _storageKey(String key) =>
      '$playbackPrefix${sha256.convert(utf8.encode(key))}';
  static Map<String, Object> _entry(String key, Map<Object?, Object?> row) => {
    'key': key,
    'row': row,
  };

  // Only timestamps and opaque keys are retained. No episode data or URLs.
  static const _playbackLimit = 200;
  Map<String, int>? _playbackTimes;
  static int _time(Object? row) {
    final at = row is Map<Object?, Object?> ? row['at'] : null;
    return at is int ? at : 0;
  }

  final playbackChanges = ValueNotifier<int>(0);
  final feedbackChanges = ValueNotifier<int>(0);
  final _writes = SerialTaskQueue();

  Future<T> serialized<T>(Future<T> Function() operation) =>
      _writes.run(operation);

  Iterable<String> get playbackKeys => box.keys.whereType<String>().where(
    (key) => key.startsWith(playbackPrefix),
  );

  /// Copy before deleting legacy values. Repeating after an interrupted
  /// migration is safe and never adds the activity seconds a second time.
  Future<void> migrate(Box<dynamic> settings) => serialized(() async {
    final legacy = [
      SettingKey.homePlaybackTaste,
      SettingKey.homeFeedback,
      SettingKey.homeRecommendationHistory,
    ].where(settings.containsKey).toList();
    if (legacy.isEmpty) return;
    final oldPlayback = settings.get(SettingKey.homePlaybackTaste);
    if (oldPlayback is Map) {
      final rows = <String, dynamic>{};
      for (final entry in oldPlayback.entries) {
        final key = entry.key, row = entry.value;
        if (key is! String || row is! Map<Object?, Object?>) continue;
        final storageKey = _storageKey(key);
        if (!box.containsKey(storageKey)) rows[storageKey] = _entry(key, row);
      }
      if (rows.isNotEmpty) {
        _playbackTimes = null;
        await box.putAll(rows);
      }
    }
    for (final pair in [
      (SettingKey.homeFeedback, feedbackKey),
      (SettingKey.homeRecommendationHistory, exposureKey),
    ]) {
      final old = settings.get(pair.$1);
      if (old is Map && !box.containsKey(pair.$2)) {
        await box.put(pair.$2, old);
      }
    }
    await box.flush();
    await settings.deleteAll(legacy);
  });

  Future<Map<dynamic, dynamic>> readMap(String key) => serialized(() async {
    final value = await box.get(key);
    return value is Map ? Map.of(value) : {};
  });

  Future<void> updateMap(
    String key,
    void Function(Map<dynamic, dynamic>) update, {
    bool Function()? allowed,
  }) => serialized(() async {
    if (allowed?.call() == false) return;
    final raw = await box.get(key);
    if (allowed?.call() == false) return;
    final value = raw is Map ? Map.of(raw) : <dynamic, dynamic>{};
    update(value);
    await box.put(key, value);
    if (key == feedbackKey) feedbackChanges.value++;
  });

  Future<void> clearMap(String key) => serialized(() async {
    await box.delete(key);
    if (key == feedbackKey) feedbackChanges.value++;
  });

  Future<Map<String, Map<dynamic, dynamic>>> readPlayback() =>
      serialized(() async {
        final rows = <String, Map<dynamic, dynamic>>{};
        final times = <String, int>{};
        for (final key in playbackKeys.toList()) {
          final entry = await box.get(key);
          final row = entry is Map ? entry['row'] : null;
          times[key] = _time(row);
          if (entry is Map &&
              entry['key'] is String &&
              row is Map<dynamic, dynamic>) {
            rows[entry['key'] as String] = row;
          }
        }
        _playbackTimes = times;
        // Preserve the former oldest-first insertion order for consumers.
        final ordered = rows.entries.toList()
          ..sort((a, b) => _time(a.value).compareTo(_time(b.value)));
        return Map.fromEntries(ordered);
      });

  Future<void> updatePlayback(
    String key,
    Map<Object?, Object?> Function(Object?) update, {
    required bool Function() allowed,
  }) => serialized(() async {
    if (!allowed()) return;
    final storageKey = _storageKey(key);
    final old = await box.get(storageKey);
    if (!allowed()) return;
    final row = update(old is Map ? old['row'] : null);
    await box.put(storageKey, _entry(key, row));
    if (_playbackTimes != null || box.length > _playbackLimit) {
      await _trackPlayback(storageKey, _time(row));
    }
    playbackChanges.value++;
  });

  Future<void> _trackPlayback(String key, int at) async {
    // On a cold store only the first possible eviction needs to read ages.
    // Serialized updates and deletions keep the in-memory index current.
    var times = _playbackTimes;
    if (times == null) {
      times = <String, int>{};
      for (final other in playbackKeys.toList()) {
        if (other == key) continue;
        final entry = await box.get(other);
        times[other] = _time(entry is Map ? entry['row'] : null);
      }
      _playbackTimes = times;
    }
    times[key] = at;
    if (times.length <= _playbackLimit) return;
    final ordered = times.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final excess = ordered
        .take(times.length - _playbackLimit)
        .map((e) => e.key);
    await _deleteKeys(excess.toList(growable: false));
  }

  Future<void> _deleteKeys(List<String> keys) async {
    if (keys.isEmpty) return;
    try {
      await box.deleteAll(keys);
      for (final key in keys) {
        _playbackTimes?.remove(key);
      }
    } catch (_) {
      // A partial deletion must not leave stale candidates for eviction.
      _playbackTimes = null;
      rethrow;
    }
  }

  Future<void> deletePlayback([bool Function(String)? matches]) =>
      serialized(() async {
        final keys = <String>[];
        for (final storageKey in playbackKeys.toList()) {
          if (matches == null) {
            keys.add(storageKey);
          } else {
            final entry = await box.get(storageKey);
            final key = entry is Map ? entry['key'] : null;
            if (key is String && matches(key)) keys.add(storageKey);
          }
        }
        await _deleteKeys(keys);
        playbackChanges.value++;
      });
}
