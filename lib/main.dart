import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/achievements/medal_account.dart';
import 'package:jiruhub/services/media/preview_recovery.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/services/windows_timings.dart';
import 'package:jiruhub/services/windows_exit_binding.dart';
import 'package:jiruhub/services/accounts/account_preferences.dart';
import 'package:jiruhub/services/accounts/account_library.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/views/tv/tv_navigation.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/community/desktop_links.dart';
import 'package:jiruhub/services/community/linux_links.dart';
import 'dart:async';
import 'package:jiruhub/services/profiles/profile_sync.dart';
import 'package:jiruhub/services/accounts/tv_account.dart';
import 'package:jiruhub/services/accounts/tv_library.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/views/pages/settings/link_tv_dialog.dart';
import 'package:jiruhub/views/pages/settings/profile_settings.dart';
import 'package:jiruhub/diagnostics/episode_web_probe.dart';
import 'package:jiruhub/edition.dart';
import 'dart:io';
import 'dart:ui' show AppExitResponse, AppExitType;
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:jiruhub/controllers/application_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/utils/startup_options.dart';
import 'package:jiruhub/utils/windows_startup.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/volume_space.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/views/pages/debug_page.dart';
import 'package:jiruhub/views/pages/main_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/shell/eri_wordmark.dart';
import 'package:jiruhub/views/widgets/shell/desktop_theme.dart';
import 'package:window_manager/window_manager.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:jiruhub/data/services/anime_themes_sync.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/media/windows_texture_probe.dart';
import 'package:jiruhub/services/app_resources.dart';
import 'package:jiruhub/services/windows_memory.dart';
import 'package:jiruhub/data/providers/anime_themes_probe.dart';

void main(List<String> args) async {
  if (Platform.isWindows && !isStoreEdition && args.contains('--themes-web-probe') &&
      Platform.environment['SAMEERI_WEB_TEST'] == '1') {
    WidgetsFlutterBinding.ensureInitialized();
    await runThemesWebProbe();
    return;
  }
  if (!isStoreEdition && args.contains('--episode-web-probe') &&
      Platform.environment['SAMEERI_WEB_TEST'] == '1') {
    WidgetsFlutterBinding.ensureInitialized();
    await runEpisodeWebProbe();
    return;
  }
  if (args.contains('-version') || args.contains('--version')) {
    WidgetsFlutterBinding.ensureInitialized();
    final info = await PackageInfo.fromPlatform();
    print('サメeri v${info.version}');
    // Let the desktop runner shut down its engine before process teardown.
    // No application or playback owners have been started on this path.
    await ServicesBinding.instance.exitApplication(AppExitType.required);
    return;
  }

  runZonedGuarded(() async {
    if (Platform.isWindows && args.firstOrNull != 'multi_window') {
      WindowsExitBinding();
    } else {
      WidgetsFlutterBinding.ensureInitialized();
    }
    if (isTvEdition) {
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    MiruLog.ensureInitialized();
    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      stderr.writeln('サメeri: Flutter error: ${details.exception}\n${details.stack}');
      logger.severe('Flutter error', details.exception, details.stack);
    };

    ErrorWidget.builder = (details) => ColoredBox(
      color: const Color(0xff14172b),
      child: Center(child: Padding(padding: const EdgeInsets.all(24),
        child: Text('Error de interfaz: ${details.exception}',
          textDirection: TextDirection.ltr,
          style: const TextStyle(color: Colors.white, fontSize: 14)))),
    );

    // 多窗口
    if (args.firstOrNull == 'multi_window') {
      final windowId = StartupOptions.debugWindowId(args);
      if (windowId == null) {
        logger.warning('Invalid multi_window arguments');
        runApp(const MaterialApp(home: Scaffold(
          body: Center(child: Text('No se pudo abrir la ventana auxiliar.')),
        )));
        return;
      }
      runApp(ExtensionDebugWindow(
        windowController: WindowController.fromWindowId(windowId),
      ));
      return;
    }

    if (await DesktopLinks.shared.start(args)) {
      await ServicesBinding.instance.exitApplication(AppExitType.required);
      return;
    }

    // Paint a real first frame before potentially slow initialization.
    runApp(const _StartupScreen());
    unawaited(LinuxLinks.migrate());
    try {
    // Metadata, the window channel and profile files are independent.
    // Keep the settings and DB migrations ordered within the profile task.
    int? linuxMiB;
    Future<void> openProfile() async {
      stderr.writeln('サメeri: initializing directories');
      await JiruHubDirectory.ensureInitialized(choose: (choices) async {
        final id = await chooseEriProfile(choices);
        runApp(const _StartupScreen());
        return id;
      });
      stderr.writeln('サメeri: initializing storage');
      await JiruHubStorage.ensureInitialized(beforeDatabase: () async {
        // The profile's logging preference is known now, before native Isar.
        MiruLog.enableFileLogging();
        logger.info('Opening local database');
        stderr.writeln('サメeri: opening local database');
        await MiruLog.flush();
      });
      if (Platform.isWindows) {
        final guard = VanguardGuard.shared;
        guard.configureForPlayback(
          JiruHubStorage.getSetting(SettingKey.windowsVanguardCompatibility),
        );
        logger.info('[Window] optionalCompatibility=${guard.monitoring}');
        guard.reportState();
      }
    }
    await Future.wait<void>([
      openProfile(),
      ApplicationUtils.ensureInitialized(),
      ResourceBudget.linuxMemory().then<void>((value) => linuxMiB = value),
      if (!Platform.isAndroid) windowManager.ensureInitialized(),
    ]);
    if (Platform.isWindows || Platform.isLinux) {
      await PreviewRecovery.shared.begin(
        File('${JiruHubDirectory.root}/.desktop-session'),
        force: args.contains('--safe-mode'),
      );
      if (PreviewRecovery.shared.safeMode) {
        logger.warning('[Preview] Safe mode active. Embedded YouTube suspended for this session.');
      }
    }
    final budget = isTvEdition ? const ResourceBudget(12, 1) : ResourceBudget.forDevice(
      processors: Platform.numberOfProcessors,
      memoryMiB: Platform.isWindows ? windowsDeviceInfo.systemMemoryInMegabytes
          : Platform.isAndroid ? androidDeviceInfo.physicalRamSize : linuxMiB,
      lowRam: Platform.isAndroid && androidDeviceInfo.isLowRamDevice,
    );
    stderr.writeln('サメeri: initializing network');
    await MiruRequest.ensureInitialized();
    stderr.writeln('サメeri: initializing media');
    if (Platform.isWindows) installWindowsTextureProbe();
    MediaKit.ensureInitialized();

    if (Platform.isWindows) {
      final renderer = Platform.environment['SAMEERI_WINDOWS_RENDERER'];
      logger.info('[Window] renderer=$renderer configuring');
      try {
        await configureWindowsWindow(
          StartupOptions.windowSize(JiruHubStorage.getSetting(SettingKey.windowSize)),
          StartupOptions.windowPosition(JiruHubStorage.getSetting(SettingKey.windowPosition)),
        );
      } catch (error, stack) {
        logger.warning('[Window] Could not restore geometry', error, stack);
      }
      logger.info('[Window] Starting interface');
    } else if (!Platform.isAndroid) {
      final size = StartupOptions.windowSize(
        JiruHubStorage.getSetting(SettingKey.windowSize),
      );
      WindowOptions windowOptions = WindowOptions(
        size: size,
        center: true,
        skipTaskbar: false,
        titleBarStyle: TitleBarStyle.hidden,
      );
      windowManager.waitUntilReadyToShow(windowOptions, () async {
        final offset = StartupOptions.windowPosition(
          JiruHubStorage.getSetting(SettingKey.windowPosition),
        );
        if (offset != null) {
          try {
            await windowManager.setPosition(offset);
          } catch (error, stack) {
            logger.warning('Unable to restore window position', error, stack);
          }
        }
        await windowManager.show();
        await windowManager.focus();
      });
    }

    if (Platform.isAndroid) {
      SystemUiOverlayStyle style = const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
      );
      SystemChrome.setSystemUIOverlayStyle(style);
    }

    Appearance.shared.restore();
    Get.put(PaletteController(), permanent: true);
    stderr.writeln('サメeri: starting interface');
    runApp(MainApp(budget: budget));
    // Let the interactive shell build before starting optional maintenance.
    await WidgetsBinding.instance.endOfFrame;
    if (!isTvEdition) {
      final medalSettings = JiruHubStorage.settings;
      MedalBook.shared.start(medalSettings.get(MedalBook.storageKey),
          (data) => medalSettings.put(MedalBook.storageKey, data));
      if (Platform.isWindows) logger.info('[Window] First interface frame submitted');
      AnimeThemesSync.shared.start();
      unawaited(Community.shared.start().then((_) {
        AccountLibrary.shared.start();
        MedalAccount.shared.start();
        // Open the same entry point as Settings after the desktop identity is
        // restored. Never accept a TV code or initiate consent from arguments.
        if (args.contains('--link-tv') &&
            (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
          final context = rootNavigatorKey.currentState?.overlay?.context;
          if (context != null && context.mounted) {
            unawaited(showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => LinkTvDialog(
                es: JiruHubStorage.getSetting(SettingKey.language) == 'es',
              ),
            ));
          }
        }
        return ProfileSync.shared.start();
      }));
      unawaited(OfflineAnimeDatabase.startAuto().catchError((Object _){}));
    } else {
      TvLibrarySync.shared.start();
      unawaited(TvAccount.shared.start());
    }
    unawaited(Future<void>(() => AnimeDiscovery.pruneCache(force: true)));
    unawaited(Future<void>(() async {
      try {
        await ExtensionUtils.ensureInitialized();
        AccountPreferences.shared.start();
      } catch (error, stack) {
        logger.severe('Extension initialization failed', error, stack);
        stderr.writeln('サメeri: extension initialization failed: $error');
      }
    }));
    } catch (error, stack) {
      logger.severe('Startup failed', error, stack);
      stderr.writeln('サメeri: startup failed: $error\n$stack');
      final message = diskIsFull(error)
          ? const InsufficientProfileSpace().toString()
          : error.toString();
      runApp(_StartupScreen(error: message));
      if (!Platform.isAndroid) {
        try {
          await windowManager.show();
        } catch (_) {
          // The window channel may itself be the source of a startup failure.
        }
      }
    }
  }, (error, stack) {
    logger.severe('Startup or unhandled error', error, stack);
    stderr.writeln('サメeri: $error\n$stack');
  });
}

class MainApp extends StatefulWidget {
  const MainApp({super.key, required this.budget});
  final ResourceBudget budget;

  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends State<MainApp> {
  late ApplicationController c;
  late final AppLifecycleListener _logLifecycle;
  late final AppResources _resources;
  Future<AppExitResponse>? _exitRequest;

  Future<AppExitResponse> _requestExit() => _exitRequest ??= _prepareExit();

  Future<AppExitResponse> _prepareExit() async {
    logger.info('Application exit: closing playback and checkpointing downloads');
    var previewIncomplete = false;
    try {
      // shutdown() closes playback admission synchronously, before any await.
      await Future.wait<void>([
        WindowsTimings.shared.measure<void>(
          WindowsOperation.playbackShutdown, PlaybackShutdown.shared.shutdown,
        ).catchError((Object error) {
          if (error is! PlaybackShutdownException || !error.onlyPreviewTimeouts) {
            throw error;
          }
          previewIncomplete = true;
          logger.warning('[Preview] Exit with pending disposal. Keeping recovery marker.');
        }),
        if(DesktopRoom.shared.enabled)DesktopRoom.shared.session.leave(),
        episodeDownloads.pauseForExit(),
      ]);
      // Player.dispose returns before upstream's scheduled mpv destruction.
      // Wait for the real native operation, not an arbitrary exit delay.
      await WindowsTimings.shared.measure<void>(
        WindowsOperation.nativeDisposals, MediaKit.waitForPendingDisposals,
      );
    } catch (error, stack) {
      logger.severe('Application exit cancelled: cleanup failed', error, stack);
      if (error is PlaybackShutdownException) {
        for (final failure in error.failures) {
          logger.severe('Playback cleanup failed: ${failure.owner}',
              failure.error, failure.stackTrace);
        }
      }
      try { await MiruLog.flush(); } catch (_) {}
      // The framework otherwise catches observer errors and still permits exit.
      return AppExitResponse.cancel;
    }
    await DesktopLinks.shared.close();
    await MiruRequest.flushCookies();
    try {
      if (!previewIncomplete) await PreviewRecovery.shared.cleanExit();
    } on FileSystemException {
      logger.warning('[Preview] Recovery marker could not be cleared');
    }
    logger.info('Application exit: playback cleanup completed');
    try {
      await MiruLog.flush();
    } catch (error) {
      // A log write failure cannot restart playback or undo completed cleanup.
      stderr.writeln('サメeri: unable to flush the exit log: $error');
    }
    return AppExitResponse.exit;
  }

  @override
  void initState() {
    super.initState();
    _resources = AppResources(
      widget.budget,
      memoryLow: Platform.isWindows ? lowWindowsMemory : null,
    )..start();
    c = Get.put(ApplicationController());
    _logLifecycle = AppLifecycleListener(
      onResume: () {
        VanguardGuard.shared.refresh();
        MedalBook.shared.visit();
        unawaited(MedalAccount.shared.sync.refreshIfStale());
      },
      onPause: _flushPending,
      onDetach: _flushPending,
      onExitRequested: _requestExit,
    );
  }

  void _flushPending() {
    unawaited(MedalBook.shared.flush());
    unawaited(MiruRequest.flushCookies());
    unawaited(MiruLog.flush());
  }

  @override
  void dispose() {
    VanguardGuard.shared.stop();
    MedalAccount.shared.stop();
    AccountLibrary.shared.stop();
    AccountPreferences.shared.stop();
    if (isTvEdition) TvLibrarySync.shared.stop();
    Community.shared.stop();
    ProfileSync.shared.stop();
    _resources.dispose();
    _logLifecycle.dispose();
    _flushPending();
    super.dispose();
  }

  Widget _buildMobileMain(BuildContext context) {
    const cjkFontFallback = [
      "Noto Sans CJK JP",
      "Noto Sans CJK KR",
      "Noto Sans CJK TC",
      "Noto Sans CJK HK",
      "Microsoft Yahei",
      "SimSun",
      "Arial Unicode MS",
    ];
    return Obx(()=>GetMaterialApp(
      title: "サメeri",
      debugShowCheckedModeBanner: false,
      themeMode: isTvEdition ? ThemeMode.dark : c.theme,
      locale: isTvEdition ? const Locale('es') : null,
      supportedLocales: isTvEdition ? const [Locale('es'), Locale('en')] : const [Locale('en', 'US')],
      theme: _buildTheme(Brightness.light, cjkFontFallback),
      darkTheme: _buildTheme(Brightness.dark, cjkFontFallback,black:c.themeText.value=='black'),
      builder: (_, child) => isTvEdition
          ? TvFocusFrame(child: child ?? const SizedBox.shrink())
          : Obx(() {
        final style = Appearance.shared;
        final palette = style.palette;
        final content = CatalogDensity(columns: style.values.value['columns'] as int,
          child: child ?? const SizedBox());
        return palette == null ? content : Theme(
          data: palette.materialTheme(ThemeData.dark(useMaterial3:true)),child:content);
      }),
      home: const AndroidMainPage(),
      localizationsDelegates: [
        if (isTvEdition) ...[
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        I18nUtils.flutterI18nDelegate,
      ],
    ));
  }

  ThemeData _buildTheme(Brightness brightness, List<String> fallback,{bool black=false}) {
    final base = brightness == Brightness.dark 
        ? ThemeData.dark(useMaterial3: true) 
        : ThemeData.light(useMaterial3: true);
    if (isTvEdition) {
      return ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(seedColor: tvAccent,brightness:Brightness.dark)
          .copyWith(primary:tvAccent,surface:tvCanvas),
        scaffoldBackgroundColor: tvCanvas,
        focusColor: const Color(0x663c3782),
        appBarTheme: const AppBarTheme(backgroundColor:tvCanvas,toolbarHeight:48),
        visualDensity: VisualDensity.standard,
      );
    }
    return base.copyWith(
      textTheme: _buildTextTheme(brightness, fallback),
      scaffoldBackgroundColor:black?Colors.black:null,
      colorScheme:black?base.colorScheme.copyWith(surface:Colors.black):null,
    );
  }

  TextTheme _buildTextTheme(Brightness brightness, List<String> fallback) {
    final color = brightness == Brightness.dark ? Colors.white : Colors.black;
    return TextTheme(
      displayLarge: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      displayMedium: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      displaySmall: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      headlineLarge: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      headlineMedium: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      headlineSmall: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      titleLarge: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      titleMedium: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      titleSmall: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      bodyLarge: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      bodyMedium: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      bodySmall: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      labelLarge: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      labelMedium: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
      labelSmall: TextStyle(fontFamily: "Noto Sans CJK SC", fontFamilyFallback: fallback, color: color),
    );
  }

  Widget _buildDesktopMain(BuildContext context) {
    return fluent.FluentApp.router(
      title: 'サメeri',
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      themeMode: fluent.ThemeMode.dark,
      darkTheme: fluent.FluentThemeData(
        brightness: Brightness.dark,
        visualDensity: fluent.VisualDensity.standard,
        scaffoldBackgroundColor: Colors.transparent,
        micaBackgroundColor: Colors.transparent,
      ),
      theme: fluent.FluentThemeData(
        visualDensity: fluent.VisualDensity.standard,
      ),
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        I18nUtils.flutterI18nDelegate,
      ],
      builder: (context, child) {
        return Theme(data: desktopMaterialTheme, child: Directionality(
            textDirection: TextDirection.ltr,
            child: DefaultTextStyle(
              style: const TextStyle(
                fontFamily: "Noto Sans CJK SC",
                fontFamilyFallback: [
                  "Noto Sans CJK JP",
                  "Noto Sans CJK KR",
                  "Noto Sans CJK TC",
                  "Noto Sans CJK HK",
                  "Microsoft Yahei",
                  "SimSun",
                  "Arial Unicode MS",
                ],
              ),
              child: Obx(() => Theme(
                data: Get.find<PaletteController>().current.materialTheme(desktopMaterialTheme),
                child: CatalogDensity(columns: Appearance.shared.values.value['columns'] as int,
                  child: child ?? const SizedBox()),
              )),
            ),
        ));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildMobileMain,
      desktopBuilder: _buildDesktopMain,
    );
  }
}

class _StartupScreen extends StatelessWidget {
  const _StartupScreen({this.error});
  final String? error;
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'サメeri', debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(),
    home: Scaffold(backgroundColor: const Color(0xff14172b),
      body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Image.asset('assets/icon/sameeri.png', width: 96, height: 96, cacheWidth: 256),
          const SizedBox(height: 16),
          const EriWordmark(),
          const SizedBox(height: 16),
          if (error == null)
            const CircularProgressIndicator()
          else ...[
            const Text('No se pudo iniciar Eri',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SelectableText(error!, textAlign: TextAlign.center),
            ),
            if (!Platform.isAndroid) ...[
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => ServicesBinding.instance.exitApplication(AppExitType.required),
                child: const Text('Cerrar'),
              ),
            ],
          ],
        ]))),
    ),
  );
}
