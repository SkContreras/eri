import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class AniListLibraryEntry {
  const AniListLibraryEntry({
    required this.id,
    required this.title,
    required this.status,
    required this.progress,
    required this.adult,
    this.cover,
    this.aliases = const [],
  });

  final int id;
  final String title, status;
  final int progress;
  final bool adult;
  final String? cover;
  final List<String> aliases;

  static AniListLibraryEntry? fromRecord(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], title = raw['title'], status = raw['status'];
    if (id is! int ||
        id <= 0 ||
        title is! String ||
        title.trim().isEmpty ||
        status is! String)
      return null;
    return AniListLibraryEntry(
      id: id,
      title: title.trim(),
      aliases: raw['aliases'] is List
          ? (raw['aliases'] as List)
              .whereType<String>()
              .map((name) => name.trim())
              .where((name) => name.isNotEmpty && name != title.trim())
              .toSet()
              .toList(growable: false)
          : const [],
      status: status,
      progress: raw['progress'] is int ? raw['progress'] as int : 0,
      adult: raw['adult'] == true,
      cover: raw['cover'] is String ? raw['cover'] as String : null,
    );
  }

  static AniListLibraryEntry? fromCollection(Object? item, String status) {
    if (item is! Map || item['media'] is! Map) return null;
    final media = item['media'] as Map;
    final titles = media['title'];
    if (titles is! Map) return null;
    final names = [
      for (final key in const ['userPreferred', 'romaji', 'english', 'native'])
        if (titles[key] is String && (titles[key] as String).trim().isNotEmpty)
          titles[key] as String,
    ];
    if (names.isEmpty) return null;
    return fromRecord({
      'id': media['id'],
      'title': names.first,
      'aliases': names.skip(1).toList(),
      'status': item['status'] ?? status,
      'progress': item['progress'],
      'cover': (media['coverImage'] as Map?)?['large'],
      'adult': media['isAdult'],
    });
  }

  Map<String, Object?> toRecord() => {
    'id': id,
    'title': title,
    if (aliases.isNotEmpty) 'aliases': aliases,
    'status': status,
    'progress': progress,
    'cover': cover,
    'adult': adult,
  };
}

/// The account remains usable, but these specific changes are still queued.
class AniListChangesPending implements Exception {
  AniListChangesPending(Iterable<int> ids) : mediaIds = List.unmodifiable(ids);
  final List<int> mediaIds;
}

/// Synchronizes verified anime identities and keeps pending edits per account.
class AniListLibrarySync {
  static final shared = AniListLibrarySync();
  static const libraryKey = 'sameeri.anilist.library.v1';
  static const pendingKey = 'sameeri.anilist.pending.v1';
  static const knownKey = 'sameeri.anilist.known.v1';

  Object? _indexedPending, _indexedKnown;
  Map<int, bool> _pendingById = const {};
  Set<int> _knownById = const {};

  String? _activeToken;
  CancelToken? _cancellation;
  Future<void>? _flight;
  DateTime? _lastRefresh;
  String? _lastOwner;
  Map<Object?, Object?>? _indexedMirror;
  Map<int, AniListLibraryEntry> _mappedEntries = const {};

  static bool get connected => AniListProvider.anilistToken.isNotEmpty;

  static Map<Object?, Object?> _settingsMap(String key) {
    final value = JiruHubStorage.settings.get(key);
    return value is Map<Object?, Object?> ? value : const {};
  }

  Map<int, AniListLibraryEntry> _storedEntries(String owner) {
    final stored = _settingsMap(libraryKey);
    if (stored['owner'] != owner) return const {};
    if (!identical(_indexedMirror, stored)) {
      final items = stored['entries'];
      _mappedEntries = {
        if (items is List)
          for (final entry
              in items
                  .map(AniListLibraryEntry.fromRecord)
                  .whereType<AniListLibraryEntry>())
            entry.id: entry,
      };
      _indexedMirror = stored;
    }
    return _mappedEntries;
  }

  List<AniListLibraryEntry> get entries {
    if (!connected || AniListProvider.userid.isEmpty) return const [];
    final owner = AniListProvider.userid;
    final allowAdult = JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;
    final pending = _pendingIndex(owner);
    return _storedEntries(owner).values
        .where(
          (entry) => (allowAdult || !entry.adult) && pending[entry.id] != false,
        )
        .toList(growable: false);
  }

  /// Remote-only titles count as saved. Deletions apply to this account
  /// without destroying the device's source link for a disconnected account.
  bool isSaved(int? mediaId, {required bool locally}) {
    final owner = AniListProvider.userid;
    if (mediaId == null || !connected || owner.isEmpty) return locally;
    final pending = _pendingIndex(owner)[mediaId];
    if (pending != null) return pending;
    return _storedEntries(owner).containsKey(mediaId) ||
        (locally && !_knownRemotely(owner, mediaId));
  }

  bool _knownRemotely(String owner, int mediaId) {
    final stored = _settingsMap(knownKey)[owner];
    if (!identical(stored, _indexedKnown)) {
      _indexedKnown = stored;
      _knownById = stored is List ? stored.whereType<int>().toSet() : const {};
    }
    return _knownById.contains(mediaId);
  }

  Set<int> _known(String owner) {
    final stored = _settingsMap(knownKey)[owner];
    return {
      if (stored is List) ...stored.whereType<int>(),
      ..._storedEntries(owner).keys,
    };
  }

  // Hive replaces the account value on every write. Keep a read-only
  // projection for all cards and take a copy only when editing the queue.
  Map<int, bool> _pending(String owner) => Map.of(_pendingIndex(owner));

  Map<int, bool> _pendingIndex(String owner) {
    final raw = _settingsMap(pendingKey)[owner];
    if (identical(raw, _indexedPending)) return _pendingById;
    _indexedPending = raw;
    return _pendingById = {
      // Older versions stored a list of additions.
      if (raw is List)
        for (final id in raw.whereType<int>())
          if (id > 0) id: true,
      if (raw is Map<Object?, Object?>)
        for (final MapEntry(:key, :value) in raw.entries)
          if (key is int && key > 0 && value is bool) key: value,
    };
  }

  Future<void> _savePending(String owner, Map<int, bool> items) {
    final all = Map.of(_settingsMap(pendingKey));
    if (items.isEmpty) {
      all.remove(owner);
    } else {
      all[owner] = items;
    }
    return JiruHubStorage.settings.put(pendingKey, all);
  }

  static Future<String> _owner(
    String token, {
    CancelToken? cancellation,
  }) async {
    if (AniListProvider.userid.isEmpty)
      await AniListProvider.getuserData(cancelToken: cancellation);
    final id = AniListProvider.userid;
    if (token != AniListProvider.anilistToken || id.isEmpty)
      throw StateError('AniList session changed');
    return id;
  }

  Future<void> addFavorite(int mediaId) => setSaved(mediaId, true);

  Future<void> setSaved(int mediaId, bool saved) async {
    final token = AniListProvider.anilistToken;
    if (mediaId <= 0 || token.isEmpty) return;
    final owner = await _owner(token);
    await _savePending(owner, _pending(owner)..[mediaId] = saved);
    if (token != AniListProvider.anilistToken) return;
    await refresh();
    // An in-flight refresh may already have captured its outgoing batch.
    if (token == AniListProvider.anilistToken &&
        _pending(owner)[mediaId] == saved) {
      await refresh();
    }
  }

  Future<void> syncLocalFavorites(Iterable<int> localIds, {bool force = true}) async {
    final token = AniListProvider.anilistToken;
    if (token.isEmpty) return;
    final owner = await _owner(token);
    final known = _known(owner);
    final pending = _pending(owner);
    final additions = localIds
        .where(
          (id) => id > 0 && !known.contains(id) && !pending.containsKey(id),
        )
        .toSet();
    if (!force && pending.isEmpty && additions.isEmpty) {
      if (token == AniListProvider.anilistToken) await refreshIfStale();
      return;
    }
    if (additions.isNotEmpty) {
      await _savePending(
        owner,
        pending..addEntries(additions.map((id) => MapEntry(id, true))),
      );
    }
    if (token != AniListProvider.anilistToken) return;
    await refresh();
    if (token == AniListProvider.anilistToken &&
        additions.any(_pending(owner).containsKey)) {
      await refresh();
    }
  }

  Future<void> refreshIfStale() {
    if (!connected) return Future.value();
    final last = _lastRefresh;
    if (_lastOwner == AniListProvider.userid &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 2)) {
      return Future.value();
    }
    return refresh();
  }

  Future<void> refresh() {
    final token = AniListProvider.anilistToken;
    if (token.isEmpty) return Future.value();
    if (_activeToken == token && _flight != null) return _flight!;
    _cancellation?.cancel('AniList account changed');
    final cancellation = _cancellation = CancelToken();
    _activeToken = token;
    return _flight = _synchronize(token, cancellation).whenComplete(() {
      if (identical(_cancellation, cancellation)) {
        _flight = null;
        _cancellation = null;
        _activeToken = null;
      }
    });
  }

  Future<void> _synchronize(String token, CancelToken cancellation) async {
    final owner = await _owner(token, cancellation: cancellation);
    bool current() =>
        token == AniListProvider.anilistToken &&
        owner == AniListProvider.userid &&
        !cancellation.isCancelled;
    final rejected = <int, bool>{};
    final confirmed = <int>{};
    var collectionChanged = false;
    for (final edit in _pendingIndex(owner).entries.take(20)) {
      if (!current()) return;
      try {
        final changed = edit.value
            ? await AniListProvider.addAnimeToPlanning(
                edit.key,
                token,
                cancellation,
              )
            : await AniListProvider.removeAnimeFromList(
                edit.key,
                token,
                cancellation,
              );
        collectionChanged = collectionChanged || changed;
        if (!current()) return;
        confirmed.add(edit.key);
      } catch (error) {
        if (!current()) return;
        // A network outage, revoked token or rate limit affects the whole
        // batch. Only an item-specific rejection can be skipped safely.
        final status = error is DioException ? error.response?.statusCode : null;
        if (error is DioException && status == 400 &&
            error.response?.data.toString().toLowerCase().contains('invalid token') == true) {
          rethrow;
        }
        if (error is! AniListEditRejected &&
            !const {400, 403, 404, 422}.contains(status)) {
          rethrow;
        }
        rejected[edit.key] = edit.value;
      }
    }
    if (!current()) return;
    final collection = await AniListProvider.getCollection(
      AnilistType.anime,
      cancelToken: cancellation,
    );
    if (!current()) return;
    final entries = <int, AniListLibraryEntry>{};
    for (final list in collection.entries) {
      if (list.value is! List) continue;
      for (final raw in list.value as List) {
        final entry = AniListLibraryEntry.fromCollection(raw, list.key);
        if (entry != null) entries[entry.id] = entry;
      }
    }
    final known = _known(owner)
      ..addAll(entries.keys)
      ..addAll(confirmed);
    final queued = _pending(owner);
    // A concurrent toggle must survive an older acknowledgement.
    for (final id in confirmed) {
      if (queued[id] == entries.containsKey(id)) queued.remove(id);
    }
    // Move failed edits behind unattempted work, even if all 20 failed.
    // Do not reorder or erase a newer toggle on the same title.
    for (final edit in rejected.entries) {
      if (queued[edit.key] == edit.value) {
        queued.remove(edit.key);
        queued[edit.key] = edit.value;
      }
    }
    final pendingByOwner = Map.of(_settingsMap(pendingKey));
    if (queued.isEmpty) {
      pendingByOwner.remove(owner);
    } else {
      pendingByOwner[owner] = queued;
    }
    await JiruHubStorage.settings.putAll({
      knownKey: {..._settingsMap(knownKey), owner: known.toList()},
      libraryKey: {
        'owner': owner,
        'entries': entries.values.map((entry) => entry.toRecord()).toList(),
      },
      pendingKey: pendingByOwner,
    });
    if (current()) {
      _lastOwner = owner;
      _lastRefresh = DateTime.now();
      if (collectionChanged) AniListProvider.collectionChanges.value++;
    }
    if (current() && rejected.isNotEmpty) {
      throw AniListChangesPending(rejected.keys);
    }
  }
}
