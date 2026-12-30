import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/discover_cover.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const known = 'https://tioanime.com/';

  test('only desktop applies source-specific thumbnail sizes', () {
    const cover =
        'https://uploads.mangadex.org/covers/'
        '2164c67f-75ec-42aa-b7a8-3e48d280366f/'
        '92fae668-9e23-4c7c-97aa-a41aec54ffe4.jpg.256.jpg';
    final selected = DiscoverCover.select(
      [ExtensionListItem(title: 'Example', url: '/example', cover: cover)],
      pixelWidth: 384,
      economy: false,
    )!;
    expect(
      selected.primary.url,
      isStoreEdition ? cover : cover.replaceFirst('.256.jpg', '.512.jpg'),
    );
    expect(selected.fallback?.url, isStoreEdition ? isNull : cover);
  });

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

  test('the Store profile has no bundled repository', () async {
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
      for (final invalid in [
        official.replaceFirst('SkContreras', 'someone'),
        official.replaceFirst('animeav1.com', 'example.org'),
        official.replaceFirst('animeav1.com', 'tiohentai'),
        '$official#other',
      ]) {
        expect(ExtensionShare.isReference(invalid), isFalse);
      }
      expect(await ExtensionShare.read(tio), isNull);
      expect(ExtensionAttachment.read(tio), isNull);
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
        for (final language in ['es', 'en']) {
          for (var step = 1; step <= 3; step++) {
            expect(assets, contains('assets/store_guide/$language-$step.png'));
          }
        }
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
