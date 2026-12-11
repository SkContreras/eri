import 'package:jiruhub/data/services/catalog_page_cache.dart';
import 'package:jiruhub/data/services/catalog_detail_cache.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/data/services/episode_progress_store.dart';
import 'dart:convert';

import 'package:fluent_ui/fluent_ui.dart';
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
    return db.writeTxn(() async {
      if (await isFavorite(
        package: package,
        url: url,
      )) {
        await db.favorites
            .where()
            .packageUrlEqualTo(package, url)
            .deleteAll();
        return false;
      } else {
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
      }
    });
  }

  static Future<void> deleteFavoritesByIds(List<Id> ids)async{
    if(ids.isNotEmpty)await db.writeTxn(()=>db.favorites.deleteAll(ids));
  }

  static Future<bool> isFavorite({
    required String package,
    required String url,
  }) async {
    return (await db.favorites
            .where()
            .packageUrlEqualTo(package, url)
            .findFirst()) !=
        null;
  }

  static Future<List<Favorite>> getFavoritesByType({
    ExtensionType? type,
    int? limit,
  }) async {
    if (type == null) {
      final query = db.favorites.where().sortByDateDesc();
      if (limit != null) {
        return query.limit(limit).findAll();
      }
      return query.findAll();
    }
    final query = db.favorites.filter().typeEqualTo(type).sortByDateDesc();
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
      String package, String url) async {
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
  static Future<History?> getLatestAnimeHistory(String package,String url) =>
      db.historys.where().packageUrlEqualTo(package,url)
          .filter().typeEqualTo(ExtensionType.bangumi).sortByDateDesc().findFirst();

  static Future<List<JiruHubDetail>> getRecentCatalogDetails() =>
      db.jiruHubDetails.where().sortByUpdateTimeDesc().limit(60).findAll();

  /// Batch the visible posters' saved pages using the existing composite index.
  /// It is non-unique, so getAllByIndex cannot be used for legacy duplicates.
  static Future<List<JiruHubDetail>> getCatalogDetailsForSources(
    List<({String package, String url})> sources,
  ) {
    if (sources.isEmpty) return Future.value([]);
    return db.jiruHubDetails.where().anyOf(sources,
      (query, source) => query.packageUrlEqualTo(source.package, source.url),
    ).findAll();
  }

  // 更新历史

  static Future<Id> putHistory(History history) async {
    return db.writeTxn(() => db.historys.putByIndex(r'package&url', history));
  }

  // 删除历史
  static Future<void> deleteHistoryByPackageAndUrl(
      String package, String url) async {
    await db.writeTxn(
      () => db.historys
          .where()
          .packageUrlEqualTo(package, url)
          .deleteAll(),
    );
    await EpisodeProgressStore.remove(package,url);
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
  static Future<List<ExtensionSetting>> getExtensionSettings(String package) async {
    final settings = await db.extensionSettings.where()
        .packageEqualToAnyKey(package).findAll();
    settings.sort((a, b) => a.id.compareTo(b.id));
    return settings;
  }

  // 更新扩展设置
  static Future<Id?> putExtensionSetting(
      String package, String key, String value) async {
    final extensionSetting = await getExtensionSetting(package, key);
    if (extensionSetting == null) {
      return null;
    }
    if(extensionSetting.value==value)return extensionSetting.id;
    extensionSetting.value = value;
    final id=await db.writeTxn(() => db.extensionSettings.put(extensionSetting));
    CatalogPageCache.shared.invalidatePackage(package);
    CatalogDetailCache.shared.invalidatePackage(package);
    return id;
  }

  // 获取扩展设置
  static Future<ExtensionSetting?> getExtensionSetting(
      String package, String key) async {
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

    final extSetting = await getExtensionSetting(
        extensionSetting.package, extensionSetting.key);
    // 如果不存在相同设置，则添加
    if (extSetting == null) {
      return db.writeTxn(() => db.extensionSettings.put(extensionSetting));
    }

    extSetting.defaultValue = extensionSetting.defaultValue;

    // 如果类型不同，重置值
    if (extSetting.type != extensionSetting.type) {
      extSetting.type = extensionSetting.type;
      extSetting.value = extensionSetting.defaultValue;
    }
    extSetting.defaultValue = extensionSetting.defaultValue;
    extSetting.description = extensionSetting.description;
    extSetting.options = extensionSetting.options;
    extSetting.title = extensionSetting.title;

    return db.writeTxn(
      () => db.extensionSettings.putByIndex(r'package&key', extSetting),
    );
  }

  // 清理不需要的扩展设置
  static Future<void> cleanExtensionSettings(
    String package,
    List<String> keys,
  ) async {
    // 需要删除的 id;
    final ids = <int>[];

    final extSettings =
        await db.extensionSettings.where().packageEqualToAnyKey(package).findAll();

    for (final extSetting in extSettings) {
      if (!keys.contains(extSetting.key)) {
        ids.add(extSetting.id);
      }
    }

    return db.writeTxn(() => db.extensionSettings.deleteAll(ids));
  }

  // 获取漫画阅读模式
  static Future<MangaReadMode> getMnagaReaderType(
      String url, MangaReadMode defaultMode) {
    return db.mangaSettings.where().urlEqualTo(url).findFirst().then(
          (value) => value?.readMode ?? defaultMode,
        );
  }

  // 设置漫画阅读模式
  static Future<Id> setMangaReaderType(
    String url,
    MangaReadMode readMode,
  ) {
    return db.writeTxn(
      () => db.mangaSettings.putByUrl(
        MangaSetting()
          ..url = url
          ..readMode = readMode,
      ),
    );
  }

  // 存储 JiruHubDetail
  static Future<Id> putJiruHubDetail(
    String package,
    String url,
    ExtensionDetail extensionDetail, {
    int? tmdbID,
    String? anilistID,
  }) {
    return db.writeTxn(
      () => db.jiruHubDetails.putByIndex(
        r'package&url',
        JiruHubDetail()
          ..data = jsonEncode(extensionDetail.toJson())
          ..package = package
          ..tmdbID = tmdbID
          ..url = url
          ..aniListID = anilistID,
      ),
    );
  }

  // 获取 JiruHubDetail
  static Future<JiruHubDetail?> getJiruHubDetail(
    String package,
    String url,
  ) async {
    return db.jiruHubDetails.where().packageUrlEqualTo(package, url).findFirst();
  }

  /// Recover the provider page for a direct episode after the JS runtime restarts.
  static Future<String?> savedEpisodePage(String package, String episodeUrl) async {
    final matches = db.jiruHubDetails.where().packageEqualToAnyUrl(package)
        .filter().dataContains(jsonEncode(episodeUrl)).sortByUpdateTimeDesc();
    for (var offset = 0; ; offset += 8) {
      final batch = await matches.offset(offset).limit(8).findAll();
      for (final cached in batch) {
        try {
          final detail = ExtensionDetail.fromJson(jsonDecode(cached.data) as Map<String, dynamic>);
          if (detail.episodes?.any((group) =>
              group.urls.any((episode) => episode.url == episodeUrl)) == true) return cached.url;
        } on FormatException { continue; }
        on TypeError { continue; }
      }
      if (batch.length < 8) return null;
    }
  }

  // 更新 TMDB 数据
  static Future<Id> putTMDBDetail(
    int tmdbID,
    TMDBDetail tmdbDetail,
    String mediaType,
  ) {
    return db.writeTxn(
      () => db.tMDBs.putByTmdbID(
        TMDB()
          ..data = jsonEncode(tmdbDetail.toJson())
          ..tmdbID = tmdbID
          ..mediaType = mediaType,
      ),
    );
  }

  // Read distinct local IDs in one Isar operation, not one query per anime.
  static Future<Map<int,TMDBDetail>> getTMDBDetails(Iterable<int> ids) async {
    final keys=ids.where((id)=>id>=0).toSet().toList();
    if(keys.isEmpty)return {};
    final rows=await db.tMDBs.getAll(keys);
    return {for(var i=0;i<keys.length;i++)
      if(_decodeTMDB(rows[i]) case final detail?)keys[i]:detail};
  }

  static TMDBDetail? _decodeTMDB(TMDB? tmdb){
    if(tmdb==null)return null;
    try{return TMDBDetail.fromJson(
      Map<String,dynamic>.from(jsonDecode(tmdb.data) as Map<String,dynamic>));}
    catch(_){return null;}
  }
  static Future<TMDBDetail?> getTMDBDetail(int tmdbID) async =>
    _decodeTMDB(await db.tMDBs.get(tmdbID));
}
