import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/views/dialogs/review_extension_import.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/extension_share.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/services/extension_approval.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/views/community/shared_extension_card.dart';

String _wire(List<String> fields) =>
    '${ExtensionShare.prefix}${base64Url.encode(utf8.encode(jsonEncode(fields)))}';
List<String> _read(String msg) =>
    (jsonDecode(
              utf8.decode(
                base64Url.decode(msg.substring(ExtensionShare.prefix.length)),
              ),
            )
            as List)
        .cast<String>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String original;
  late ExtensionShare official;
  var probes = 0;
  final importer = UrlSourceImporter(
    probe: (_, __, ___) async {
      probes++;
      return [
        ExtensionListItem(
          title: 'Example',
          url: 'https://media.example.org/show/',
        ),
      ];
    },
  );

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('eri-reference-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: root,
      cacheDirectory: root,
    );
    await Directory(ExtensionUtils.extensionsDir).create(recursive: true);
    Hive.init(root.path);
    JiruHubStorage.settings = await Hive.openBox('settings');
    original = await ExtensionRepository.readScript(
      (await ExtensionRepository.fromAssets()).entries.first,
    );
    official = await ExtensionShare.fromScript(original);
  });
  tearDown(() async {
    for (final runtime in ExtensionUtils.runtimes.values) {
      await runtime.retire();
    }
    ExtensionUtils.runtimes.clear();
    ExtensionUtils.installedExtensions.clear();
    await for (final entry in Directory(
      ExtensionUtils.extensionsDir,
    ).list(followLinks: false)) {
      await entry.delete();
    }
    await JiruHubStorage.settings.clear();
    probes = 0;
  });
  tearDownAll(() async {
    await Hive.close();
    await root.delete(recursive: true);
  });

  test('chat recognizes only official bundled links, offline', () async {
    for (final link in [
      'https://raw.githubusercontent.com/SkContreras/eri/main/extensions/animeav1.com.js',
      'https://github.com/SkContreras/eri/blob/main/extensions/animeav1.com.js?raw=true',
    ]) {
      expect(ExtensionShare.isReference(link), isTrue);
      expect((await ExtensionShare.read(link))!.message, official.message);
    }
    for (final link in [
      'https://github.com/Other/eri/blob/main/extensions/animeav1.com.js',
      'https://github.com/SkContreras/eri/blob/main/extensions/unknown.js',
      'https://github.com/SkContreras/eri/blob/main/extensions/tioanime.js#other',
      'https://tioanime.com/',
      'https://eri-watch-party.vercel.app/sala#ERI2.example',
    ]) {
      expect(ExtensionShare.isReference(link), isFalse);
      expect(await ExtensionShare.read(link), isNull);
    }
    expect(ExtensionUtils.installedExtensions, isEmpty);
  });

  test(
    'every eligible package is pinned to the receiving app, not to a link',
    () async {
      final repo = await ExtensionRepository.fromAssets();
      for (final row in repo.entries) {
        final script = await ExtensionRepository.readScript(row);
        if (row['nsfw'].toString() == 'true') {
          await expectLater(
            ExtensionShare.fromScript(script),
            throwsFormatException,
          );
          continue;
        }
        final item = await ExtensionShare.fromScript(script);
        expect(item.message.length, lessThan(1000));
        expect(_read(item.message), [
          'catalog',
          row['package'],
          row['version'],
          row['sha256'],
        ]);
        expect(
          (await ExtensionShare.read(item.message))?.extension.package,
          row['package'],
        );
      }
    },
  );

  test(
    'rejects edited scripts, extra fields, package spoofing, stale bytes and arbitrary links',
    () async {
      await expectLater(
        ExtensionShare.fromScript('$original\n// edited'),
        throwsFormatException,
      );
      final valid = _read(official.message);
      for (final row in [
        [...valid, 'other'],
        [...valid]..[1] = 'eriopenanimation',
        [...valid]..[2] = 'v999',
        [...valid]..[3] = 'a' * 64,
        [...valid]..[0] = 'script',
        [...valid]..[1] = '../photo',
        [...valid]..[1] = 'https://media.example.org/source.js',
      ]) {
        expect(await ExtensionShare.read(_wire(row)), isNull);
      }
      for (final value in ['bad', '\u0000', 'x' * 1001, '$original!']) {
        expect(
          await ExtensionShare.read('${ExtensionShare.prefix}$value'),
          isNull,
        );
      }
      for (final id in [
        '../test',
        'con',
        'NUL.txt',
        r'a\b',
        'aa/bb',
        'a.',
        r'C:\folder',
        'a:b',
      ]) {
        expect(ExtensionUtils.validPackage(id), isFalse);
      }
    },
  );

  test(
    'custom sources use only the local template and make no request until Install',
    () async {
      final source = await importer.prepare(
        'https://media.example.org/es/',
        name: 'Mi colección',
      );
      final ref = await ExtensionShare.fromScript(source.script);
      final fields = _read(ref.message);
      final uri = Uri.parse('https://media.example.org/es/');
      final generic = await renderUrlSource(
        uri,
        name: 'Mi colección',
        includeDesktopRules: false,
      );
      expect(generic, contains('const siteRules = null;'));
      expect(
        fields.last,
        ExtensionApproval.digest(catalogSourceIdentity(uri, generic)),
      );
      expect(
        await ExtensionShare.read(_wire([...fields]..[3] = '0' * 64)),
        isNull,
      );
      expect(fields.take(3), [
        'site',
        'https://media.example.org/es/',
        'Mi colección',
      ]);
      await expectLater(
        ExtensionShare.fromScript('${source.script}\n// edit'),
        throwsFormatException,
      );
      final card = await ExtensionShare.read(ref.message);
      expect(card!.extension.name, 'Mi colección');
      expect(ExtensionUtils.runtimes, isEmpty);
      expect(probes, 1);
      await card.install(
        cancellation: DiscoverCancellation(),
        importer: importer,
      );
      expect(probes, 2);
      final runtime = ExtensionUtils.runtimes[source.package]!;
      expect(runtime.isinit, isFalse);
      expect(
        await File(
          '${ExtensionUtils.extensionsDir}/${source.package}.js',
        ).readAsString(),
        source.script,
      );
      expect(
        (await ExtensionShare.fromInstalled(source.package)).message,
        ref.message,
      );
      await expectLater(
        card.install(cancellation: DiscoverCancellation(), importer: importer),
        throwsFormatException,
      );
      expect(probes, 2);
    },
  );

  test(
    'site references refuse private, credentialed, active and ambiguous destinations even with a matching local hash',
    () async {
      for (final address in [
        'http://media.example.org/',
        'https://127.0.0.1/',
        'https://intranet.local/',
        'https://media.example.org/source.js',
        'https://media.example.org/app.exe',
        'https://media.example.org/a?token=x',
        'https://media.example.org:8080/',
        'https://media.example.org/a.mp4',
      ]) {
        final script = await renderUrlSource(Uri.parse(address));
        await expectLater(
          ExtensionShare.fromScript(script),
          throwsFormatException,
          reason: address,
        );
      }
      final ref = await ExtensionShare.fromScript(
        await renderUrlSource(Uri.parse('https://media.example.org/')),
      );
      for (final invalid in [
        'https://a:b@example.org/',
        'file:///tmp/',
        'https://[::1]/',
      ]) {
        expect(
          await ExtensionShare.read(
            _wire([..._read(ref.message)]..[1] = invalid),
          ),
          isNull,
        );
      }
      expect(probes, 0);
    },
  );

  test(
    'existing files including symlinks survive and cancellation prevents writes',
    () async {
      final path =
          '${ExtensionUtils.extensionsDir}/${official.extension.package}.js';
      final file = File(path);
      await expectLater(
        official.install(cancellation: DiscoverCancellation()..cancel()),
        throwsA(isA<DiscoverCancelled>()),
      );
      expect(await file.exists(), isFalse);
      await file.writeAsString('my version');
      await expectLater(
        official.install(cancellation: DiscoverCancellation()),
        throwsA(isA<FileSystemException>()),
      );
      expect(await file.readAsString(), 'my version');
      if (!Platform.isWindows) {
        await file.delete();
        final dest = '${root.path}/do-not-create';
        await Link(path).create(dest);
        await expectLater(
          official.install(cancellation: DiscoverCancellation()),
          throwsA(isA<FileSystemException>()),
        );
        expect(await Link(path).target(), dest);
        expect(await File(dest).exists(), isFalse);
      }
      expect(ExtensionUtils.installedExtensions, isEmpty);
    },
  );

  test(
    'external script imports require public HTTPS before requesting bytes',
    () async {
      for (final uri in [
        'file:///tmp/source.js',
        'http://example.org/a.js',
        'https://127.0.0.1/a.js',
        'https://[::1]/script.js',
        'https://host.local/data.js',
        'https://user@host.org/test.js',
        'https://example.org/a.js#trick',
        'https://example.org:8080/a.js',
      ]) {
        await expectLater(
          PublicSourcePage.readScript(uri),
          throwsA(isA<SourcePageException>()),
          reason: uri,
        );
      }
    },
  );

  test(
    'a folder drop stays inactive, and a change invalidates only the approved bytes',
    () async {
      const package = 'studio.custom';
      final source = original.replaceFirst(
        RegExp(r'^// @package[ \t]+[^\r\n]+', multiLine: true),
        '// @package $package',
      );
      final file = File('${ExtensionUtils.extensionsDir}/$package.js');
      await file.writeAsString(source);
      expect(await ExtensionUtils.installByPath(file.path), isTrue);
      expect(ExtensionUtils.needsReview(package), isTrue);
      expect(ExtensionUtils.isEnabled(package), isFalse);
      expect(ExtensionUtils.runtimes, isEmpty);
      await ExtensionUtils.setEnabled(package, true);
      expect(ExtensionUtils.runtimes, isEmpty);
      await ExtensionUtils.installValidatedScript(
        source,
        preserveEnabled: true,
        expectedDigest: ExtensionApproval.digest(source),
      );
      expect(ExtensionUtils.needsReview(package), isFalse);
      expect(ExtensionUtils.isEnabled(package), isTrue);
      expect(
        JiruHubStorage.settings.get(ExtensionApproval.key(package)),
        ExtensionApproval.digest(source),
      );
      final first = ExtensionUtils.runtimes[package]!;
      expect(first.isinit, isFalse);
      await file.writeAsString('$source\n// external change');
      expect(await ExtensionUtils.installByPath(file.path), isTrue);
      expect(ExtensionUtils.needsReview(package), isTrue);
      expect(ExtensionUtils.isEnabled(package), isFalse);
      expect(first.isAvailable, isFalse);
      expect(ExtensionUtils.runtimes, isEmpty);
      await file.writeAsString(source);
      expect(await ExtensionUtils.installByPath(file.path), isTrue);
      expect(ExtensionUtils.isEnabled(package), isTrue);
      expect(ExtensionUtils.runtimes[package]?.isinit, isFalse);
      await ExtensionUtils.setEnabled(package, false);
      await ExtensionUtils.installValidatedScript(
        '$source\n// reviewed',
        preserveEnabled: true,
        expectedDigest: ExtensionApproval.digest(source),
      );
      expect(ExtensionUtils.runtimes, isEmpty);
      expect(ExtensionUtils.isEnabled(package), isFalse);
    },
  );

  test('a bundled reader keeps its local display name when shared', () async {
    final script = await renderUrlSource(
      Uri.parse('https://jkanime.net/'),
      name: 'Mi colección',
    );
    final ext = ExtensionUtils.parseExtension(script);
    expect(ext.name, 'Mi colección');
    expect(await ExtensionApproval.permits(ext, script), isTrue);
    await ExtensionUtils.installValidatedScript(
      script,
      onlyIfAbsent: true,
      expectedDigest: null,
    );
    final card = await ExtensionShare.fromInstalled(ext.package);
    expect(card.attachedScript, script);
    expect(ExtensionAttachment.read(card.message)!.name, 'Mi colección');
    final modified = '$script\n// unrelated edit';
    await ExtensionUtils.installValidatedScript(
      modified,
      expectedDigest: ExtensionApproval.digest(script),
    );
    await expectLater(
      ExtensionShare.fromInstalled(ext.package),
      throwsFormatException,
    );
  });

  test(
    'generated site readers survive the upgrade, appended code does not',
    () async {
      for (final url in [
        'https://feed.example.org/site/',
        'https://cdn.example.org/my.mp4',
      ]) {
        final uri = Uri.parse(url);
        final reader = await renderUrlSource(uri, name: 'Sitio local');
        final ext = ExtensionUtils.parseExtension(reader);
        expect(await ExtensionApproval.permits(ext, reader), isTrue);
        expect(
          await ExtensionApproval.permits(ext, '$reader\n// edit'),
          isFalse,
        );
      }
      final ext = ExtensionUtils.parseExtension(original);
      expect(await ExtensionApproval.permits(ext, original), isTrue);
      expect(
        await ExtensionApproval.permits(ext, '$original\n// new code'),
        isFalse,
      );
    },
  );

  testWidgets(
    'manual imports protect catalog IDs and require explicit installation',
    (tester) async {
      late BuildContext host;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              host = context;
              return const Scaffold(body: Text('host'));
            },
          ),
        ),
      );
      Future<void> showReview(
        String package,
        String script, {
        required bool expected,
      }) async {
        bool? accepted;
        late final Future<void> done;
        await tester.runAsync(() async {
          done =
              reviewExtensionImport(
                host,
                package: package,
                script: script,
                installed: false,
                origin: Uri.parse('https://mirror.example/app.js'),
              ).then((ok) {
                accepted = ok;
              });
          for (
            var i = 0;
            i < 150 && accepted == null && !Navigator.canPop(host);
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();
        final install = find.byKey(const ValueKey('extension-install-manual'));
        if (package == 'sample.manual') {
          expect(find.text('mirror.example'), findsOneWidget);
          expect(accepted, isNull);
          expect(find.text('View code'), findsOneWidget);
          expect(tester.widget<FilledButton>(install).onPressed, isNotNull);
          await tester.tap(expected ? install : find.text('Cancel'));
        } else {
          expect(install, findsNothing);
          if (!expected) {
            expect(find.text('Protected package'), findsOneWidget);
            await tester.tap(find.text('Close'));
          }
        }
        await tester.pumpAndSettle();
        await tester.runAsync(() => done.timeout(const Duration(seconds: 2)));
        expect(accepted, expected);
        expect(ExtensionUtils.runtimes, isEmpty);
      }

      await showReview(official.extension.package, original, expected: true);
      await showReview(
        official.extension.package,
        '$original\n// modified',
        expected: false,
      );
      await showReview('urlsource.demo', 'sample', expected: false);
      await showReview('sample.manual', '// data', expected: false);
      await showReview('sample.manual', '// data', expected: true);
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> waitForInstall(WidgetTester tester) async {
    for (
      int frame = 0;
      frame < 20 && find.text('Instalar').evaluate().isEmpty;
      frame++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('A custom alias cannot select a catalog badge', (tester) async {
    final card = await tester.runAsync(() async {
      final source = await importer.prepare(
        'https://media.example.org/es/',
        name: 'JKAnime',
      );
      return ExtensionShare.fromScript(source.script);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 246,
            child: SharedExtensionCard(
              wire: card!.message,
              es: true,
              mine: false,
            ),
          ),
        ),
      ),
    );
    await waitForInstall(tester);
    expect(find.text('Fuente personalizada'), findsOneWidget);
    expect(find.text('https://media.example.org/es/'), findsOneWidget);
    expect(find.byIcon(Icons.language_rounded), findsOneWidget);
    expect(find.byIcon(Icons.bolt_rounded), findsNothing);
    expect(find.text('Instalar'), findsOneWidget);
    expect(probes, 1);
    expect(ExtensionUtils.installedExtensions, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a received reference is a narrow offline card until explicitly installed',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: SharedExtensionCard(
                wire: official.message,
                es: true,
                mine: false,
              ),
            ),
          ),
        ),
      );
      await waitForInstall(tester);
      expect(find.text(official.extension.name), findsOneWidget);
      expect(find.text('Instalar'), findsOneWidget);
      expect(ExtensionUtils.installedExtensions, isEmpty);
      expect(find.text(official.message), findsNothing);
      await tester.runAsync(() async {
        await tester.tap(find.text('Instalar'));
        for (
          int i = 0;
          i < 100 && ExtensionUtils.installedExtensions.isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Ya instalada'), findsOneWidget);
      expect(find.text('Instalar'), findsNothing);
      expect(
        ExtensionUtils.runtimes[official.extension.package]?.isinit,
        isFalse,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Web handoff asks for confirmation and installs the exact package',
    (tester) async {
      final input =
          'sameeri://extension/${official.extension.package}/${official.scriptDigest}';
      final parsed = EriLink.parse(input)!;
      expect(parsed.kind, EriDestination.catalog);
      late BuildContext host;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              host = context;
              return const Scaffold(body: Text('home'));
            },
          ),
        ),
      );
      late Future<void> completion;
      await tester.runAsync(() async {
        completion = openCatalogExtension(host, parsed.value, es: true);
        for (var i = 0; i < 120 && !Navigator.canPop(host); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump(const Duration(milliseconds: 500));
      await waitForInstall(tester);
      expect(find.text('Extensiones de Eri'), findsOneWidget);
      expect(find.text(official.extension.name), findsOneWidget);
      expect(find.text('Instalar'), findsOneWidget);
      expect(ExtensionUtils.installedExtensions, isEmpty);
      expect(find.text(official.message), findsNothing);
      await tester.runAsync(() async {
        await tester.tap(find.text('Instalar'));
        for (
          int i = 0;
          i < 100 && ExtensionUtils.installedExtensions.isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Ya instalada'), findsOneWidget);
      expect(find.text('Instalar'), findsNothing);
      expect(
        ExtensionUtils.runtimes[official.extension.package]?.isinit,
        isFalse,
      );
      expect(tester.takeException(), isNull);
      expect(
        ExtensionUtils.matchesInstalledScript(
          official.extension.package,
          official.scriptDigest,
        ),
        isTrue,
      );
      await tester.tap(find.text('Cerrar'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => completion.timeout(const Duration(seconds: 2)),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
