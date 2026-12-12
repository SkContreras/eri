import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hive_flutter/adapters.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/models/home_trailer_audio.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:path/path.dart' as p;

class JiruHubStorage {
  static late final Isar database;
  static late final Box<dynamic> settings;
  static HomeActivityStore? homeActivity;
  static DiscoveryResponseCache? discoveryResponses;
  static const int _lastDatabaseVersion = 2;
  static late String _path;

  static Future<void> ensureInitialized() async {
    _path = JiruHubDirectory.getDirectory;
    // 初始化设置
    // The path is already resolved by JiruHubDirectory, including probe overrides.
    Hive.init(_path);
    settings = await Hive.openBox<dynamic>("settings");
    final activity = HomeActivityStore(await Hive.openLazyBox<dynamic>("home_activity"));
    await activity.migrate(settings);
    homeActivity = activity;
    // Remote responses are disposable; a damaged optional cache must not prevent startup.
    try {
      discoveryResponses=DiscoveryResponseCache(await Hive.openLazyBox<dynamic>('discovery_responses'));
    }catch(_){discoveryResponses=null;}
    await _initSettings();

    // 初始化数据库
    database = await Isar.open(
      [
        FavoriteSchema,
        HistorySchema,
        ExtensionSettingSchema,
        MangaSettingSchema,
        JiruHubDetailSchema,
        TMDBSchema,
      ],
      directory: _path,
    );

    // 数据库升级
    await performMigrationIfNeeded();
  }

  static Future<void> performMigrationIfNeeded() async {
    final currentVersion = await getDatabaseVersion();
    debugPrint(currentVersion.toString());
    switch (currentVersion) {
      case 1:
        await migrateV1ToV2();
        break;
      case 2:
        return;
      default:
        throw Exception('Unknown version: $currentVersion');
    }

    // 更新到最新版本
    await settings.put(SettingKey.databaseVersion, _lastDatabaseVersion);
  }

  static Future<void> migrateV1ToV2() async {
    // Both collections are updated in one awaited transaction. A decoding or
    // write failure rolls back all database changes before the version advances.
    await database.writeTxn(() async {
      final tmdbList = await database.tMDBs.where().findAll();
      final localIds = <int, int>{};
      for (final tmdb in tmdbList) {
        final metadata = TMDBDetail.fromJson(jsonDecode(tmdb.data) as Map<String, dynamic>);
        tmdb.mediaType = metadata.mediaType;
        localIds[tmdb.tmdbID] = tmdb.id;
      }
      final details = await database.jiruHubDetails.where().findAll();
      final changed = <JiruHubDetail>[];
      for (final detail in details) {
        final localId = localIds[detail.tmdbID];
        if (localId != null && localId != detail.tmdbID) {
          detail.tmdbID = localId;
          changed.add(detail);
        }
      }
      if (tmdbList.isNotEmpty) await database.tMDBs.putAll(tmdbList);
      if (changed.isNotEmpty) await database.jiruHubDetails.putAll(changed);
    });
  }

  // 获取数据库版本
  static Future<int> getDatabaseVersion() async {
    // 先获取数据库版本
    final Object? version = settings.get(SettingKey.databaseVersion);
    // 如果没有版本号，并且没有数据库文件说明是第一次使用，返回最新的数据库版本
    if (version == null) {
      final path = JiruHubDirectory.getDirectory;
      final dbPath = p.join(path, 'default.isar');
      if (File(dbPath).existsSync()) {
        return 1;
      }
      // 设置数据库版本并返回最新版本
      await settings.put(SettingKey.databaseVersion, _lastDatabaseVersion);
      return _lastDatabaseVersion;
    }
    // 如果有版本号，返回版本号
    if (version is int) return version;
    throw FormatException('Invalid database version', version);
  }

  static Future<void> _initSettings() async {
    // Fix wrong repo URL if saved from a previous run
    const correctRepoUrl = "https://raw.githubusercontent.com/jephersonRD/JiruHub/main";
    final savedUrl = settings.get(SettingKey.jiruhubRepoUrl);
    if (savedUrl != null && savedUrl.toString().contains("jephersonrd.github.io")) {
      await settings.put(SettingKey.jiruhubRepoUrl, correctRepoUrl);
    }
    await _initSetting(SettingKey.jiruhubRepoUrl, correctRepoUrl);
    await _initSetting(SettingKey.tmdbKey, "");
    await _initSetting(SettingKey.autoCheckUpdate, true);
    await _initSetting(SettingKey.language, 'en');
    await _initSetting(SettingKey.novelFontSize, 18.0);
    await _initSetting(SettingKey.theme, 'system');
    await _initSetting(SettingKey.enableNSFW, false);
    await _initSetting(SettingKey.videoPlayer, 'built-in');
    await _initSetting(SettingKey.episodeRenderMode, 'auto');
    await _initSetting(SettingKey.listMode, "grid");
    await _initSetting(SettingKey.keyI, 10.0);
    await _initSetting(SettingKey.keyJ, -10.0);
    await _initSetting(SettingKey.arrowLeft, -2.0);
    await _initSetting(SettingKey.arrowRight, 2.0);
    await _initSetting(SettingKey.readingMode, "standard");
    await _initSetting(SettingKey.aniListToken, '');
    await _initSetting(SettingKey.aniListUserId, '');
    await _initSetting(SettingKey.autoTracking, true);
    await _initSetting(SettingKey.homeConsentAnswered, false);
    await _initSetting(SettingKey.homeOnlineDiscovery, false);
    await _initSetting(SettingKey.homeMetadata, false);
    await _initSetting(SettingKey.discoverOnlineMetadata, false);
    await _initSetting(SettingKey.animeThemesEnabled, false);
    await _initSetting(SettingKey.homeTmdbArtwork, false);
    await _initSetting(SettingKey.homeYouTubePreview, false);
    await _initSetting(SettingKey.homePreviewSeconds, 0);
    await _initSetting(SettingKey.homeFullPreview, false);
    await _initSetting(SettingKey.homePerformanceProfile, 'balanced');
    await _initSetting(SettingKey.homeRotation, true);
    await _initSetting(SettingKey.homeAnimations, true);
    await _initSetting(SettingKey.homeRecommendationCount, 6);
    await _initSetting(SettingKey.homeRotationSeconds, 12);
    await _initSetting(SettingKey.windowSize, "1280,720");
    await _initSetting(SettingKey.androidWebviewUA,
        "Mozilla/5.0 (Linux; Android 13; Android) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.6099.43 Mobile Safari/537.36");
    await _initSetting(SettingKey.windowsWebviewUA,
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36 Edg/120.0.0.0");
    await _initSetting(SettingKey.proxy, '');
    await _initSetting(SettingKey.proxyType, 'DIRECT');
    await _initSetting(SettingKey.saveLog, true);
    await _initSetting(SettingKey.subtitleFontSize, 46.0);
    await _initSetting(SettingKey.subtitleFontColor, Colors.white.value);
    await _initSetting(SettingKey.subtitleFontWeight, 'bold');
    await _initSetting(SettingKey.subtitleBackgroundColor, Colors.black.value);
    await _initSetting(SettingKey.subtitleBackgroundOpacity, 0.5);
    await _initSetting(SettingKey.subtitleTextAlign, TextAlign.center.index);
  }

  static Future<void> _initSetting(String key, dynamic value) async {
    if (!settings.containsKey(key)) {
      await settings.put(key, value);
    }
  }

  // Defaults apply only when no choice has been saved. YouTube and metadata
  // consent remain independent gates, including on a fresh install.
  static bool get homeAutoplay =>
      settings.get(SettingKey.homeAutoplay, defaultValue: true) == true;
  static bool get detailAutoplay =>
      settings.get(SettingKey.detailAutoplay, defaultValue: true) == true;
  static HomeTrailerAudio get trailerAudio =>
      HomeTrailerAudio.parse(settings.get(SettingKey.homeTrailerAudio));

  static Future<void> setTrailerSound(bool enabled) => setSetting(
    SettingKey.homeTrailerAudio, trailerAudio.withSound(enabled).toMap(),
  );

  /// Grant only the online services. Never overwrite playback preferences.
  /// Deferring consent records the answer without changing existing preferences.
  static Map<String, bool> homeConsentSettings({required bool allow}) => {
    if (allow) ...{
      SettingKey.homeOnlineDiscovery: true,
      SettingKey.homeMetadata: true,
      SettingKey.homeYouTubePreview: true,
      SettingKey.homeTmdbArtwork: true,
    },
    SettingKey.homeConsentAnswered: true,
  };

  static Future<void> setSetting(String key, dynamic value) async {
    await settings.put(key, value);
  }

  static dynamic getSetting(String key) {
    return settings.get(key);
  }

  static String? getUASetting() {
    final key = Platform.isAndroid ? SettingKey.androidWebviewUA : SettingKey.windowsWebviewUA;
    final Object? value = settings.get(key);
    return value is String ? value : null;
  }

  static Future<void> setUASetting(String value) => setSetting(
    Platform.isAndroid?SettingKey.androidWebviewUA:SettingKey.windowsWebviewUA,value);
}

class SettingKey {
  static const theme = "Theme";
  static const jiruhubRepoUrl = "JiruHubRepoUrl";
  static const tmdbKey = 'TMDBKey';
  static const autoCheckUpdate = 'AutoCheckUpdate';
  static const language = 'Language';
  static const novelFontSize = 'NovelFontSize';
  static const enableNSFW = 'EnableNSFW';
  static const extensionEnabledPrefix = 'ExtensionEnabled:';
  static const videoPlayer = 'VideoPlayer';
  static const episodeRenderMode = 'SameeriEpisodeRenderMode';
  static const databaseVersion = 'DatabaseVersion';
  static const detailSpoilers = 'detailHideSpoilers';
  static const detailAutoplay = 'detailAutoplay';
  static const listMode = 'ListMode';
  static const keyI = 'KeyI';
  static const keyJ = 'KeyJ';
  static const arrowLeft = 'Arrowleft';
  static const arrowRight = 'Arrowright';
  static const readingMode = 'ReadingMode';
  static const aniListToken = 'AniListToken';
  static const aniListUserId = 'AniListUserId';
  static const autoTracking = 'AutoTracking';
  static const homeOnlineDiscovery = 'SameeriHomeOnlineDiscovery';
  static const homeTmdbArtwork = 'SameeriHomeTmdbArtwork';
  static const homeMetadata = 'SameeriHomeMetadata';
  static const discoverOnlineMetadata = 'SameeriDiscoverOnlineMetadata';
  static const animeThemesEnabled = 'SameeriAnimeThemesEnabled';
  static const musicFavorites = 'SameeriMusicFavoritesV1';
  static const homeRotation = 'SameeriHomeRotation';
  static const homeAnimations = 'SameeriHomeAnimations';
  static const homeRecommendationCount = 'SameeriHomeRecommendationCount';
  static const homeRotationSeconds = 'SameeriHomeRotationSeconds';
  static const homeImdbRatings = 'SameeriHomeImdbRatings';
  static const homeRecommendationHistory = 'SameeriHomeRecommendationHistory';
  static const homePlaybackTaste = 'SameeriHomePlaybackTaste';
  static const homeTrailerAudio = 'SameeriHomeTrailerAudio';
  static const episodeProgress = 'SameeriEpisodeProgressV1';
  static const homeFeedback = 'SameeriHomeFeedback';
  static const homePerformanceProfile = 'SameeriHomePerformanceProfile';
  static const homeTastePicks = 'SameeriHomeTastePicks';
  static const homePersonalRatings = 'SameeriHomePersonalRatings';
  static const homeConsentAnswered = 'SameeriHomeConsentAnswered';
  static const homeYouTubePreview = 'SameeriHomeYouTubePreview';
  static const homeFullPreview = 'SameeriHomeFullPreview';
  static const homePreviewSeconds = 'SameeriHomePreviewSeconds';
  static const homeAutoplay = 'SameeriHomeAutoplay';
  static const homeLastRecommendation = 'SameeriHomeLastRecommendation';
  static const windowSize = 'WindowsSize';
  static const windowPosition = 'WindowsPosition';
  static const androidWebviewUA = "AndroidWebviewUA";
  static const windowsWebviewUA = "WindowsWebviewUA";
  static const proxy = "Proxy";
  static const proxyType = "ProxyType";
  static const saveLog = "SaveLog";
  static const subtitleFontSize = "SubtitleFontSize";
  static const subtitleFontWeight = "SubtitleFontWeight";
  static const subtitleFontColor = "SubtitleFontColor";
  static const subtitleBackgroundColor = "SubtitleBackgroundColor";
  static const subtitleBackgroundOpacity = "SubtitleBackgroundOpacity";
  static const subtitleTextAlign = "SubtitleTextAlign";
  static const subtitleLastLanguageSelected = "SubtitleLastLanguageSelected";
  static const subtitleLastTitleSelected = "SubtitleLastTitleSelected";
}
