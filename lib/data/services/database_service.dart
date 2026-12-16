import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:isolate';

import 'package:isar/isar.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class DatabaseService {
  static final db = JiruHubStorage.database;

  static Future<bool> toggleFavorite({
    required String package,
    required String url,
    required String name,
    String? cover,
  }) async {
    return _writeFavorite(package: package, url: url, name: name, cover: cover, toggle: true);
  }

  static Future<bool> addFavorite({
    required String package, required String url, required String name, String? cover,
  }) => _writeFavorite(package: package, url: url, name: name, cover: cover, toggle: false);

  static Future<bool> _writeFavorite({
    required String package, required String url, required String name, String? cover,
    required bool toggle,
  }) async {
    return db.writeTxn(() async {
      final existing = db.favorites.where().packageUrlEqualTo(package, url);
      if (toggle) {
        if (await existing.deleteAll() != 0) return false;
      } else if (await existing.isNotEmpty()) {
        return true;
      }
      final runtime = ExtensionUtils.runtimes[package];
      if (runtime == null) {
        throw Exception('extension not found');
      }
      final extension = runtime.extension;
      await db.favorites.put(
        Favorite()
          ..cover = cover
          ..title = name
          ..package = extension.package
          ..type = extension.type
          ..url = url,
      );
      return true;
    });
  }

  /// A link or destination can change while the heart action is waiting for
  /// the write lock. Abort the whole removal if even one row has changed.
  static Future<bool> removeFavorites(
    List<Favorite> expected, {
    required bool Function(Favorite row, int? linkedId) matches,
  }) async {
    if (expected.isEmpty) return false;
    return db.writeTxn(() async {
      final ids = expected.map((row) => row.id).toList(growable: false);
      final actual = await db.favorites.getAll(ids);
      final links = <int, int?>{};
      for (final (index, row) in actual.indexed) {
        final previous = expected[index];
        if (row == null || row.package != previous.package ||
            row.url != previous.url || row.type != previous.type) {
          return false;
        }
        if (row.type == ExtensionType.bangumi) {
          links[row.id] = await linkedAniListId(row.package, row.url);
        }
      }
      if (!expected.every((row) => matches(row, links[row.id]))) return false;
      await db.favorites.deleteAll(ids);
      return true;
    });
  }

  static Future<bool> isFavorite({
    required String package,
    required String url,
  }) async {
    return db.favorites.where().packageUrlEqualTo(package, url).isNotEmpty();
  }

  static Future<List<Favorite>> getFavoritesByType({
    ExtensionType? type,
    int? limit,
  }) async {
    if (type == null) {
      final query = db.favorites.where(sort: Sort.desc).anyDate();
      if (limit != null) {
        return query.limit(limit).findAll();
      }
      return query.findAll();
    }
    final query = db.favorites.where(sort: Sort.desc).typeEqualToAnyDate(type);
    if (limit != null) {
      return query.limit(limit).findAll();
    }
    return query.findAll();
  }

  // 历史记录
  static Future<List<History>> getHistorysByType({ExtensionType? type}) async {
    if (type == null) {
      return db.historys.where().sortByDateDesc().findAll();
    }
    return db.historys.filter().typeEqualTo(type).sortByDateDesc().findAll();
  }

  static Future<History?> getHistoryByPackageAndUrl(
    String package,
    String url,
  ) async {
    final matches = await db.historys
        .where()
        .packageUrlEqualTo(package, url)
        .findAll();
    // Preserve the first primary ID from the old scan, including duplicate
    // legacy destinations. Only indexed matches are materialized here.
    History? first;
    for (final match in matches) {
      if (first == null || match.id < first.id) first = match;
    }
    return first;
  }

  /// Only the latest matching anime history is needed for legacy migration.
  static Future<History?> getLatestAnimeHistory(String package, String url) =>
      db.historys
          .where()
          .packageUrlEqualTo(package, url)
          .filter()
          .typeEqualTo(ExtensionType.bangumi)
          .sortByDateDesc()
          .findFirst();

  static Future<List<JiruHubDetail>> getRecentCatalogDetails() => db
      .jiruHubDetails
      .where(sort: Sort.desc)
      .anyUpdateTime()
      .limit(60)
      .findAll();

  /// Batch the visible posters' saved pages using the existing composite index.
  /// It is non-unique, so getAllByIndex cannot be used for legacy duplicates.
  static Future<List<JiruHubDetail>> getCatalogDetailsForSources(
    List<({String package, String url})> sources,
  ) {
    if (sources.isEmpty) return Future.value([]);
    return db.jiruHubDetails
        .where()
        .anyOf<({String package, String url}), void>(
          sources,
          (query, source) =>
              query.packageUrlEqualTo(source.package, source.url),
        )
        .findAll();
  }

  static Future<int?> linkedAniListId(String package, String url) async {
    final value = await db.jiruHubDetails.where()
        .packageUrlEqualTo(package, url).aniListIDProperty().findFirst();
    final id = int.tryParse(value ?? '');
    return id != null && id > 0 ? id : null;
  }

  /// Skip the large episode payloads of details without a manual link.
  static Future<List<JiruHubDetail>> getLinkedDetails(
    List<({String package, String url})> sources,
  ) => db.jiruHubDetails.where()
      .anyOf<({String package, String url}), void>(
        sources, (query, key) => query.packageUrlEqualTo(key.package, key.url),
      )
      .filter().aniListIDIsNotNull().not().aniListIDEqualTo('')
      .findAll();

  // Isar 3 does not aggregate primary IDs like regular integer properties.
  // Materialize only matching IDs, leaving any legacy duplicates untouched.
  static Id _destinationId(List<Id> ids) =>
      ids.isEmpty ? Isar.autoIncrement : ids.reduce((a, b) => a < b ? a : b);

  // 更新历史

  static Future<Id> putHistory(History history) async {
    // These composite indexes are deliberately non-unique for legacy data.
    // Resolve and write under the same lock.
    return db.writeTxn(() async {
      final ids = await db.historys
          .where()
          .packageUrlEqualTo(history.package, history.url)
          .idProperty()
          .findAll();
      return db.historys.put(history..id = _destinationId(ids));
    });
  }

  // 删除历史
  static Future<void> deleteHistoryByPackageAndUrl(
    String package,
    String url,
  ) async {
    await db.writeTxn(
      () => db.historys.where().packageUrlEqualTo(package, url).deleteAll(),
    );
    await EpisodeProgressStore.remove(package, url);
    await PlaybackTasteStore.remove(package, url);
  }

  // 删除全部历史
  static Future<void> deleteAllHistory() async {
    await db.writeTxn(() => db.historys.where().deleteAll());
    await EpisodeProgressStore.clear();
    await PlaybackTasteStore.clear();
  }

  // 扩展设置
  // 获取扩展设置
  static Future<List<ExtensionSetting>> getExtensionSettings(
    String package,
  ) async {
    final settings = await db.extensionSettings
        .where()
        .packageEqualToAnyKey(package)
        .findAll();
    settings.sort((a, b) => a.id.compareTo(b.id));
    return settings;
  }

  // 更新扩展设置
  static Future<Id?> putExtensionSetting(
    String package,
    String key,
    String value,
  ) async {
    var changed = false;
    final id = await db.writeTxn(() async {
      final setting = await getExtensionSetting(package, key);
      if (setting == null || setting.value == value) return setting?.id;
      setting.value = value;
      changed = true;
      return db.extensionSettings.put(setting);
    });
    if (changed) {
      CatalogPageCache.shared.invalidatePackage(package);
      CatalogDetailCache.shared.invalidatePackage(package);
    }
    return id;
  }

  // 获取扩展设置
  static Future<ExtensionSetting?> getExtensionSetting(
    String package,
    String key,
  ) async {
    return db.extensionSettings
        .where()
        .packageKeyEqualTo(package, key)
        .findFirst();
  }

  // 添加扩展设置
  static Future<Id> registerExtensionSetting(
    ExtensionSetting extensionSetting,
  ) async {
    if (extensionSetting.type == ExtensionSettingType.radio &&
        extensionSetting.options == null) {
      throw Exception('options is null');
    }

    return db.writeTxn(() async {
      final old = await getExtensionSetting(
        extensionSetting.package,
        extensionSetting.key,
      );
      if (old == null) return db.extensionSettings.put(extensionSetting);
      if (old.type == extensionSetting.type &&
          old.defaultValue == extensionSetting.defaultValue &&
          old.description == extensionSetting.description &&
          old.options == extensionSetting.options &&
          old.title == extensionSetting.title)
        return old.id;
      if (old.type != extensionSetting.type) {
        old.type = extensionSetting.type;
        old.value = extensionSetting.defaultValue;
      }
      old.defaultValue = extensionSetting.defaultValue;
      old.description = extensionSetting.description;
      old.options = extensionSetting.options;
      old.title = extensionSetting.title;
      return db.extensionSettings.put(old);
    });
  }

  // 清理不需要的扩展设置
  static Future<void> cleanExtensionSettings(
    String package,
    List<String> keys,
  ) async {
    final keep = keys.toSet();
    await db.writeTxn(() async {
      final rows = await db.extensionSettings
          .where()
          .packageEqualToAnyKey(package)
          .findAll();
      final ids = [
        for (final row in rows)
          if (!keep.contains(row.key)) row.id,
      ];
      if (ids.isNotEmpty) await db.extensionSettings.deleteAll(ids);
    });
  }

  // 获取漫画阅读模式
  static Future<MangaReadMode> getMnagaReaderType(
    String url,
    MangaReadMode defaultMode,
  ) {
    return db.mangaSettings
        .where()
        .urlEqualTo(url)
        .findFirst()
        .then((value) => value?.readMode ?? defaultMode);
  }

  // 设置漫画阅读模式
  static Future<Id> setMangaReaderType(String url, MangaReadMode readMode) {
    return db.writeTxn(
      () => db.mangaSettings.putByUrl(
        MangaSetting()
          ..url = url
          ..readMode = readMode,
      ),
    );
  }

  static final _bindingChanges =
      StreamController<({String package, String url, int? id})>.broadcast();

  /// Emit after committing a changed AniList link. Ordinary metadata writes
  /// must not force every open library to reread the entire collection.
  static Stream<({String package, String url, int? id})> get bindingChanges =>
      _bindingChanges.stream;

  /// Explicitly associate a previously unidentified local favorite. Recheck
  /// both rows in the transaction so a stale suggestion cannot replace a link.
  static Future<bool> linkUnidentifiedFavorite(Favorite item, int mediaId) async {
    if (mediaId <= 0 || item.type != ExtensionType.bangumi) return false;
    final linked = await db.writeTxn(() async {
      final current = await db.favorites.get(item.id);
      if (current == null || current.package != item.package ||
          current.url != item.url || current.type != item.type) {
        return false;
      }
      final detail = await getJiruHubDetail(item.package, item.url);
      if ((int.tryParse(detail?.aniListID ?? '') ?? 0) > 0) return false;
      final row = detail ?? (JiruHubDetail()
        ..package = item.package
        ..url = item.url
        ..data = jsonEncode(ExtensionDetail(title: item.title, cover: item.cover).toJson()));
      await db.jiruHubDetails.put(row..aniListID = mediaId.toString());
      return true;
    });
    if (linked) _bindingChanges.add((package: item.package, url: item.url, id: mediaId));
    return linked;
  }

  // 存储 JiruHubDetail
  static Future<Id> putJiruHubDetail(
    String package,
    String url,
    ExtensionDetail extensionDetail, {
    int? tmdbID,
    String? anilistID,
    bool preserveAniListLink = false,
  }) async {
    // Prepare large episode lists outside the write lock.
    final size =
        extensionDetail.episodes?.fold<int>(0, (n, g) => n + g.urls.length) ??
        0;
    final payload =
        size >= 256 || (extensionDetail.desc?.length ?? 0) >= _largeJson
        ? await Isolate.run(() => jsonEncode(extensionDetail.toJson()))
        : jsonEncode(extensionDetail.toJson());
    int? previous;
    var next = int.tryParse(anilistID ?? '');
    final id = await db.writeTxn(() async {
      final ids = await db.jiruHubDetails
          .where()
          .packageUrlEqualTo(package, url)
          .idProperty()
          .findAll();
      if (ids.isNotEmpty && (preserveAniListLink || _bindingChanges.hasListener)) {
        final old = await db.jiruHubDetails.where()
            .idEqualTo(_destinationId(ids)).aniListIDProperty().findFirst();
        previous = int.tryParse(old ?? '');
        // A remote detail or TMDB response can arrive after a manual edit.
        if (preserveAniListLink) {
          anilistID = old;
          next = previous;
        }
      }
      return db.jiruHubDetails.put(
        JiruHubDetail()
          ..id = _destinationId(ids)
          ..data = payload
          ..package = package
          ..tmdbID = tmdbID
          ..url = url
          ..aniListID = anilistID,
      );
    });
    if (previous != next) _bindingChanges.add((package: package, url: url, id: next));
    return id;
  }

  // 获取 JiruHubDetail
  static Future<JiruHubDetail?> getJiruHubDetail(
    String package,
    String url,
  ) async {
    return db.jiruHubDetails
        .where()
        .packageUrlEqualTo(package, url)
        .findFirst();
  }

  /// Recover the provider page for a direct episode after the JS runtime restarts.
  static Future<String?> savedEpisodePage(
    String package,
    String episodeUrl,
  ) async {
    final matches = db.jiruHubDetails
        .where()
        .packageEqualToAnyUrl(package)
        .filter()
        .dataContains(jsonEncode(episodeUrl))
        .sortByUpdateTimeDesc();
    for (var offset = 0; ; offset += 8) {
      final batch = await matches.offset(offset).limit(8).findAll();
      for (final cached in batch) {
        try {
          final detail = ExtensionDetail.fromJson(
            jsonDecode(cached.data) as Map<String, dynamic>,
          );
          if (detail.episodes?.any(
                (group) =>
                    group.urls.any((episode) => episode.url == episodeUrl),
              ) ==
              true)
            return cached.url;
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
      if (batch.length < 8) return null;
    }
  }

  // 更新 TMDB 数据
  static Future<Id> putTMDBDetail(
    int tmdbID,
    TMDBDetail tmdbDetail,
    String mediaType,
  ) async {
    final payload =
        tmdbDetail.images.length >= 256 ||
            (tmdbDetail.overview?.length ?? 0) >= _largeJson
        ? await Isolate.run(() => jsonEncode(tmdbDetail.toJson()))
        : jsonEncode(tmdbDetail.toJson());
    return db.writeTxn(
      () => db.tMDBs.putByTmdbID(
        TMDB()
          ..data = payload
          ..tmdbID = tmdbID
          ..mediaType = mediaType,
      ),
    );
  }

  // Read distinct local IDs in one Isar operation, not one query per anime.
  static Future<Map<int, TMDBDetail>> getTMDBDetails(Iterable<int> ids) async {
    final keys = ids.where((id) => id >= 0).toSet().toList();
    if (keys.isEmpty) return {};
    final rows = await db.tMDBs.getAll(keys);
    final size = rows.fold<int>(0, (n, row) => n + (row?.data.length ?? 0));
    return size >= _largeJson
        ? Isolate.run(() => _decodeBatch(keys, rows))
        : _decodeBatch(keys, rows);
  }

  static const _largeJson = 128 * 1024;
  static Map<int, TMDBDetail> _decodeBatch(List<int> keys, List<TMDB?> rows) {
    return {
      for (var i = 0; i < keys.length; i++)
        if (_decodeTMDB(rows[i]) case final detail?) keys[i]: detail,
    };
  }

  static TMDBDetail? _decodeTMDB(TMDB? tmdb) {
    if (tmdb == null) return null;
    try {
      return TMDBDetail.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(tmdb.data) as Map<String, dynamic>,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<TMDBDetail?> getTMDBDetail(int tmdbID) async {
    final row = await db.tMDBs.get(tmdbID);
    if (row != null && row.data.length >= _largeJson)
      return Isolate.run(() => _decodeTMDB(row));
    return _decodeTMDB(row);
  }
}
