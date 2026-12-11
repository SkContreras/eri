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
  });

  final int id;
  final String title, status;
  final int progress;
  final bool adult;
  final String? cover;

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
      title: title,
      status: status,
      progress: raw['progress'] is int ? raw['progress'] as int : 0,
      adult: raw['adult'] == true,
      cover: raw['cover'] is String ? raw['cover'] as String : null,
    );
  }

  static AniListLibraryEntry? fromCollection(Object? item, String status) {
    if (item is! Map || item['media'] is! Map) return null;
    final media = item['media'] as Map;
    return fromRecord({
      'id': media['id'],
      'title': (media['title'] as Map?)?['userPreferred'],
      'status': item['status'] ?? status,
      'progress': item['progress'],
      'cover': (media['coverImage'] as Map?)?['large'],
      'adult': media['isAdult'],
    });
  }

  Map<String, Object?> toRecord() => {
    'id': id,
    'title': title,
    'status': status,
    'progress': progress,
    'cover': cover,
    'adult': adult,
  };
}

/// Mirrors AniList independently of local favorites and retains pending additions per account.
class AniListLibrarySync {
  static final shared = AniListLibrarySync();
  static const libraryKey = 'sameeri.anilist.library.v1';
  static const pendingKey = 'sameeri.anilist.pending.v1';

  String? _activeToken;
  CancelToken? _cancellation;
  Future<void>? _flight;

  static bool get connected => AniListProvider.anilistToken.isNotEmpty;

  static Map _settingsMap(String key) {
    final value = JiruHubStorage.settings.get(key);
    return value is Map ? value : const {};
  }

  List<AniListLibraryEntry> get entries {
    if (!connected || AniListProvider.userid.isEmpty) return const [];
    final stored = _settingsMap(libraryKey);
    final items = stored['entries'];
    if (stored['owner'] != AniListProvider.userid || items is! List)
      return const [];
    final allowAdult = JiruHubStorage.getSetting(SettingKey.enableNSFW) == true;
    return items
        .map(AniListLibraryEntry.fromRecord)
        .whereType<AniListLibraryEntry>()
        .where((entry) => allowAdult || !entry.adult)
        .toList(growable: false);
  }

  Set<int> _pending(String owner) {
    final raw = _settingsMap(pendingKey)[owner];
    return raw is List
        ? raw.whereType<int>().where((id) => id > 0).toSet()
        : <int>{};
  }

  Future<void> _savePending(String owner, Set<int> items) {
    final all = Map.of(_settingsMap(pendingKey));
    if (items.isEmpty) {
      all.remove(owner);
    } else {
      all[owner] = items.toList();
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

  Future<void> addFavorite(int mediaId) async {
    final token = AniListProvider.anilistToken;
    if (mediaId <= 0 || token.isEmpty) return;
    final owner = await _owner(token);
    await _savePending(owner, _pending(owner)..add(mediaId));
    if (token != AniListProvider.anilistToken) return;
    await refresh();
    // An in-flight refresh may have captured its outgoing batch before this add.
    if (token == AniListProvider.anilistToken &&
        _pending(owner).contains(mediaId))
      await refresh();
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
    Object? pushError;
    StackTrace? pushStack;
    try {
      for (final id in _pending(owner)) {
        if (!current()) return;
        await AniListProvider.addAnimeToPlanning(id, token, cancellation);
        if (!current()) return;
        await _savePending(owner, _pending(owner)..remove(id));
      }
    } catch (error, stack) {
      pushError = error;
      pushStack = stack;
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
    await JiruHubStorage.settings.put(libraryKey, {
      'owner': owner,
      'entries': entries.values.map((entry) => entry.toRecord()).toList(),
    });
    if (pushError != null) Error.throwWithStackTrace(pushError, pushStack!);
  }
}
