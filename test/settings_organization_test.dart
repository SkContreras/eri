import 'package:jiruhub/services/accounts/appearance.dart';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/data/services/anime_lists_store.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/views/widgets/settings/settings_switch_tile.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/settings/settings_page.dart';
import 'package:jiruhub/views/pages/settings/desktop_player_picker.dart';
import 'package:jiruhub/views/widgets/shell/neon_background.dart';
import 'package:jiruhub/views/widgets/settings/download_storage_summary.dart';
import 'package:package_info_plus/package_info_plus.dart';

Finder _key(String name) => find.byKey(ValueKey('settings-$name'));

Future<void> _open(WidgetTester tester, String name) async {
  final target = _key(name);
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _show(
  WidgetTester tester, {
  Widget body = const SettingsPage(),
  Size size = const Size(1240, 960),
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: rootNavigatorKey,
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        fluent.FluentLocalizations.delegate,
        I18nUtils.flutterI18nDelegate,
      ],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: fluent.FluentTheme(
        data: fluent.FluentThemeData(brightness: Brightness.dark),
        child: Scaffold(body: body),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late Box<dynamic> prefs;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eri-settings-test-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: temp,
      cacheDirectory: Directory('${temp.path}/cache'),
    );
    Hive.init(temp.path);
    prefs = JiruHubStorage.settings = await Hive.openBox<dynamic>(
      'test-preferences',
    );
    packageInfo = PackageInfo(
      appName: 'Eri',
      packageName: 'test',
      version: '0.0.1',
      buildNumber: '1',
    );
  });
  setUp(() async {
    await prefs.clear();
    await prefs.put(SettingKey.language, 'es');
    Get.put(PaletteController());
  });
  tearDown(() {
    Get.reset();
  });
  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true);
  });

  testWidgets(
    'live appearance preview follows density, palette, accent and reset',
    (tester) async {
      Appearance.shared.restore();
      await _show(tester);
      await _open(tester, 'nav-appearance');
      expect(find.text('Vista previa'), findsOneWidget);
      final cover = find.byKey(const ValueKey('sample-cover-0'));
      final normal = tester.getSize(cover);
      Future<void> choose(String key) async {
        final target = find.byKey(ValueKey(key));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          if (key == 'appearance-reset') {
            tester.widget<TextButton>(target).onPressed!();
          } else {
            tester.widget<ChoiceChip>(target).onSelected!(true);
          }
          await prefs.flush();
        });
        await tester.pumpAndSettle();
      }

      await choose('columns-4');
      expect(tester.getSize(cover).width, greaterThan(normal.width));
      await choose('columns-8');
      expect(tester.getSize(cover).width, lessThan(normal.width));
      expect(
        tester.getTopLeft(cover).dy,
        tester.getTopLeft(find.byKey(const ValueKey('sample-cover-7'))).dy,
      );
      await choose('palette-amber');
      GlassBackground sample() => tester.widget<GlassBackground>(
        find.byKey(const ValueKey('catalog-preview')),
      );
      expect(sample().palette.background, const Color(0xff19130f));
      expect(sample().pattern, BackgroundPattern.prism);
      final pending = Appearance.shared.pending;
      for (final pattern in [BackgroundPattern.waves, BackgroundPattern.plain,
          BackgroundPattern.orbits]) {
        await choose('pattern-${pattern.name}');
        expect(sample().pattern, pattern);
        expect((Appearance()..restore()).pattern.value, pattern);
        expect(Appearance.shared.pending, pending);
      }
      await tester.runAsync(() async {
        tester
            .widget<InkWell>(
              find
                  .descendant(
                    of: find.byTooltip('#81EAD7'),
                    matching: find.byType(InkWell),
                  )
                  .first,
            )
            .onTap!();
        await prefs.flush();
      });
      await tester.pumpAndSettle();
      expect(Appearance.shared.values.value['accent'], '#81EAD7');
      await choose('appearance-reset');
      expect(Appearance.shared.values.value, Appearance.defaults);
      expect(sample().pattern, BackgroundPattern.prism);
      expect((Appearance()..restore()).pattern.value, BackgroundPattern.prism);
      expect(tester.getSize(cover), normal);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('one tap on Automatic after hex restores the live banner', (
    tester,
  ) async {
    final appearance = Appearance.shared..restore();
    final shell = Get.find<PaletteController>();
    final first = SameeriPalette.fromArtwork(Colors.blue, Colors.cyan);
    final next = SameeriPalette.fromArtwork(Colors.green, Colors.yellow);
    shell.palette.value = first;
    await _show(tester, body: const NeonBackground(child: SettingsPage()));
    await _open(tester, 'nav-appearance');
    final field = find.widgetWithText(TextFormField, 'Color hexadecimal');
    final automatic = find.byKey(const ValueKey('palette-auto'));
    void expectPalette(SameeriPalette expected) {
      final backgrounds = tester.widgetList<GlassBackground>(
        find.byType(GlassBackground),
      );
      expect(backgrounds.length, greaterThan(1));
      for (final background in backgrounds) {
        expect(background.palette.accent, expected.accent);
        expect(background.palette.background, expected.background);
      }
    }

    await tester.ensureVisible(field);
    await tester.showKeyboard(field);
    await tester.runAsync(() async {
      tester.testTextInput.enterText('#AD1122');
      await prefs.flush();
    });
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(automatic).selected, isFalse);
    expect(appearance.values.value['accent'], '#AD1122');
    shell.palette.value = next;
    await tester.pumpAndSettle();
    expectPalette(appearance.palette!);
    await tester.ensureVisible(automatic);
    await tester.runAsync(() async {
      await tester.tap(automatic);
      await prefs.flush();
    });
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(automatic).selected, isTrue);
    expect(tester.widget<TextFormField>(field).initialValue, isEmpty);
    expectPalette(next);
    shell.palette.value = first;
    await tester.pumpAndSettle();
    expectPalette(first);
    final restored = Appearance()..restore();
    expect(restored.palette, isNull);
    expect(restored.pending, containsPair('accent', null));
  });

  testWidgets('missing players remain visible but disabled until redetected', (
    tester,
  ) async {
    var selected = 'mpv';
    var installed = {'vlc': 'vlc.exe'};
    await _show(tester, body: DesktopPlayerPicker(
      es: true,
      selected: () => selected,
      save: (value) async { selected = value; },
      scan: () async => installed,
    ));
    fluent.ComboBox<String> menu() => tester.widget<fluent.ComboBox<String>>(
      find.byType(fluent.ComboBox<String>),
    );
    bool enabled(String id) => menu().items!.firstWhere((i) => i.value == id).enabled;
    expect(menu().value, 'mpv');
    expect(enabled('mpv'), isFalse);
    expect(enabled('vlc'), isTrue);
    if (Platform.isWindows) expect(enabled('potplayer'), isFalse);
    expect(find.textContaining('Se usará el reproductor incorporado'), findsOneWidget);
    await tester.tap(find.byTooltip('Volver a buscar reproductores'));
    await tester.pumpAndSettle();
    expect(selected, 'mpv');
    installed = {'mpv': 'mpv.exe'};
    await tester.tap(find.byTooltip('Volver a buscar reproductores'));
    await tester.pumpAndSettle();
    expect(enabled('mpv'), isTrue);
    expect(enabled('vlc'), isFalse);
    expect(find.textContaining('Se usará el reproductor incorporado'), findsNothing);
    menu().onChanged!('vlc');
    await tester.pumpAndSettle();
    expect(selected, 'mpv');
    menu().onChanged!('built-in');
    await tester.pumpAndSettle();
    expect(selected, 'built-in');
  });

  testWidgets('Windows compatibility is optional and preserves video settings',
      (tester) async {
    final guard = VanguardGuard.shared;
    addTearDown(() => guard.configureForPlayback(false));
    await tester.runAsync(() => prefs.putAll({
      SettingKey.episodeRenderMode: 'hardware',
      SettingKey.episodeAnime4K: 'remaster',
      SettingKey.episodeRestoration: {'render4K': true},
    }));
    final before = prefs.toMap();
    await _show(tester);
    await _open(tester, 'nav-advanced');
    await _open(tester, 'open-engine');
    SettingsSwitchTile tile() =>
        tester.widget<SettingsSwitchTile>(_key('vanguard-compatibility'));
    expect(tile().buildValue(), isFalse);
    for (final enabled in [true, false]) {
      final change = tile().onChanged;
      await tester.runAsync(() async => await change(enabled));
      await tester.pumpAndSettle();
      expect(tile().buildValue(), enabled);
      expect(guard.monitoring, enabled);
      expect(prefs.toMap(), {
        ...before, SettingKey.windowsVanguardCompatibility: enabled,
      });
    }
  }, skip: !Platform.isWindows);

  testWidgets('daily preferences keep technical controls in Advanced', (
    tester,
  ) async {
    await tester.runAsync(
      () => prefs.putAll({
        SettingKey.proxyType: 'DIRECT',
        SettingKey.homeRotationSeconds: 20,
        SettingKey.tmdbKey: 'sample-private-value',
        SettingKey.autoTracking: false,
      }),
    );
    final before = prefs.toMap();
    await _show(tester);
    expect(find.text('PREFERENCIAS'), findsOneWidget);
    expect(find.text('TU ESPACIO'), findsOneWidget);
    expect(find.text('APLICACIÓN'), findsOneWidget);
    expect(find.text('20 s'), findsOneWidget);
    void checkHidden() {
      for (final label in [
        'Tipo de proxy',
        'Servidor BT',
        'Usar credencial personal',
        'Ventana de depuración',
        'Discord Application ID',
        'sample-private-value',
      ]) {
        expect(find.text(label), findsNothing, reason: label);
      }
    }

    checkHidden();
    await _open(tester, 'nav-playback');
    expect(find.text('Reproductor predeterminado'), findsOneWidget);
    expect(_key('aniskip'), findsOneWidget);
    expect(_key('automatic-intro'), findsOneWidget);
    expect(_key('automatic-next'), findsOneWidget);
    expect(_key('floating-music'), findsOneWidget);
    expect(_key('extension-recovery'), findsOneWidget);
    checkHidden();
    await _open(tester, 'nav-catalog');
    expect(find.text('Música de AnimeThemes'), findsOneWidget);
    checkHidden();
    await _open(tester, 'nav-account');
    expect(find.text('Sincronizar progreso'), findsNothing);
    checkHidden();
    if (Platform.isLinux || Platform.isWindows) {
      await _open(tester, 'open-discord');
      expect(find.text('Mostrar actividad en Discord'), findsOneWidget);
      checkHidden();
    }
    await _open(tester, 'nav-advanced');
    for (final section in [
      'network',
      'engine',
      'integrations',
      'indexes',
      'diagnostics',
    ]) {
      expect(_key('open-$section'), findsOneWidget);
    }
    for (final target in {
      'network': 'Tipo de proxy',
      'engine': 'Servidor BT',
      'integrations': 'Usar credencial personal',
      'diagnostics': 'Guardar registros',
    }.entries) {
      await _open(tester, 'open-${target.key}');
      expect(find.text(target.value), findsOneWidget);
      if (target.key == 'engine' && (Platform.isWindows || Platform.isLinux)) {
        expect(_key('episode-anime4k'), findsOneWidget);
        expect(_key('episode-video-detail'), findsOneWidget);
        expect(find.text('Anime4K'), findsOneWidget);
      }
      await _open(tester, 'parent');
    }
    await tester.runAsync(AnimeListsStore.initialize);
    await _open(tester, 'open-indexes');
    await tester.scrollUntilVisible(
      find.text('Valoraciones de IMDb'),
      350,
      scrollable: find
          .descendant(
            of: find.byKey(const PageStorageKey('settings-category-indexes')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Valoraciones de IMDb'), findsOneWidget);
    expect(find.text('Eliminar valoraciones IMDb locales'), findsNothing);
    await _open(tester, 'nav-about');
    expect(find.text('Actualizaciones'), findsOneWidget);
    checkHidden();
    expect(prefs.toMap(), equals(before));
  });

  testWidgets(
    'search accepts accents, opens a subpage and returns to its parent',
    (tester) async {
      await _show(tester);
      final field = _key('search');
      await tester.enterText(field, '   dEpurAcion  ');
      await tester.pumpAndSettle();
      expect(_key('open-diagnostics'), findsOneWidget);
      expect(find.text('Guardar registros'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('Guardar registros'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_key('open-network'), findsOneWidget);
      await _open(tester, 'open-engine');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_key('open-integrations'), findsOneWidget);
      await tester.enterText(field, 'avanzado proxy');
      await tester.pumpAndSettle();
      expect(_key('open-network'), findsOneWidget);
      expect(episodeDownloads.ready, isFalse);
      await tester.enterText(field, 'sinresultados');
      await tester.pumpAndSettle();
      expect(find.textContaining('No se encontraron ajustes'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_key('open-network'), findsOneWidget);
      await tester.enterText(field, 'animeThemes');
      await tester.pumpAndSettle();
      await _open(tester, 'open-catalog');
      expect(find.text('Música de AnimeThemes'), findsOneWidget);
    },
  );

  testWidgets('preferences follow the active palette and saved options', (
    tester,
  ) async {
    await tester.runAsync(
      () => prefs.putAll({
        SettingKey.homeRotation: false,
        SettingKey.homeRotationSeconds: 20,
        SettingKey.aniListToken: 'test-only',
      }),
    );
    await _show(tester);
    expect(find.text('Tiempo entre imágenes'), findsNothing);
    final palette = SameeriPalette.fromArtwork(Colors.amber, Colors.green);
    Get.find<PaletteController>().palette.value = palette;
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(_key('search'))).colorScheme.primary,
      palette.accent,
    );
    await tester.runAsync(() => prefs.put(SettingKey.homeRotation, true));
    await tester.pumpAndSettle();
    expect(find.text('Tiempo entre imágenes'), findsOneWidget);
    expect(find.text('20 s'), findsOneWidget);
    await _open(tester, 'nav-account');
    expect(find.text('Sincronizar progreso'), findsOneWidget);
    expect(find.text('Abrir mi lista de AniList'), findsOneWidget);
  });

  testWidgets('compact navigation and search work with enlarged text', (
    tester,
  ) async {
    await _show(tester, size: const Size(320, 740), scale: 1.4);
    expect(_key('category-selector'), findsOneWidget);
    await tester.enterText(_key('search'), 'PROXY');
    await tester.pumpAndSettle();
    await _open(tester, 'open-network');
    await _open(tester, 'parent');
    expect(_key('open-engine'), findsOneWidget);
    await _open(tester, 'open-integrations');
    await _open(tester, 'parent');
    await _open(tester, 'category-selector');
    await tester.tap(find.text('General').last);
    await tester.pumpAndSettle();
    expect(find.text('Idioma'), findsOneWidget);
  });

  testWidgets(
    'free disk space stays distinct from quota and refreshes on demand',
    (tester) async {
      final directory = Directory('${temp.path}/episodes');
      var calls = 0, managed = false;
      final manager = EpisodeDownloadManager(
        directory: () => directory,
        resolver: (_, __) async* {},
        quotaBytes: 2 * 1024 * 1024 * 1024,
        spaceProbe: (dir) async {
          calls++;
          if (calls == 1) return 0;
          if (calls == 2) return 1024 * 1024 * 1024;
          throw const FileSystemException('offline');
        },
      );
      addTearDown(manager.dispose);
      await tester.runAsync(manager.initialize);
      Widget storage() => ListView(
        children: [
          DownloadStorageSummary(
            manager: manager,
            es: true,
            manage: () {
              managed = true;
            },
          ),
        ],
      );
      await _show(tester, body: storage());
      expect(find.textContaining('2 GiB'), findsOneWidget);
      expect(find.textContaining('0 B libres'), findsOneWidget);
      expect(find.textContaining('Queda muy poco espacio'), findsOneWidget);
      expect(find.text(manager.folder!), findsNothing);
      await _show(tester, body: storage(), size: const Size(350, 850));
      expect(calls, 1);
      await tester.tap(find.text('Administrar descargas'));
      await tester.pumpAndSettle();
      expect(managed, isTrue);
      await tester.tap(find.text('Ver ubicación'));
      await tester.pumpAndSettle();
      expect(find.text(manager.folder!), findsOneWidget);
      Future<void> refresh() async {
        await tester.tap(find.byTooltip('Actualizar espacio disponible'));
        await tester.pumpAndSettle();
      }

      await refresh();
      expect(find.textContaining('1 GiB libres'), findsOneWidget);
      expect(find.textContaining('Queda muy poco espacio'), findsNothing);
      await refresh();
      expect(find.text('Espacio libre no disponible'), findsOneWidget);
      expect(calls, 3);
    },
  );
}
