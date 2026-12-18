import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/extension_setting.dart';
import 'package:jiruhub/models/jiruhub_detail.dart';
import 'package:jiruhub/services/community/extension_share.dart';
import 'package:jiruhub/services/extension_approval.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/utils/custom_source.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/views/community/conversation.dart';
import 'package:jiruhub/views/community/shared_extension_card.dart';

const _host = 'studio.example.org';
const _script =
    '''
// ==JiruHubExtension==
// @name Órbita
// @package studio.orbita
// @version v1.0.0
// @author Estudio
// @lang es
// @type bangumi
// @license MIT
// @webSite https://$_host
// ==/JiruHubExtension==

export default class extends Extension {
  async latest(page) { return [{ title: "Órbita", url: "/series/orbita" }]; }
}
''';

const _friend = {
  'name': 'Luna',
  'code': '123456ABCDEF',
  'kind': 'friend',
  'color': 1,
  'avatar': 'a0',
};

class _Chat extends Community {
  _Chat() {
    code = 'ABCDEF123456';
    contacts = [_friend];
  }
  String? message, script;
  int reads = 0;
  @override
  Future<void> sendExtension(
    String target, {
    required String message,
    required String script,
    required String clientId,
  }) async {
    expect(target, _friend['code']);
    expect(clientId, hasLength(32));
    this.message = message;
    this.script = script;
  }

  @override
  Future<Json> thread(
    String target, {
    String? send,
    String? clientId,
    String? stamp,
  }) async => {
    'messages': [
      {'id': 47, 'text': message, 'mine': false, 'at': '2026-12-18T01:02:03Z'},
    ],
  };
  @override
  Future<void> acknowledge(String target, List<int> ids) async {}
  @override
  Future<String> readExtension(String target, int id) async {
    expect(target, _friend['code']);
    expect(id, 47);
    reads++;
    return base64Encode(utf8.encode(script!));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  final bridge = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  final isar = File('app/lib/libisar.so');
  final native =
      Platform.isLinux &&
      Abi.current() == Abi.linuxX64 &&
      isar.existsSync() &&
      bridge != null &&
      File(bridge).existsSync();
  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('eri-private-extension-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: root,
      cacheDirectory: root,
    );
    await Directory(ExtensionUtils.extensionsDir).create(recursive: true);
    Hive.init(root.path);
    JiruHubStorage.settings = await Hive.openBox('settings');
    if (native) {
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: isar.absolute.path},
      );
      JiruHubStorage.database = await Isar.open(
        [ExtensionSettingSchema, JiruHubDetailSchema],
        directory: root.path,
        name: 'private-extension',
      );
    }
  });

  Future<void> reset() async {
    for (final service in ExtensionUtils.runtimes.values) {
      await service.retire();
    }
    ExtensionUtils.installedExtensions.clear();
    ExtensionUtils.runtimes.clear();
    for (final file in Directory(ExtensionUtils.extensionsDir).listSync()) {
      await file.delete();
    }
    await JiruHubStorage.settings.clear();
  }

  tearDown(reset);
  tearDownAll(() async {
    if (native) await JiruHubStorage.database.close(deleteFromDisk: true);
    await Hive.close();
    await root.delete(recursive: true);
  });

  Future<void> installLocal(String script) =>
      ExtensionUtils.installValidatedScript(
        script,
        expectedDigest: null,
        onlyIfAbsent: true,
      );

  test(
    'share only the approved snapshot, never a changed file or private reader',
    () async {
      await installLocal(_script);
      final share = await ExtensionShare.fromInstalled('studio.orbita');
      expect(share.attachedScript, _script);
      expect(ExtensionAttachment.read(share.message)!.name, 'Órbita');
      expect(await ExtensionShare.read(share.message), isNull);
      await expectLater(
        share.install(cancellation: DiscoverCancellation()),
        throwsFormatException,
      );
      await File(
        '${ExtensionUtils.extensionsDir}/studio.orbita.js',
      ).writeAsString('$_script\n// edit');
      await expectLater(
        ExtensionShare.fromInstalled('studio.orbita'),
        throwsFormatException,
      );
      for (final address in [
        'https://$_host/?token=secret',
        'https://127.0.0.1/',
        'http://$_host/',
      ]) {
        final script = await renderUrlSource(
          Uri.parse(address),
          name: 'Secret',
          customCode: customSourceTemplate,
        );
        await expectLater(
          ExtensionAttachment.describe(script),
          throwsA(anything),
        );
      }
      for (final id in [
        'aux',
        '../bad',
        'urlsource.abc',
        'eriopenanimation',
        'urlsource.custom.' + '0' * 64,
      ]) {
        await expectLater(
          ExtensionAttachment.describe(
            _script.replaceFirst('studio.orbita', id),
          ),
          throwsFormatException,
        );
      }
      expect(ExtensionAttachment.read('${share.message}x'), isNull);
      await expectLater(
        ExtensionAttachment.describe(_script + 'a' * 524288),
        throwsFormatException,
      );
    },
  );

  test(
    'reject corruption and false metadata before review, cancellation and replacement',
    () async {
      final file = await ExtensionAttachment.describe(_script);
      final other = await ExtensionAttachment.describe(
        _script.replaceFirst('Órbita', 'Órbito'),
      );
      final forged = ExtensionAttachment.read(
        other.message.replaceFirst(other.digest, file.digest),
      )!;
      int reviews = 0;
      Future<void> attempt(
        ExtensionAttachment item,
        String text, {
        bool allow = false,
        DiscoverCancellation? cancel,
      }) => item.install(
        cancellation: cancel ?? DiscoverCancellation(),
        download: () async => base64Encode(utf8.encode(text)),
        review: (_) async {
          reviews++;
          cancel?.cancel();
          return allow;
        },
      );
      await expectLater(
        attempt(file, _script.replaceFirst('Órbita', 'Órbito')),
        throwsFormatException,
      );
      await expectLater(attempt(forged, _script), throwsFormatException);
      expect(reviews, 0);
      await attempt(file, _script);
      await expectLater(
        attempt(file, _script, allow: true, cancel: DiscoverCancellation()),
        throwsA(anything),
      );
      expect(ExtensionUtils.packageExists(file.identifier), false);
      await installLocal(_script);
      await expectLater(
        attempt(file, _script, allow: true),
        throwsA(isA<ExtensionAlreadyInstalled>()),
      );
      expect(reviews, 2);
    },
  );

  testWidgets(
    'send an imported JS from the picker, then review and install from the conversation',
    (tester) async {
      final chat = _Chat();
      await tester.runAsync(() => installLocal(_script));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    shareExtension(context, 'studio.orbita', community: chat),
                child: const Text('Share'),
              ),
            ),
          ),
        ),
      );
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(finder, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 350));
      }

      await tester.tap(find.text('Share'));
      await waitFor(find.text('Luna'));
      await tester.tap(find.text('Luna'));
      await waitFor(find.byKey(const ValueKey('send-extension-file')));
      expect(chat.script, isNull);
      await tester.tap(find.byKey(const ValueKey('send-extension-file')));
      await tester.pumpAndSettle();
      expect(chat.script, _script);
      expect(chat.message, startsWith(ExtensionAttachment.prefix));
      await tester.runAsync(reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Conversation(
              community: chat,
              target: _friend,
              es: false,
              openProfile: () {},
              draft: ChatDraft(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Órbita'), findsOneWidget);
      expect(chat.reads, 0);
      await tester.runAsync(() => tester.tap(find.text('Review and install')));
      await waitFor(find.text('Chat attachment'));
      expect(chat.reads, 1);
      expect(find.text('Chat attachment'), findsOneWidget);
      final install = find.byKey(const ValueKey('extension-install-manual'));
      expect(tester.widget<FilledButton>(install).onPressed, isNull);
      expect(ExtensionUtils.installedExtensions, isEmpty);
      await tester.ensureVisible(
        find.byKey(const ValueKey('extension-reviewed')),
      );
      await tester.tap(find.byKey(const ValueKey('extension-reviewed')));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(install);
      await waitFor(find.text('Installed'));
      expect(find.text('Installed'), findsOneWidget);
      expect(ExtensionUtils.runtimes['studio.orbita']?.isinit, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'editor script survives transfer and resolves a catalogue, HLS and MP4 in QuickJS',
    () async {
      final code = customSourceTemplate
          .replaceFirst(
            'return this.reader.latest(page);',
            'return [{title:"Órbita",url:sourceUrl+"orbit"}];',
          )
          .replaceFirst(
            'return this.reader.detail(url);',
            '''return {title:"Órbita",episodes:[{title:"S1",urls:[
        {name:"1",url:url+"/one.m3u8"},{name:"2",url:url+"/two.mp4"}
      ]}]};''',
          )
          .replaceFirst(
            'return this.reader.watch(url);',
            'return {type:url.endsWith(".mp4")?"mp4":"hls",url};',
          );
      const importer = UrlSourceImporter();
      final origin = await importer.prepare(
        'https://$_host/show/',
        name: 'Estudio',
        customCode: code,
      );
      await installLocal(origin.script);
      final shared = await ExtensionShare.fromInstalled(origin.package);
      expect(shared.attachedScript!.length, greaterThan(1000));
      expect(shared.message.length, lessThan(1000));
      await reset();
      final file = ExtensionAttachment.read(shared.message)!;
      await file.install(
        cancellation: DiscoverCancellation(),
        download: () async => base64Encode(utf8.encode(shared.attachedScript!)),
        review: (text) async => text == origin.script,
      );
      final service = ExtensionUtils.runtimes[file.identifier]!;
      expect(
        await ExtensionApproval.permits(service.extension, origin.script),
        isTrue,
      );
      final list = await service.latest(1);
      expect(list.single.title, 'Órbita');
      final episodes = (await service.detail(
        list.single.url,
      )).episodes!.single.urls;
      expect(episodes, hasLength(2));
      for (final episode in episodes) {
        final watch = await service.watch(episode.url) as ExtensionBangumiWatch;
        expect(
          watch.type,
          episode.name == '1'
              ? ExtensionWatchBangumiType.hls
              : ExtensionWatchBangumiType.mp4,
        );
        expect(
          watch.url,
          'https://$_host/show/orbit/' +
              (episode.name == '1' ? 'one.m3u8' : 'two.mp4'),
        );
      }
    },
    skip: native ? false : 'Requires Linux x64 QuickJS and Isar',
  );
}
