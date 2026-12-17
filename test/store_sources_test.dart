import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/extension_share.dart';
import 'package:jiruhub/services/extension_approval.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/services/media/web_servers.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/utils/url_source_template.dart';
import 'package:jiruhub/views/community/shared_extension_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const known = 'https://tioanime.com/';

  if (!isStoreEdition) {
    test('the desktop edition retains its bundled readers', () async {
      expect(urlSourceAdapterAsset(Uri.parse(known)), 'extensions/tioanime.js');
      expect((await ExtensionRepository.fromAssets()).entries, isNotEmpty);
    });
    return;
  }

  late Directory folder;
  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('eri-store-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: folder,
      cacheDirectory: folder,
    );
    Hive.init(JiruHubDirectory.root);
    JiruHubStorage.settings = await Hive.openBox('sources');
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

  test('the Store build has a separate profile and no repository', () async {
    expect(JiruHubDirectory.root, endsWith('jiruhub-store'));
    expect(ExtensionRepository.official, isEmpty);
    expect((await ExtensionRepository.fromAssets()).entries, isEmpty);
    final client = Dio()..close(force: true);
    final result = await ExtensionRepository.load(
      client,
      'https://unused.example',
      CancelToken(),
    );
    expect(result.entries, isEmpty);
    expect(JiruHubStorage.getSetting(SettingKey.enableNSFW), isFalse);
    expect(
      () => ExtensionUtils.parseExtension(
        '// ==JiruHubExtension==\n// @package demo\n// @nsfw true\n// ==/JiruHubExtension==',
      ),
      throwsFormatException,
    );
  });

  test('only user input selects the origin, even for known hosts', () async {
    for (final link in [known, 'https://catalog.example/series/?page=1']) {
      final uri = Uri.parse(link);
      expect(UrlSourceTemplate.detect(uri), UrlSourceTemplate.web);
      expect(urlSourceAdapterAsset(uri), isNull);
      final script = await renderUrlSource(uri);
      expect(script, contains('const sourceUrl = "$link"'));
      expect(script, contains('const siteRules = null;'));
      expect(script, isNot(contains('animeflv.at')));
      expect(script, isNot(contains('__ERI_SOURCE_URL__')));
      final extension = ExtensionUtils.parseExtension(script);
      expect(script, isNot(contains('\r')));
      expect(await ExtensionApproval.permits(extension, script), isTrue);
      final windowsCopy = script.replaceAll('\n', '\r\n');
      expect(await ExtensionApproval.permits(extension, windowsCopy), isTrue);
      expect(
        await ExtensionApproval.permits(extension, '$script\n// edit'),
        isFalse,
      );
    }
    for (final ext in ['m3u8', 'mp4']) {
      final uri = Uri.parse('https://video.example/video.$ext');
      expect(UrlSourceTemplate.detect(uri).direct, isTrue);
    }
  });

  test('rejects empty catalogs and keeps the validated page', () async {
    const address = 'https://catalog.example/fall';
    final empty = UrlSourceImporter(probe: (_, _, _) async => []);
    await expectLater(
      empty.prepare(address),
      throwsA(
        isA<UrlSourceImportException>().having(
          (e) => e.code,
          'code',
          'empty_catalog',
        ),
      ),
    );
    final importer = UrlSourceImporter(
      probe: (_, _, _) async => [
        ExtensionListItem(title: 'Orbit', url: 'https://catalog.example/orbit'),
      ],
    );
    final result = await importer.prepare(address);
    expect(result.kind, UrlSourceKind.catalog);
    expect(result.script, contains(address));
    expect(result.itemCount, 1);
    expect(Directory(ExtensionUtils.extensionsDir).existsSync(), isFalse);
  });

  String reference(String id, String version, String digest) =>
      '${ExtensionShare.prefix}${base64Url.encode(utf8.encode(jsonEncode(['catalog', id, version, digest])))}';

  // Exact messages produced by the desktop 0.1.18 catalog.
  final av1 = reference(
    'animeav1.com',
    'v0.1.3',
    '7fe53cdbf940593ae7508f2f03c69c51189d325ac370c6d9e5156bec89f36e3b',
  );
  final tio = reference(
    'tioanime',
    'v0.2.7',
    'b26869be5db7a6013a1ff7606b6c39135f0e9485f1fcc9b42d423413a23a55a2',
  );

  test(
    'desktop references grant no script or unverified domain to Store',
    () async {
      expect(await ExtensionShare.read(av1), isNull);
      const official =
          'https://raw.githubusercontent.com/SkContreras/eri/main/extensions/animeav1.com.js';
      expect(ExtensionShare.isReference(official), isFalse);
      expect(await ExtensionShare.read(official), isNull);
      expect(SharedCatalogDraft.read(official), isNull);
      for (final invalid in [
        official.replaceFirst('SkContreras', 'someone'),
        official.replaceFirst('animeav1.com', 'example.org'),
        official.replaceFirst('animeav1.com', 'tiohentai'),
        '$official#other',
      ]) {
        expect(ExtensionShare.isReference(invalid), isFalse);
        expect(SharedCatalogDraft.read(invalid), isNull);
      }
      final draft = SharedCatalogDraft.read(tio)!;
      expect(draft.identifier, 'tioanime');
      for (final wire in [
        '${av1}x',
        reference(
          'animeav1.com',
          'v0.1.4',
          '7fe53cdbf940593ae7508f2f03c69c51189d325ac370c6d9e5156bec89f36e3b',
        ),
        reference(
          'example.org',
          'v0.1.3',
          '7fe53cdbf940593ae7508f2f03c69c51189d325ac370c6d9e5156bec89f36e3b',
        ),
        reference(
          'tiohentai',
          'v0.2.3',
          'd1887d0f00fd87e7d1daeea88abfbb83777a4af7a3d924afb9ff25f29dacb95f',
        ),
      ]) {
        expect(SharedCatalogDraft.read(wire), isNull);
      }
      for (final url in [
        'http://example.org/',
        'https://127.0.0.1/',
        'https://example.org/code.js',
      ]) {
        await expectLater(
          draft.install(url, cancellation: DiscoverCancellation()),
          throwsFormatException,
        );
      }
      await expectLater(
        SharedCatalogDraft.read(
          av1,
        )!.install('http://example.org/', cancellation: DiscoverCancellation()),
        throwsFormatException,
      );
      expect(ExtensionUtils.installedExtensions, isEmpty);
    },
  );

  testWidgets(
    'Store reviews a received catalog card before checking and installing the generic reader',
    (tester) async {
      var probes = 0;
      final importer = UrlSourceImporter(
        probe: (extension, script, _) async {
          probes++;
          expect(script, contains('const siteRules = null;'));
          expect(script, contains('https://media.example.org/'));
          expect(script, isNot(contains('animeav1.com')));
          return [
            ExtensionListItem(
              title: 'River',
              url: 'https://media.example.org/media/river',
            ),
          ];
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: SharedExtensionCard(
                wire: av1,
                mine: false,
                es: true,
                importer: importer,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('animeav1.com'), findsOneWidget);
      expect(find.text(av1), findsNothing);
      await tester.tap(find.text('Instalar'));
      await tester.pumpAndSettle();
      expect(find.text('https://animeav1.com/'), findsNothing);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text ?? '',
        isEmpty,
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(probes, 0);
      expect(ExtensionUtils.installedExtensions, isEmpty);

      await tester.runAsync(() => tester.tap(find.text('Instalar')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'https://media.example.org/',
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Comprobar e instalar'));
        for (
          var i = 0;
          i < 100 && ExtensionUtils.installedExtensions.isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(probes, 1);
      expect(
        ExtensionUtils.installedExtensions.keys.single,
        urlSourcePackage('https://media.example.org/'),
      );
      expect(find.text('Ya instalada'), findsOneWidget);
      expect(find.text('Instalar'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await expectLater(
        SharedCatalogDraft.read(av1)!.install(
          'https://media.example.org/',
          importer: importer,
          cancellation: DiscoverCancellation(),
        ),
        throwsA(isA<ExtensionAlreadyInstalled>()),
      );
      expect(probes, 1);
    },
  );

  test('automatic ranking starts with the first eligible offered server', () {
    const servers = [WebServer.hexLoad, WebServer.omega, WebServer.mixDrop];
    for (final host in ['latanime.org', 'catalog.example']) {
      expect(
        const WebServerRanking().preferred(host, servers, startup: true),
        WebServer.omega,
      );
    }
  });

  if (const bool.fromEnvironment('ERI_STAGED_ASSETS')) {
    test(
      'the actual Store asset bundle contains only generic readers',
      () async {
        final assets = (await AssetManifest.loadFromAssetBundle(
          rootBundle,
        )).listAssets();
        expect(assets, contains('assets/js/url_source_adapter.js'));
        expect(assets, contains('assets/news.json'));
        expect(assets, isNot(contains('index.json')));
        expect(
          assets.where(
            (a) =>
                a.startsWith('extensions/') || a.startsWith('assets/desktop/'),
          ),
          isEmpty,
        );
      },
    );
  }
}
