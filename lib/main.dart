import 'dart:async';
import 'dart:io';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:jiruhub/controllers/application_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/utils/startup_options.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/views/pages/debug_page.dart';
import 'package:jiruhub/views/pages/main_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/shell/neon_background.dart';
import 'package:window_manager/window_manager.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main(List<String> args) async {
  if (args.contains('-version') || args.contains('--version')) {
    WidgetsFlutterBinding.ensureInitialized();
    final info = await PackageInfo.fromPlatform();
    print('JiruHub v${info.version}');
    exit(0);
  }

  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    MiruLog.ensureInitialized();
    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      logger.severe('Flutter error', details.exception, details.stack);
    };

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

    // 主窗口
    await JiruHubDirectory.ensureInitialized();
    await JiruHubStorage.ensureInitialized();
    MiruLog.enableFileLogging();
    await ApplicationUtils.ensureInitialized();
    await MiruRequest.ensureInitialized();
    ExtensionUtils.ensureInitialized();
    MediaKit.ensureInitialized();

    if (!Platform.isAndroid) {
      await windowManager.ensureInitialized();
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

    Get.put(PaletteController(), permanent: true);
    runApp(const MainApp());
  }, (error, stack) {
    logger.severe('Startup or unhandled error', error, stack);
    stderr.writeln('サメeri: $error\n$stack');
  });
}

class MainApp extends StatefulWidget {
  const MainApp({super.key});

  @override
  State<MainApp> createState() => _MainAppState();
}

class _MainAppState extends State<MainApp> {
  late ApplicationController c;

  @override
  void initState() {
    c = Get.put(ApplicationController());
    super.initState();
  }

  Widget _buildMobileMain(BuildContext context) {
    final cjkFontFallback = const [
      "Noto Sans CJK JP",
      "Noto Sans CJK KR",
      "Noto Sans CJK TC",
      "Noto Sans CJK HK",
      "Microsoft Yahei",
      "SimSun",
      "Arial Unicode MS",
    ];
    return GetMaterialApp(
      title: "サメeri",
      debugShowCheckedModeBanner: false,
      themeMode: c.theme,
      theme: _buildTheme(Brightness.light, cjkFontFallback),
      darkTheme: _buildTheme(Brightness.dark, cjkFontFallback),
      home: const AndroidMainPage(),
      localizationsDelegates: [
        I18nUtils.flutterI18nDelegate,
      ],
    );
  }

  ThemeData _buildTheme(Brightness brightness, List<String> fallback) {
    final base = brightness == Brightness.dark 
        ? ThemeData.dark(useMaterial3: true) 
        : ThemeData.light(useMaterial3: true);
    return base.copyWith(
      textTheme: _buildTextTheme(brightness, fallback),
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
        I18nUtils.flutterI18nDelegate,
      ],
      builder: (context, child) {
        return Directionality(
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
              child: NeonBackground(child: child ?? const SizedBox()),
            ),
        );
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
