import 'dart:convert';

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
  static Map _entry(String key, Map row) => {'key': key, 'row': row};

  final playbackChanges = ValueNotifier<int>(0);
  final feedbackChanges = ValueNotifier<int>(0);
  Future<void> _tail = Future<void>.value();

  Future<T> serialized<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Iterable<String> get playbackKeys => box.keys.whereType<String>()
      .where((key) => key.startsWith(playbackPrefix));

  /// Copy before deleting legacy values. Repeating after an interrupted
  /// migration is safe and never adds the activity seconds a second time.
  Future<void> migrate(Box<dynamic> settings) => serialized(() async {
    final legacy = [SettingKey.homePlaybackTaste, SettingKey.homeFeedback,
      SettingKey.homeRecommendationHistory].where(settings.containsKey).toList();
    if (legacy.isEmpty) return;
    final oldPlayback = settings.get(SettingKey.homePlaybackTaste);
    if (oldPlayback is Map) {
      final rows = <String, dynamic>{
        for (final entry in oldPlayback.entries)
          if (entry.key is String && entry.value is Map &&
              !box.containsKey(_storageKey(entry.key as String)))
            _storageKey(entry.key as String): _entry(entry.key as String, entry.value as Map),
      };
      if (rows.isNotEmpty) await box.putAll(rows);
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

  Future<Map> readMap(String key) => serialized(() async {
    final value = await box.get(key);
    return value is Map ? Map.of(value) : {};
  });

  Future<void> updateMap(String key, void Function(Map) update,
      {bool Function()? allowed}) => serialized(() async {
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

  Future<Map> readPlayback() => serialized(() async {
    final rows = <String, Map>{};
    for (final key in playbackKeys.toList()) {
      final entry = await box.get(key);
      if (entry is Map && entry['key'] is String && entry['row'] is Map) {
        rows[entry['key'] as String] = entry['row'] as Map;
      }
    }
    // Preserve the former oldest-first insertion order for consumers.
    final ordered = rows.entries.toList()..sort((a, b) {
      final at = a.value['at'], bt = b.value['at'];
      return (at is int ? at : 0).compareTo(bt is int ? bt : 0);
    });
    return Map.fromEntries(ordered);
  });

  Future<void> updatePlayback(String key, Map Function(Object?) update,
      {required bool Function() allowed}) => serialized(() async {
    if (!allowed()) return;
    final storageKey = _storageKey(key);
    final old = await box.get(storageKey);
    if (!allowed()) return;
    await box.put(storageKey, _entry(key, update(old is Map ? old['row'] : null)));
    // Only a new group over the cap needs to read other rows for eviction.
    final keys = playbackKeys.toList();
    if (keys.length > 200) {
      final ages = <({String key, int at})>[];
      for (final candidate in keys) {
        final entry = await box.get(candidate);
        final row = entry is Map ? entry['row'] : null;
        final at = row is Map ? row['at'] : null;
        ages.add((key: candidate, at: at is int ? at : 0));
      }
      ages.sort((a, b) => a.at.compareTo(b.at));
      await box.deleteAll(ages.take(keys.length - 200).map((e) => e.key));
    }
    playbackChanges.value++;
  });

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
    if (keys.isNotEmpty) await box.deleteAll(keys);
    playbackChanges.value++;
  });
}
