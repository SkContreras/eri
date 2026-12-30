import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/community/desktop_links.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/extension_approval.dart';
import 'package:jiruhub/services/repository_link.dart';
import 'package:jiruhub/services/user_repository.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/dialogs/extension_repositories.dart';
import 'package:jiruhub/views/widgets/extension/store_catalog.dart';

const base = 'sameeri://extensiones/team/collection';
const index =
    'https://raw.githubusercontent.com/team/collection/main/index.json';

String script(String id, String version) =>
    '''// ==JiruHubExtension==
// @name Test $id
// @author Test
// @package $id
// @version $version
// @type bangumi
// @lang es
// @webSite https://media.example
// @license MIT
// ==/JiruHubExtension==
''';

Map<String, Object> row(String id, [String version = 'v1.0.0']) => {
  'package': id,
  'name': 'Test $id',
  'type': 'bangumi',
  'author': 'Test',
  'version': version,
  'url': 'extensions/$id.js',
  'sha256': ExtensionApproval.digest(script(id, version)),
};

String action(String id) => '$base/$id/${row(id)["sha256"]}';
Future<UserRepository> load(List<Object?> rows) =>
    UserRepository.load(index, read: (_) async => jsonEncode(rows));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('desktop intents are constrained and do not enter chat', () {
    final request = RepositoryLink.parse(action('sample'))!;
    expect(request.index.toString(), index);
    expect(request.package, 'sample');
    expect(EriLink.parseChat(action('sample')), isNull);
    for (final url in [
      '$base/../x',
      '$base?open=file',
      '$base/a',
      '$base/a/abc',
      '$base/%2f',
      '$base\n',
      '$base#script',
      '$base/a/${'f' * 65}',
      'sameeri://extensiones/https://example.org',
      'sameeri://extensiones//repo',
    ]) {
      expect(RepositoryLink.parse(url), isNull, reason: url);
    }
  });

  test('cold and warm requests reach the same instance once', () async {
    final dir = await Directory.systemTemp.createTemp('eri-repo-links');
    final first = DesktopLinks(), second = DesktopLinks();
    try {
      expect(await first.start([base], directory: dir), isFalse);
      final events = first.repositories.take(2).toList();
      expect(await second.start([action('sample')], directory: dir), isTrue);
      expect(
        (await events.timeout(
          const Duration(seconds: 5),
        )).map((e) => e.package),
        [null, 'sample'],
      );
    } finally {
      await Future.wait([first.close(), second.close()]);
      await dir.delete(recursive: true);
    }
  }, skip: !Platform.isLinux && !Platform.isWindows);

  test(
    'normalizes URLs, rejects unsafe addresses and ambiguous catalogs',
    () async {
      for (final url in [
        'https://github.com/team/collection/',
        index,
        index.replaceFirst('/index.json', ''),
      ]) {
        expect(UserRepository.address(url).toString(), index);
      }
      expect(
        UserRepository.address('https://demo.example').path,
        '/index.json',
      );
      for (final url in [
        'http://example.org',
        'https://127.0.0.1',
        'https://user@demo.example',
        'https://localhost',
        'https://192.168.0.3',
        'https://demo.example:444',
        'https://demo.example/a.js',
        'https://demo.example/?token=x',
        'file:///tmp',
      ]) {
        expect(() => UserRepository.address(url), throwsFormatException);
      }
      for (final entries in [
        [row('a'), row('A')],
        [row('aux')],
        [row('urlsource.demo')],
        [row('eriopenanimation')],
        [row('a')..['url'] = 'https://other.example/a.js'],
        [row('a')..['sha256'] = 'bad'],
        [row('a')..['name'] = 'a\u202e'],
        [row('a')..['type'] = 'unknown'],
        [row('a', '0.1')],
        [null],
      ]) {
        await expectLater(load(entries), throwsFormatException);
      }
      final repo = await load([
        row('a'),
        row('b')..['nsfw'] = true,
        row('c')..['nsfw'] = 'true',
      ]);
      expect(repo.entries.single.package, 'a');
      expect(
        () => repo.pinned(RepositoryLink.parse(action('b'))!),
        throwsFormatException,
      );
      expect(
        () => repo.pinned(RepositoryLink.parse('$base/a/${'0' * 64}')!),
        throwsFormatException,
      );
    },
  );

  if (!isStoreEdition) return;
  late Directory folder;
  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('eri-store-user-repos');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: folder,
      cacheDirectory: folder,
    );
    Hive.init(JiruHubDirectory.root);
    JiruHubStorage.settings = await Hive.openBox('repo-settings');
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

  test('saving and forgetting do not install or remove extensions', () async {
    final repo = await load([row('sample')]);
    expect(UserRepository.saved, isEmpty);
    await repo.save();
    await repo.save();
    expect(UserRepository.saved, [index]);
    final entry = repo.pinned(RepositoryLink.parse(action('sample'))!);
    await expectLater(
      entry.prepare(read: (_) async => 'changed'),
      throwsFormatException,
    );
    final review = await entry.prepare(
      read: (_) async => script('sample', 'v1.0.0'),
    );
    expect(ExtensionUtils.alreadyInstalled('sample'), isFalse);
    await review.install();
    expect(ExtensionApproval.publicOnly('sample'), isTrue);
    await UserRepository.forget(index);
    expect(UserRepository.saved, isEmpty);
    expect(entry.status, RepositoryStatus.current);
    final newer = (await load([row('sample', 'v1.10.0')])).entries.single;
    expect(newer.status, RepositoryStatus.update);
    await (await newer.prepare(
      read: (_) async => script('sample', 'v1.10.0'),
    )).install();
    expect(entry.status, RepositoryStatus.conflict);
    final older = (await load([row('sample', 'v1.9.0')])).entries.single;
    expect(older.selectable, isFalse);
    final next = (await load([row('sample', 'v2.0.0')])).entries.single;
    final pending = await next.prepare(
      read: (_) async => script('sample', 'v2.0.0'),
    );
    final file = File('${ExtensionUtils.extensionsDir}/sample.js');
    await file.writeAsString('edited during review');
    await expectLater(pending.install(), throwsStateError);
    expect(await file.readAsString(), 'edited during review');
  });

  test('metadata must match even with a valid checksum', () async {
    final repo = await load([row('test')..['author'] = 'Impostor']);
    await expectLater(
      repo.entries.single.prepare(read: (_) async => script('test', 'v1.0.0')),
      throwsFormatException,
    );
  });

  testWidgets(
    'the Store shortcut fetches only on demand and installs one verified file',
    (tester) async {
      final reads = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => StoreCatalogBanner(
                es: false,
                tutorial: () {},
                open: () => showDialog<void>(
                  context: context,
                  builder: (_) => ExtensionRepositories(
                    suggested: true,
                    readIndex: (url) async {
                      reads.add(url);
                      return jsonEncode([
                        row('fresh'),
                        row('hidden')..['nsfw'] = true,
                      ]);
                    },
                    readScript: (url) async {
                      reads.add(url);
                      return script('fresh', 'v1.0.0');
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(reads, isEmpty);
      expect(find.text(UserRepository.suggested), findsOneWidget);
      await tester.tap(find.text('Browse catalog'));
      await tester.pumpAndSettle();
      const root = 'https://raw.githubusercontent.com/SkContreras/eri/main';
      expect(reads, ['$root/index.json']);
      expect(find.text('Test hidden'), findsNothing);
      expect(ExtensionUtils.alreadyInstalled('fresh'), isFalse);
      await tester.enterText(find.byType(TextField), 'fresh');
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => tester.tap(find.byKey(const ValueKey('install-fresh'))),
      );
      for (
        var i = 0;
        i < 100 && find.text('Installed').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(reads, ['$root/index.json', '$root/extensions/fresh.js']);
      expect(find.text('Installed'), findsOneWidget);
      expect(find.text('Install'), findsNothing);
      expect(ExtensionUtils.alreadyInstalled('fresh'), isTrue);
      expect(ExtensionApproval.publicOnly('fresh'), isTrue);
      expect(UserRepository.saved, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an installed version always requires review before replacement',
    (tester) async {
      await tester.runAsync(() async {
        final existing = (await load([row('upgrade')])).entries.single;
        final prepared = await existing.prepare(
          read: (_) async => script('upgrade', 'v1.0.0'),
        );
        await prepared.install();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExtensionRepositories(
              suggested: true,
              readIndex: (_) async => jsonEncode([row('upgrade', 'v2.0.0')]),
              readScript: (_) async => script('upgrade', 'v2.0.0'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Install'), findsNothing);
      await tester.runAsync(() => tester.tap(find.text('Review update')));
      const button = Key('install-repository-selection');
      for (var i = 0; i < 100 && find.byKey(button).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(tester.widget<FilledButton>(find.byKey(button)).enabled, isFalse);
      expect(ExtensionUtils.installedExtensions['upgrade']?.version, 'v1.0.0');
    },
  );

  testWidgets(
    'suggested catalog refuses altered bytes and lets the user retry',
    (tester) async {
      var attempts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExtensionRepositories(
              suggested: true,
              readIndex: (_) async {
                if (++attempts == 1) throw const SocketException('offline');
                return jsonEncode([row('altered')]);
              },
              readScript: (_) async => 'tampered',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('install-altered')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not verify'), findsOneWidget);
      expect(ExtensionUtils.alreadyInstalled('altered'), isFalse);
      expect(ExtensionApproval.publicOnly('altered'), isFalse);
    },
  );

  testWidgets(
    'single web request shows the exact script and waits for consent',
    (tester) async {
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExtensionRepositories(
              link: RepositoryLink.parse(action('direct')),
              readIndex: (_) async => jsonEncode([row('direct'), row('other')]),
              readScript: (url) async {
                reads++;
                expect(
                  url,
                  index.replaceFirst('index.json', 'extensions/direct.js'),
                );
                return script('direct', 'v1.0.0');
              },
            ),
          ),
        ),
      );
      for (
        var i = 0;
        i < 80 && find.text('Install (1)').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('Review installation'), findsOneWidget);
      expect(find.text('Install (1)'), findsOneWidget);
      expect(find.text('View code'), findsOneWidget);
      expect(reads, 1);
      expect(ExtensionUtils.alreadyInstalled('direct'), isFalse);
      expect(UserRepository.saved, isEmpty);
    },
  );

  testWidgets(
    'the catalog supports manual input, filtering and multiple selection',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExtensionRepositories(
              readIndex: (url) async => jsonEncode([row('alpha'), row('beta')]),
              readScript: (url) async => script(
                Uri.parse(url).pathSegments.last.replaceFirst('.js', ''),
                'v1.0.0',
              ),
            ),
          ),
        ),
      );
      await tester.enterText(
        find.byType(TextField),
        'https://github.com/team/collection',
      );
      await tester.tap(find.text('Open repository'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test alpha'));
      await tester.enterText(find.byType(TextField), 'beta');
      await tester.pumpAndSettle();
      expect(find.text('Test alpha'), findsNothing);
      await tester.tap(find.text('Test beta'));
      await tester.pumpAndSettle();
      expect(find.text('Review (2)'), findsOneWidget);
      expect(ExtensionUtils.alreadyInstalled('beta'), isFalse);
      await tester.tap(find.text('Review (2)'));
      for (
        var i = 0;
        i < 80 && find.text('Install (2)').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('Install (2)'), findsOneWidget);
      expect(ExtensionUtils.alreadyInstalled('alpha'), isFalse);
      expect(ExtensionUtils.alreadyInstalled('beta'), isFalse);
      await tester.runAsync(() => tester.tap(find.text('Install (2)')));
      for (
        var i = 0;
        i < 100 && !ExtensionUtils.alreadyInstalled('beta');
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(ExtensionUtils.alreadyInstalled('alpha'), isTrue);
      expect(ExtensionUtils.alreadyInstalled('beta'), isTrue);
      expect(ExtensionApproval.publicOnly('alpha'), isTrue);
      expect(ExtensionApproval.publicOnly('beta'), isTrue);
    },
  );
}
