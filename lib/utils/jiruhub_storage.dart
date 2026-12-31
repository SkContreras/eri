import 'package:jiruhub/edition.dart';
import 'dart:convert';
import 'package:jiruhub/services/accounts/credentials.dart';
import 'package:jiruhub/services/watch_party/guild_directory.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:hive_flutter/adapters.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/models/storage_revision.dart';
import 'package:jiruhub/data/services/image_disk_cache.dart';
import 'package:jiruhub/data/services/progress_snapshot.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/models/home_trailer_audio.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/volume_space.dart';
import 'package:path/path.dart' as p;

class JiruHubStorage {
  static const extensionRepository = isStoreEdition ? '' :
      'https://raw.githubusercontent.com/SkContreras/eri/main';

  static late final Isar database;
  static late final Box<dynamic> settings;
  static final progress = ProgressSnapshot(
    settings,
    SettingKey.episodeProgress,
  );
  static HomeActivityStore? homeActivity;
  static DiscoveryResponseCache? discoveryResponses;
  static const int _lastDatabaseVersion = 2;
  static late String _path;

  static Future<void> ensureInitialized({
    Future<void> Function()? beforeDatabase,
  }) async {
    _path = JiruHubDirectory.getDirectory;
    if (Platform.isLinux) await checkProfileSpace(Directory(_path));
    // 初始化设置
    // The path is already resolved by JiruHubDirectory, including probe overrides.
    Hive.init(_path);
    late HomeActivityStore activity;
    Future<void> openResponses() async {
      // A damaged optional cache must not prevent startup.
      try {
        discoveryResponses = DiscoveryResponseCache(
          await Hive.openLazyBox<dynamic>('discovery_responses'),
        );
      } catch (_) {
        discoveryResponses = null;
      }
    }
    Future<void> openActivity() async {
      activity = HomeActivityStore(await Hive.openLazyBox<dynamic>('home_activity'));
    }

    Isar? opened;
    Future<void> openDatabase() async {
      // Check the version before creating default.isar. Old profiles must
      // finish their transaction before the main isolate opens the database.
      await beforeDatabase?.call();
      final currentVersion = await getDatabaseVersion();
      if (currentVersion == 1) {
        await migrateV1ToV2(_path);
        await settings.put(SettingKey.databaseVersion, _lastDatabaseVersion);
      } else if (currentVersion != _lastDatabaseVersion) {
        throw FormatException('Unknown database version', currentVersion);
      }
      // Hive housekeeping or migration may have consumed the last blocks.
      if (Platform.isLinux) await checkProfileSpace(Directory(_path));
      opened = await Isar.open(schemas, directory: _path);
    }

    Future<void> openSettings() async {
      settings = await Hive.openBox<dynamic>('settings');
      await markFirstStart(settings, _path);
      // Also welcome early mobile testers who have not configured Home yet.
      if (Platform.isAndroid && !isTvEdition &&
          !settings.containsKey(SettingKey.setupStep) &&
          settings.get(SettingKey.homeConsentAnswered) != true) {
        await settings.put(SettingKey.setupStep, 0);
      }
      // For an existing, up-to-date database, the native open is independent
      // of the activity box and settings housekeeping. No version writes here.
      final ready = settings.get(SettingKey.databaseVersion) == _lastDatabaseVersion;
      if (ready) await openDatabase();
    }

    try {
      await Future.wait<void>([openSettings(), openActivity(), openResponses()]);
      await activity.migrate(settings);
      homeActivity = activity;
      await initializeDefaults();
      final vault = AccountCredentials(settings,JiruHubDirectory.profileId);
      _credentials = vault;
      await Future.wait([
        vault.restore(SettingKey.aniListToken),
        vault.restore(SettingKey.discordGuild),
        vault.restore(SettingKey.tmdbKey, publicOption: TmdbCredential.managed),
      ]);
      discordGuild.value = GuildBinding.read(vault.value(SettingKey.discordGuild));
      try {
        await progress.sweep();
      } on FormatException {
        // Keep a damaged index untouched. Other library features remain usable.
        debugPrint('Unable to validate episode progress');
      }
      if (opened == null) await openDatabase();
      database = opened!;
    } catch (_) {
      await opened?.close();
      rethrow;
    }
    ImageDiskCache.start();
  }

  static const schemas = [
    FavoriteSchema,
    HistorySchema,
    ExtensionSettingSchema,
    MangaSettingSchema,
    JiruHubDetailSchema,
    TMDBSchema,
    StorageRevisionSchema,
  ];

  // Only the v1 upgrade starts a worker. Open the same schema in the worker
  // and keep both collections and the recovery marker in one transaction.
  static Future<void> migrateV1ToV2(
    String directory, {
    String name = Isar.defaultName,
    String? testLibrary,
  }) => Isolate.run(() async {
    if (testLibrary != null) {
      await Isar.initializeIsarCore(libraries: {Abi.current(): testLibrary});
    }
    if (Platform.isLinux) await checkProfileSpace(Directory(directory));
    final db = Isar.openSync(
      schemas,
      directory: directory,
      name: name,
      inspector: false,
      relaxedDurability: false,
    );
    try {
      db.writeTxnSync(() => _remap(db));
    } finally {
      await db.close();
    }
  });

  static void _remap(Isar db) {
    final revision = db.storageRevisions.getSync(1);
    if (revision?.version == _lastDatabaseVersion) return;
    if (revision != null) throw StateError('Unexpected storage revision');
    const batchSize = 64;
    final localIds = <int, int>{};
    Id? after;
    while (true) {
      final rows = db.tMDBs
          .where()
          .idGreaterThan(after ?? Isar.minId, include: after == null)
          .limit(batchSize)
          .findAllSync();
      if (rows.isEmpty) break;
      for (final row in rows) {
        final metadata = TMDBDetail.fromJson(
          jsonDecode(row.data) as Map<String, dynamic>,
        );
        row.mediaType = metadata.mediaType;
        localIds[row.tmdbID] = row.id;
      }
      db.tMDBs.putAllSync(rows);
      after = rows.last.id;
      if (rows.length < batchSize) break;
    }
    after = null;
    while (localIds.isNotEmpty) {
      final rows = db.jiruHubDetails
          .where()
          .idGreaterThan(after ?? Isar.minId, include: after == null)
          .limit(batchSize)
          .findAllSync();
      if (rows.isEmpty) break;
      final changed = <JiruHubDetail>[];
      for (final row in rows) {
        final id = localIds[row.tmdbID];
        if (id != null && id != row.tmdbID) {
          row.tmdbID = id;
          changed.add(row);
        }
      }
      if (changed.isNotEmpty) db.jiruHubDetails.putAllSync(changed);
      after = rows.last.id;
      if (rows.length < batchSize) break;
    }
    db.storageRevisions.putSync(
      StorageRevision()..version = _lastDatabaseVersion,
    );
  }

  // Check before either migration or default settings write to this profile.
  // Profiles from earlier versions have no marker and keep their old home.
  static Future<void> markFirstStart(Box<dynamic> box, String directory) async {
    if (!isTvEdition && box.isEmpty &&
        !await File(p.join(directory, 'default.isar')).exists()) {
      await box.putAll({
        SettingKey.setupStep: 0,
        if (JiruHubDirectory.profileId == 'local') SettingKey.installOffer: true,
      });
    }
  }

  // 获取数据库版本
  static Future<int> getDatabaseVersion() async {
    // 先获取数据库版本
    final Object? version = settings.get(SettingKey.databaseVersion);
    // 如果没有版本号，并且没有数据库文件说明是第一次使用，返回最新的数据库版本
    if (version == null) {
      final path = JiruHubDirectory.getDirectory;
      final dbPath = p.join(path, 'default.isar');
      if (await File(dbPath).exists()) {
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

  static Future<void> initializeDefaults() async {
    // Collect missing keys first so there is a single Hive append on first
    // launch and no disk writes for a fully configured profile.
    final pending = <String, dynamic>{};
    void _initSetting(String key, dynamic value) {
      if (!settings.containsKey(key)) pending[key] = value;
    }

    if (!isStoreEdition) {
      final savedUrl = settings.get(SettingKey.jiruhubRepoUrl);
      final previous = savedUrl is String ? Uri.tryParse(savedUrl.trim()) : null;
      if (previous?.host == 'jephersonrd.github.io' ||
          (previous?.host == 'raw.githubusercontent.com' &&
            previous!.path.replaceFirst(RegExp(r'/+$'), '').toLowerCase() == '/jephersonrd/jiruhub/main')) {
        pending[SettingKey.jiruhubRepoUrl] = extensionRepository;
      }
      _initSetting(SettingKey.jiruhubRepoUrl, extensionRepository);
    }
    _initSetting(SettingKey.tmdbKey, "");
    _initSetting(SettingKey.autoCheckUpdate, true);
    _initSetting(SettingKey.language, isTvEdition || Platform.localeName.startsWith('es') ? 'es' : 'en');
    _initSetting(SettingKey.novelFontSize, 18.0);
    // Migrate only the old Android default. Explicit light, dark and OLED
    // preferences survive, and System remains selectable after the upgrade.
    const mobilePalette = 'mobile.eriTheme.v1';
    if (Platform.isAndroid && !isTvEdition && !settings.containsKey(mobilePalette)) {
      pending[mobilePalette] = true;
      if (settings.get(SettingKey.theme, defaultValue: 'system') == 'system') {
        pending[SettingKey.theme] = 'dark';
      }
    } else {
      _initSetting(SettingKey.theme, 'system');
    }
    _initSetting(SettingKey.enableNSFW, false);
    _initSetting(SettingKey.videoPlayer, 'built-in');
    _initSetting(SettingKey.episodeRenderMode, 'auto');
    _initSetting(SettingKey.episodeAnime4K, 'off');
    _initSetting(SettingKey.episodeVideoDetail, 'standard');
    _initSetting(SettingKey.episodeRestoration, <String, Object>{});
    _initSetting(SettingKey.listMode, "grid");
    _initSetting(SettingKey.keyI, 10.0);
    _initSetting(SettingKey.keyJ, -10.0);
    _initSetting(SettingKey.arrowLeft, -2.0);
    _initSetting(SettingKey.arrowRight, 2.0);
    _initSetting(SettingKey.readingMode, "standard");
    _initSetting(SettingKey.aniListToken, '');
    _initSetting(SettingKey.aniListUserId, '');
    _initSetting(SettingKey.autoTracking, true);
    _initSetting(SettingKey.homeConsentAnswered, false);
    _initSetting(SettingKey.homeOnlineDiscovery, false);
    _initSetting(SettingKey.homeMetadata, false);
    _initSetting(SettingKey.discoverOnlineMetadata, false);
    _initSetting(SettingKey.animeThemesEnabled, false);
    _initSetting(SettingKey.aniSkip, true);
    _initSetting(SettingKey.introAutoSkip, true);
    _initSetting(SettingKey.creditsAutoNext, true);
    _initSetting(SettingKey.homeTmdbArtwork, false);
    _initSetting(SettingKey.homeYouTubePreview, false);
    _initSetting(SettingKey.homePreviewSeconds, 0);
    _initSetting(SettingKey.homeFullPreview, false);
    _initSetting(SettingKey.homePerformanceProfile, 'balanced');
    _initSetting(SettingKey.homeRotation, true);
    _initSetting(SettingKey.homeAnimations, !isTvEdition);
    _initSetting(SettingKey.homeRecommendationCount, 6);
    _initSetting(SettingKey.homeRotationSeconds, 12);
    _initSetting(SettingKey.windowSize, "1280,720");
    _initSetting(SettingKey.androidWebviewUA,
        "Mozilla/5.0 (Linux; Android 13; Android) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.6099.43 Mobile Safari/537.36");
    _initSetting(SettingKey.windowsWebviewUA,
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36 Edg/120.0.0.0");
    _initSetting(SettingKey.discoverPreconnect, false);
    _initSetting(SettingKey.discoverConcurrency, isTvEdition ? 2 : 5);
    _initSetting(SettingKey.proxy, '');
    _initSetting(SettingKey.proxyType, 'DIRECT');
    _initSetting(SettingKey.saveLog, true);
    _initSetting(SettingKey.subtitleFontSize, isTvEdition ? 30.0 : 46.0);
    _initSetting(SettingKey.subtitleFontColor, Colors.white.value);
    _initSetting(SettingKey.subtitleFontWeight, 'bold');
    _initSetting(SettingKey.subtitleBackgroundColor, Colors.black.value);
    _initSetting(SettingKey.subtitleBackgroundOpacity, 0.5);
    _initSetting(SettingKey.subtitleTextAlign, TextAlign.center.index);
    if (pending.isNotEmpty) {
      await settings.putAll(pending);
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

  static AccountCredentials? _credentials;

  // Only a random OS-keyring reference goes into this profile's Hive box.
  static final discordGuild = ValueNotifier<GuildBinding?>(null);
  static Future<void> saveDiscordGuild(GuildBinding? server) async {
    final vault = _credentials;
    if (vault == null) throw StateError('Profile not ready');
    await vault.save(SettingKey.discordGuild, server?.credential ?? '');
    discordGuild.value = server;
  }

  static bool credentialPending(String key) => _credentials?.pending.contains(key) ?? false;
  static Future<void> saveAniListSession(String token, {String? userId}) {
    final extra = {if (userId != null) SettingKey.aniListUserId:userId};
    return _credentials?.save(SettingKey.aniListToken,token,extra:extra) ??
        settings.putAll({...extra, SettingKey.aniListToken:token});
  }

  static Future<void> setSetting(String key, dynamic value) async {
    if (key == SettingKey.aniListToken) return saveAniListSession(value as String);
    if (key == SettingKey.tmdbKey && _credentials != null) {
      return _credentials!.save(key,value as String,publicOption:TmdbCredential.managed);
    }
    if (key == SettingKey.episodeProgress && value is Map<Object?, Object?>) {
      return progress.write(value);
    }
    await settings.put(key, value);
  }

  static dynamic getSetting(String key) {
    if (isStoreEdition && key == SettingKey.enableNSFW) return false;
    if (_credentials != null && (key == SettingKey.aniListToken || key == SettingKey.tmdbKey)) {
      return _credentials!.value(key);
    }
    if (key == SettingKey.episodeProgress) {
      try {
        return progress.read();
      } on FormatException {
        return null;
      }
    }
    return settings.get(key);
  }

  static String? getUASetting() {
    final key = Platform.isAndroid
        ? SettingKey.androidWebviewUA
        : SettingKey.windowsWebviewUA;
    final Object? value = settings.get(key);
    return value is String ? value : null;
  }

  static Future<void> setUASetting(String value) => setSetting(
    Platform.isAndroid
        ? SettingKey.androidWebviewUA
        : SettingKey.windowsWebviewUA,
    value,
  );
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
  static const windowsVanguardCompatibility = 'WindowsVanguardCompatibility';
  static const episodeRestoration = 'SameeriEpisodeRestoration';
  static const episodeVideoDetail = 'SameeriEpisodeVideoDetail';
  static const episodeAnime4K = 'SameeriEpisodeAnime4K';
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
  static const discordPresence = 'discord.presence.v1';
  static const discordGuild = 'discord.guild.v1';
  static const viewerOptions = 'video.viewer.v1';
  static const aniSkip = 'video.aniSkip.enabled';
  static const introAutoSkip = 'video.aniSkip.autoIntro';
  static const creditsAutoNext = 'video.aniSkip.autoNext';
  static const autoTracking = 'AutoTracking';
  static const announcementList = 'SameeriAnnouncementList';
  static const homeOnlineDiscovery = 'SameeriHomeOnlineDiscovery';
  static const homeTmdbArtwork = 'SameeriHomeTmdbArtwork';
  static const homeMetadata = 'SameeriHomeMetadata';
  static const discoverOnlineMetadata = 'SameeriDiscoverOnlineMetadata';
  static const animeThemesEnabled = 'SameeriAnimeThemesEnabled';
  static const musicFavorites = 'SameeriMusicFavoritesV1';
  static const musicPlaylists = 'SameeriMusicPlaylistsV1';
  static const musicAutoplay = 'SameeriMusicAutoplay';
  static const musicFloating = 'SameeriMusicFloating';
  static const musicVolume = 'SameeriMusicVolume';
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
  static const installOffer = 'eri.install.offer.v1';
  static const setupStep = 'eri.setup.step.v1';
  static const homeYouTubePreview = 'SameeriHomeYouTubePreview';
  static const homeFullPreview = 'SameeriHomeFullPreview';
  static const homePreviewSeconds = 'SameeriHomePreviewSeconds';
  static const homeAutoplay = 'SameeriHomeAutoplay';
  static const homeLastRecommendation = 'SameeriHomeLastRecommendation';
  static const windowSize = 'WindowsSize';
  static const windowPosition = 'WindowsPosition';
  static const androidWebviewUA = "AndroidWebviewUA";
  static const windowsWebviewUA = "WindowsWebviewUA";
  static const discoverPreconnect = 'DiscoverPreconnect';
  static const discoverConcurrency = 'DiscoverConcurrency';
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
