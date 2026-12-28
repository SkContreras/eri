import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/services/quick_source.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';

// Model settings in memory so no Hive lock spans a FakeAsync test boundary.
// Package reads and writes still use the real files in the temporary profile.
class _Settings extends Fake implements Box<dynamic> {
  final data = <dynamic, dynamic>{};
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      data.containsKey(key) ? data[key] : defaultValue;
  @override
  Future<void> put(dynamic key, dynamic value) async {
    data[key] = value;
  }

  @override
  Future<void> delete(dynamic key) async {
    data.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (isStoreEdition) {
    test('Store has no one-click packages', () async {
      expect(await QuickSource.load(), isEmpty);
    });
    return;
  }
  late Directory temp;
  late List<QuickSource> sources;
  final settings = _Settings();
  File script(QuickSource source) =>
      File('${ExtensionUtils.extensionsDir}/${source.package}.js');
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eri-quick-source-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: temp,
      cacheDirectory: temp,
    );
    JiruHubStorage.settings = settings;
    await Directory(ExtensionUtils.extensionsDir).create(recursive: true);
    sources = await QuickSource.load();
  });
  tearDown(() async {
    for (final runtime in ExtensionUtils.runtimes.values.toList()) {
      await runtime.retire();
    }
    ExtensionUtils.runtimes.clear();
    ExtensionUtils.installedExtensions.clear();
    settings.data.clear();
    for (final source in sources) {
      final file = script(source);
      if (await file.exists()) await file.delete();
    }
  });
  tearDownAll(() async {
    await temp.delete(recursive: true);
  });

  test(
    'all non-adult bundled sources install from pinned assets and open without a restart',
    () async {
      final index = await ExtensionRepository.fromAssets();
      expect(
        sources.map((s) => s.package),
        unorderedEquals(
          index.entries
              .where((entry) => entry['nsfw'].toString() != 'true')
              .map((entry) => entry['package']),
        ),
      );
      expect(sources.any((s) => s.type == ExtensionType.manga), isTrue);
      expect(sources.any((s) => s.type == ExtensionType.bangumi), isTrue);
      for (final source in sources) {
        expect(source.state, QuickSourceState.available);
        await source.addOrEnable(source.state, DiscoverCancellation());
        final row = index.entries.singleWhere(
          (e) => e['package'] == source.package,
        );
        expect(
          await script(source).readAsString(),
          await ExtensionRepository.readScript(row),
        );
        expect(source.state, QuickSourceState.active, reason: source.package);
        expect(ExtensionUtils.runtimes[source.package]!.isinit, isFalse);
        await expectLater(
          source.addOrEnable(
            QuickSourceState.available,
            DiscoverCancellation(),
          ),
          throwsStateError,
        );
      }
    },
  );
  test(
    'a preinstalled Windows source opens or reactivates without rewriting the script',
    () async {
      final source = sources.first;
      final row = (await ExtensionRepository.fromAssets()).entries.singleWhere(
        (e) => e['package'] == source.package,
      );
      final file = await script(
        source,
      ).writeAsString(await ExtensionRepository.readScript(row));
      expect(
        await ExtensionUtils.installByPath(file.path, deferRuntime: true),
        isTrue,
      );
      expect(source.state, QuickSourceState.active);
      await ExtensionUtils.setEnabled(source.package, false);
      expect(source.state, QuickSourceState.disabled);
      final before = await file.lastModified();
      await source.addOrEnable(source.state, DiscoverCancellation());
      expect(source.state, QuickSourceState.active);
      expect(await file.lastModified(), before);
    },
  );
  test(
    'cancelled and stale actions cannot replace a local copy or grant it approval',
    () async {
      final source = sources.first;
      final token = DiscoverCancellation()..cancel();
      await expectLater(
        source.addOrEnable(source.state, token),
        throwsA(isA<DiscoverCancelled>()),
      );
      expect(await script(source).exists(), isFalse);
      final row = (await ExtensionRepository.fromAssets()).entries.singleWhere(
        (e) => e['package'] == source.package,
      );
      final edited =
          '${await ExtensionRepository.readScript(row)}\n// user changes';
      final file = await script(source).writeAsString(edited);
      await expectLater(
        source.addOrEnable(source.state, DiscoverCancellation()),
        throwsA(isA<ExtensionAlreadyInstalled>()),
      );
      expect(
        await ExtensionUtils.installByPath(file.path, deferRuntime: true),
        isTrue,
      );
      expect(source.state, QuickSourceState.manage);
      await expectLater(
        source.addOrEnable(QuickSourceState.disabled, DiscoverCancellation()),
        throwsStateError,
      );
      expect(ExtensionUtils.runtimes.containsKey(source.package), isFalse);
      expect(await file.readAsString(), edited);
    },
  );

  Future<void> open(
    WidgetTester tester, {
    bool forTitle = false,
    ExtensionType? type,
    ValueChanged<SourceResult?>? done,
  }) async {
    // Read the bundled index inside this widget test's FakeAsync zone.
    rootBundle.evict('index.json');
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        locale: const Locale('es'),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('Start'),
              onPressed: () async {
                final result = await showDialog<SourceResult>(
                  context: context,
                  builder: (_) =>
                      FirstSourceDialog(type: type, forTitle: forTitle),
                );
                done?.call(result);
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'one tap installs the filtered source and Open returns that exact catalog',
    (tester) async {
      SourceResult? result;
      await open(tester, done: (choice) => result = choice);
      final source = sources.firstWhere((s) => s.type == ExtensionType.manga);
      await tester.tap(find.text('Manga'));
      await tester.pumpAndSettle();
      expect(find.text(source.name), findsOneWidget);
      expect(
        find.text(
          sources.firstWhere((s) => s.type == ExtensionType.bangumi).name,
        ),
        findsNothing,
      );
      final button = find.byKey(ValueKey('quick-${source.package}'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      // Let real filesystem writes complete between simulated frames.
      for (
        var i = 0;
        i < 160 && find.text('Lista para usar').evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(source.state, QuickSourceState.active);
      await tester.pumpAndSettle();
      expect(ExtensionUtils.runtimes.keys, [source.package]);
      expect(find.text('Lista para usar'), findsOneWidget);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(result?.choice, SourceChoice.open);
      expect(result?.source?.package, source.package);
      // The operation queue was created by the button in the simulated zone.
      // Close it here before the real-time tearDown starts.
      await ExtensionUtils.runtimes.remove(source.package)!.retire();
    },
  );
  testWidgets(
    'an episode returns to its original detail and only offers anime',
    (tester) async {
      final anime = sources.firstWhere((s) => s.type == ExtensionType.bangumi);
      await tester.runAsync(
        () => anime.addOrEnable(anime.state, DiscoverCancellation()),
      );
      SourceResult? result;
      await open(tester, forTitle: true, done: (choice) => result = choice);
      expect(find.text('MangaDex'), findsNothing);
      expect(find.text('Explorar el repositorio'), findsNothing);
      final use = find.text('Usar');
      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(result?.choice, SourceChoice.added);
      expect(find.byType(FirstSourceDialog), findsNothing);
    },
  );
  testWidgets(
    'empty categories and searches recover on small screens without installing anything',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(355, 460));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await open(tester, type: ExtensionType.fikushon);
      expect(find.text('Usar enlace').hitTestable(), findsOneWidget);
      expect(find.text('Repositorio').hitTestable(), findsOneWidget);
      expect(find.textContaining('No hay fuentes'), findsOneWidget);
      await tester.ensureVisible(find.text('Quitar filtros'));
      await tester.tap(find.text('Quitar filtros'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'nothing.invalid');
      await tester.pumpAndSettle();
      expect(find.textContaining('No se encontraron'), findsOneWidget);
      final match = sources.first;
      await tester.enterText(find.byType(TextField), match.host.toUpperCase());
      await tester.pumpAndSettle();
      expect(find.text(match.name), findsOneWidget);
      expect(ExtensionUtils.runtimes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
