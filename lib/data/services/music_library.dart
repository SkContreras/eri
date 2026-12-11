import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class MusicLibrary {
  MusicLibrary(this._settings);

  static final shared = MusicLibrary(JiruHubStorage.settings);

  final Box<dynamic> _settings;
  late final Listenable changes = _settings.listenable(
    keys: [SettingKey.musicFavorites],
  );
  Future<void> _pending = Future.value();

  Map<Object?, Object?> get _data =>
      _settings.get(SettingKey.musicFavorites) as Map<Object?, Object?>? ??
      const {};
  Map<Object?, Object?> get _saved =>
      _data['themes'] as Map<Object?, Object?>? ?? const {};

  int? get accountId => _data['accountId'] as int?;
  Map<int, bool> get pending => Map<int, bool>.from(
    _data['pending'] as Map<Object?, Object?>? ?? const {},
  );

  bool contains(AnimeTheme theme) => _saved.containsKey(theme.key);

  List<AnimeTheme> themes({required bool allowNsfw}) => _saved.values
      .toList()
      .reversed
      .map((data) => AnimeTheme.fromJson(data, allowNsfw: allowNsfw))
      .whereType<AnimeTheme>()
      .toList(growable: false);

  Future<void> setSaved(AnimeTheme theme, bool saved) => _write((state) {
    final safe = AnimeTheme.fromJson(theme.toJson(), allowNsfw: true);
    if (safe == null) throw ArgumentError('Invalid AnimeThemes entry');
    if (saved) {
      state.themes[safe.key] = safe.toJson();
    } else {
      state.themes.remove(safe.key);
    }
    final id = safe.entryId;
    if (state.accountId != null && id != null) state.pending[id] = saved;
  });

  Future<void> link(int accountId) => _write((state) {
    if (state.accountId == accountId) return;
    // Favorites previously imported from a different account stay there.
    for (final id in state.remote) {
      state.themes.remove('entry:$id');
    }
    state.accountId = accountId;
    state.remote.clear();
    state.pending
      ..clear()
      ..addEntries(
        state.themes.values
            .map((data) => AnimeTheme.fromJson(data, allowNsfw: true)?.entryId)
            .whereType<int>()
            .map((id) => MapEntry(id, true)),
      );
  });

  Future<void> merge({
    required int accountId,
    required Set<int> remoteIds,
    required Set<int> hiddenIds,
    required List<AnimeTheme> remoteThemes,
    required Map<int, bool> submitted,
  }) => _write((state) {
    if (state.accountId != accountId) return;
    for (final item in submitted.entries) {
      // An edit made during the request remains pending if it differs.
      if (state.pending[item.key] == item.value &&
          remoteIds.contains(item.key) == item.value) {
        state.pending.remove(item.key);
      }
    }
    for (final id in state.remote.difference(remoteIds)) {
      if (state.pending[id] != true) state.themes.remove('entry:$id');
    }
    for (final id in hiddenIds) {
      state.themes.remove('entry:$id');
    }
    for (final theme in remoteThemes) {
      if (state.pending[theme.entryId] != false) {
        state.themes[theme.key] = theme.toJson();
      }
    }
    state.remote
      ..clear()
      ..addAll(remoteIds);
  });

  // Local edits and remote merges write one snapshot in order. A failed write
  // is reported to its caller without blocking the following operation.
  Future<void> _write(void Function(_MusicLibraryState) update) {
    final operation = _pending.then((_) async {
      final state = _MusicLibraryState(
        themes: Map<String, Object?>.from(_saved),
        accountId: accountId,
        pending: pending,
        remote: Set<int>.from(_data['remote'] as List<Object?>? ?? const []),
      );
      update(state);
      await _settings.put(SettingKey.musicFavorites, {
        'themes': state.themes,
        'accountId': state.accountId,
        'pending': state.pending,
        'remote': state.remote.toList(),
      });
    });
    _pending = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }
}

class _MusicLibraryState {
  _MusicLibraryState({
    required this.themes,
    required this.accountId,
    required this.pending,
    required this.remote,
  });

  final Map<String, Object?> themes;
  int? accountId;
  final Map<int, bool> pending;
  final Set<int> remote;
}
