import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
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
      expect(PublishedExtension.read(official), isNull);
      for (final invalid in [
        official.replaceFirst('SkContreras', 'someone'),
        official.replaceFirst('animeav1.com', 'example.org'),
        official.replaceFirst('animeav1.com', 'tiohentai'),
        '$official#other',
      ]) {
        expect(ExtensionShare.isReference(invalid), isFalse);
        expect(PublishedExtension.read(invalid), isNull);
      }
      final draft = PublishedExtension.read(tio)!;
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
        expect(PublishedExtension.read(wire), isNull);
      }
      expect(ExtensionUtils.installedExtensions, isEmpty);
    },
  );

  test('the release transport cannot be used to load arbitrary URLs', () async {
    const root = PublicSourcePage.releaseRoot;
    for (final url in [
      'https://other.example/extensions/file.js',
      '$root/../main/index.json',
      '$root/extensions/../../example.js',
      '$root/extensions/example.js?query=1',
      '$root/extensions/%2e%2e%2fexample.js',
      '$root/extensions/file.js#other',
    ]) {
      await expectLater(
        PublicSourcePage.readRelease(url),
        throwsA(
          isA<SourcePageException>().having((e) => e.code, 'code', 'blocked'),
        ),
      );
    }
  });

  final jk = reference(
    'jkanime.net',
    'v0.2.6',
    '4904761150d08a7f71e23271e301603048409b3509aa660fc0cf6bd1e653a60b',
  );

  test(
    'cancelled or substituted downloads cannot install or grant approval',
    () async {
      final ref = PublishedExtension.read(jk)!;
      final stop = DiscoverCancellation();
      await expectLater(
        ref.install(
          cancellation: stop,
          fetch: (url, {cancellation}) async {
            expect(url, endsWith('/extensions/jkanime.net.js'));
            stop.cancel();
            return 'untrusted';
          },
        ),
        throwsA(isA<DiscoverCancelled>()),
      );
      await expectLater(
        ref.install(
          cancellation: DiscoverCancellation(),
          fetch: (url, {cancellation}) async => 'changed',
        ),
        throwsFormatException,
      );
      expect(ExtensionUtils.packageExists(ref.identifier), isFalse);
      expect(
        JiruHubStorage.settings.get(ExtensionApproval.key(ref.identifier)),
        isNull,
      );
      for (final invalid in [
        'https://127.0.0.1/',
        'http://site.org/',
        'https://site.org/?token=123',
        'https://site.org/movie.mp4',
        'https://site.org/subpage',
        'https://me@site.org/',
      ]) {
        expect(PublishedExtension.canMatch(Uri.parse(invalid)), isFalse);
      }
      await expectLater(
        PublishedExtension.forHomepage(
          Uri.parse(known),
          DiscoverCancellation(),
          fetch: (url, {cancellation}) async => '[]',
        ),
        throwsFormatException,
      );
    },
  );

  const staged = bool.fromEnvironment('ERI_STAGED_ASSETS');
  testWidgets(
    'receiving a release never asks for a URL and only connects after a click',
    (tester) async {
      var downloads = 0;
      final source = staged
          ? 'tampered'
          : await tester.runAsync(
              () => File('extensions/animeav1.com.js').readAsString(),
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
                fetch: (url, {cancellation}) async {
                  downloads++;
                  expect(
                    url,
                    matches(
                      RegExp(
                        r'^https://raw\.githubusercontent\.com/SkContreras/eri/[a-f0-9]{40}/extensions/animeav1\.com\.js$',
                      ),
                    ),
                  );
                  return source!;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('animeav1.com'), findsOneWidget);
      expect(find.text(av1), findsNothing);
      expect(downloads, 0);
      await tester.runAsync(() async {
        await tester.tap(find.text('Instalar'));
        for (
          var i = 0;
          i < 100 && !staged && ExtensionUtils.installedExtensions.isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(downloads, 1);
      if (staged) {
        expect(find.text('Reintentar'), findsOneWidget);
        expect(ExtensionUtils.installedExtensions, isEmpty);
      } else {
        expect(ExtensionUtils.installedExtensions.keys.single, 'animeav1.com');
        expect(find.text('Ya instalada'), findsOneWidget);
        expect(ExtensionUtils.isEnabled('animeav1.com'), isTrue);
        expect(ExtensionUtils.runtimes['animeav1.com']!.isinit, isFalse);
        await tester.runAsync(() async {
          expect(
            (await ExtensionShare.fromInstalled('animeav1.com')).message,
            av1,
          );
          await expectLater(
            PublishedExtension.read(
              av1,
            )!.install(cancellation: DiscoverCancellation()),
            throwsA(isA<ExtensionAlreadyInstalled>()),
          );
        });
      }
      expect(tester.takeException(), isNull);
    },
  );

  if (!staged) {
    test(
      'all non-adult desktop releases round-trip and only exact homepages match',
      () async {
        Future<String> release(
          String url, {
          DiscoverCancellation? cancellation,
        }) => File(
          url.endsWith('/index.json')
              ? 'index.json'
              : 'extensions/${Uri.parse(url).pathSegments.last}',
        ).readAsString();
        final index =
            jsonDecode(await File('index.json').readAsString()) as List;
        for (final row in index.cast<Map<String, dynamic>>()) {
          final wire = reference(
            row['package'] as String,
            row['version'] as String,
            row['sha256'] as String,
          );
          final ref = PublishedExtension.read(wire);
          if (row['nsfw'].toString() == 'true') {
            expect(ref, isNull);
            continue;
          }
          final script = await ref!.verifiedScript(
            DiscoverCancellation(),
            fetch: release,
          );
          expect((await ExtensionShare.fromScript(script)).message, wire);
          await expectLater(
            ExtensionShare.fromScript('$script // edited'),
            throwsFormatException,
          );
        }
        for (final wire in [tio, jk]) {
          final ref = PublishedExtension.read(wire)!;
          final script = await ref.verifiedScript(
            DiscoverCancellation(),
            fetch: release,
          );
          final site = normalizeUrlSource(
            ExtensionUtils.parseExtension(script).webSite,
          );
          final prepared = await PublishedExtension.forHomepage(
            site,
            DiscoverCancellation(),
            fetch: release,
          );
          expect(prepared!.script, script);
          expect(prepared.package, ref.identifier);
        }
        for (final other in [
          'tioanime.com.example.org',
          'tiohentai.com',
          'jkanime.org.es',
        ]) {
          expect(
            await PublishedExtension.forHomepage(
              normalizeUrlSource(other),
              DiscoverCancellation(),
              fetch: release,
            ),
            isNull,
          );
        }
      },
    );
  }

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
