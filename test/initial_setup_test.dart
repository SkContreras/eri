import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/extension_approval.dart';
import 'package:jiruhub/services/quick_source.dart';
import 'package:jiruhub/services/user_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/initial_setup.dart';
import 'package:jiruhub/views/widgets/home/setup_sources.dart';
import 'package:jiruhub/views/widgets/shell/eri_guide.dart';
import 'user_repository_test.dart' show row, script;

Widget app({Widget? child, String language = 'es', double scale = 1}) =>
    MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('es'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: child ?? const SetupHome(home: Text('Real Home')),
        ),
      ),
    );

Finder control(String id) => find.byKey(ValueKey('setup-$id'));

Future<void> press(WidgetTester tester, String id) async {
  final target = control(id);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.runAsync(() => tester.tap(target));
  await tester.pump();
  for (
    var i = 0;
    i < 200 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    i++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late Box<dynamic> settings;
  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('eri-initial-setup');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: folder,
      cacheDirectory: folder,
    );
    Hive.init(JiruHubDirectory.root);
    settings = JiruHubStorage.settings = await Hive.openBox<dynamic>(
      'setup-settings',
    );
  });
  setUp(() async {
    await settings.clear();
    await JiruHubStorage.markFirstStart(settings, folder.path);
    await JiruHubStorage.initializeDefaults();
  });
  tearDownAll(() async {
    for (final runtime in ExtensionUtils.runtimes.values) {
      await runtime.retire();
    }
    ExtensionUtils.runtimes.clear();
    ExtensionUtils.installedExtensions.clear();
    await Hive.close();
    await folder.delete(recursive: true);
  });

  test(
    'never restarts setup for an existing profile or legacy database',
    () async {
      expect(SetupHome.pending, isTrue);
      expect(settings.get(SettingKey.installOffer), isTrue);
      await settings.delete(SettingKey.setupStep);
      await JiruHubStorage.markFirstStart(settings, folder.path);
      expect(SetupHome.pending, isFalse);
      final old = await folder.createTemp('old');
      await File('${old.path}/default.isar').create();
      await settings.clear();
      await JiruHubStorage.markFirstStart(settings, old.path);
      expect(settings.containsKey(SettingKey.installOffer), isFalse);
      expect(SetupHome.pending, isFalse);
    },
  );

  testWidgets(
    'first launch saves real choices, resumes, edits and completes once',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1040, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Paso 1 de 5'), findsOneWidget);
      expect(find.text('Real Home'), findsNothing);
      for (final key in [
        SettingKey.homeOnlineDiscovery,
        SettingKey.homeMetadata,
        SettingKey.discoverOnlineMetadata,
      ]) {
        expect(settings.get(key), isFalse);
        await press(tester, key);
        expect(settings.get(key), isTrue);
      }
      await press(tester, 'next');
      expect(settings.get(SettingKey.setupStep), 1);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(
        () => JiruHubStorage.markFirstStart(settings, folder.path),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Paso 2 de 5'), findsOneWidget);
      await press(tester, 'next');
      await press(tester, SettingKey.aniSkip);
      expect(
        tester
            .widget<SwitchListTile>(control(SettingKey.introAutoSkip))
            .onChanged,
        isNull,
      );
      await press(tester, 'next');
      expect(
        tester
            .widget<SwitchListTile>(control(SettingKey.homeTrailerAudio))
            .onChanged,
        isNull,
      );
      await press(tester, SettingKey.animeThemesEnabled);
      await press(tester, SettingKey.homeYouTubePreview);
      expect(settings.get(SettingKey.animeThemesEnabled), isTrue);
      expect(
        tester
            .widget<SwitchListTile>(control(SettingKey.homeTrailerAudio))
            .onChanged,
        isNotNull,
      );
      await press(tester, 'next');
      expect(find.text('¡Todo listo!'), findsOneWidget);
      await press(tester, 'edit-3');
      expect(find.text('Paso 4 de 5'), findsOneWidget);
      await press(tester, 'next');
      await press(tester, 'next');
      expect(settings.get(SettingKey.homeConsentAnswered), isTrue);
      expect(find.text('Real Home'), findsOneWidget);
      await tester.runAsync(
        () => JiruHubStorage.markFirstStart(settings, folder.path),
      );
      expect(SetupHome.pending, isFalse);
    },
  );

  testWidgets('short mobile landscape keeps setup actions usable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(568, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      expect(tester.takeException(), isNull);
      await press(tester, 'next');
    }
    expect(find.text('Real Home'), findsOneWidget);
  });

  testWidgets('compact English layout can go back, skip and reopen via Help', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app(language: 'en', scale: 1.3));
    await tester.pumpAndSettle();
    expect(find.text('Step 1 of 5'), findsOneWidget);
    await press(tester, 'next');
    await press(tester, 'back');
    await press(tester, 'skip');
    expect(settings.get(SettingKey.homeOnlineDiscovery), isFalse);
    expect(settings.get(SettingKey.animeThemesEnabled), isFalse);
    expect(find.text('Real Home'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(1040, 740));
    final context = tester.element(find.text('Real Home'));
    final result = showDialog<String>(
      context: context,
      builder: (_) => const EriGuide(es: false, desktop: true),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-setup')));
    await tester.pumpAndSettle();
    final target = await result;
    expect(target, 'setup');
    if (context.mounted) openEriPage(context, target!);
    await tester.pumpAndSettle();
    expect(find.text('Close'), findsOneWidget);
    await press(tester, 'skip');
    expect(find.byType(EriSetup), findsNothing);
    expect(SetupHome.pending, isFalse);
  });

  testWidgets('repository errors allow retry and continuing offline', (
    tester,
  ) async {
    var reads = 0;
    await tester.pumpWidget(
      app(
        child: EriSetup(
          initial: 1,
          onClose: () {},
          loadSources: () async {
            reads++;
            throw const SocketException('offline');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, 0);
    await press(tester, 'load');
    expect(find.text('Reintentar'), findsOneWidget);
    await press(tester, 'load');
    expect(reads, 2);
    await press(tester, 'next');
    expect(find.text('Paso 3 de 5'), findsOneWidget);
  });

  testWidgets('Store checks selected scripts and retries only failed sources', (
    tester,
  ) async {
    var indexes = 0;
    final downloads = <String>[];
    var corrupt = true;
    await tester.pumpWidget(
      app(
        child: EriSetup(
          initial: 1,
          onClose: () {},
          loadSources: () => SetupSource.load(
            readIndex: (_) async {
              indexes++;
              return jsonEncode([row('alpha'), row('beta')]);
            },
            readScript: (url) async {
              final id = Uri.parse(url).pathSegments.last.split('.').first;
              downloads.add(id);
              return script(id, 'v1.0.0') +
                  (corrupt && id == 'beta' ? 'changed' : '');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(indexes, 0);
    await press(tester, 'load');
    expect(indexes, 1);
    await press(tester, 'select-all');
    expect(downloads, isEmpty);
    expect(find.text('Instalar (2)'), findsOneWidget);
    await press(tester, 'next');
    expect(ExtensionApproval.publicOnly('alpha'), isTrue);
    expect(ExtensionUtils.runtimes.containsKey('alpha'), isTrue);
    expect(ExtensionUtils.alreadyInstalled('beta'), isFalse);
    expect(find.textContaining('No se pudo verificar'), findsOneWidget);
    expect(find.text('Instalar (1)'), findsOneWidget);
    corrupt = false;
    await press(tester, 'next');
    expect(downloads, ['alpha', 'beta', 'beta']);
    expect(ExtensionUtils.runtimes.containsKey('beta'), isTrue);
    expect(UserRepository.saved, isEmpty);
    expect(find.text('Siguiente'), findsOneWidget);

    // Reactivation uses the approved local copy. Setup cannot replace it.
    await tester.runAsync(() => ExtensionUtils.setEnabled('alpha', false));
    await tester.pumpAndSettle();
    await press(tester, 'source-alpha');
    expect(find.text('Activar (1)'), findsOneWidget);
    await press(tester, 'next');
    expect(downloads, ['alpha', 'beta', 'beta']);
    expect(ExtensionUtils.runtimes.containsKey('alpha'), isTrue);
    final update = await SetupSource.load(
      readIndex: (_) async => jsonEncode([row('alpha', 'v2.0.0')]),
    );
    expect(update.single.state, QuickSourceState.manage);
    expect(ExtensionUtils.installedExtensions['alpha']!.version, 'v1.0.0');
  }, skip: !isStoreEdition);
}
