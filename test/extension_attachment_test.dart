import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dio/dio.dart' show DioException;
import 'package:flutter/material.dart';
import 'package:jiruhub/data/services/imported_extension.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/services/profiles/devices.dart';
import 'package:jiruhub/services/watch_party/protocol.dart' show newPartyKey;
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:media_kit/media_kit.dart';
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
  Completer<void>? pending;
  bool followup = false;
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
      if (followup)
        {
          'id': 48,
          'text': 'Hello',
          'mine': false,
          'at': '2026-12-18T01:02:05Z',
        },
    ],
  };
  @override
  Future<void> acknowledge(String target, List<int> ids) async {}
  @override
  Future<String> readExtension(String target, int id) async {
    expect(target, _friend['code']);
    expect(id, 47);
    reads++;
    await pending?.future;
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

  test(
    'imported scripts use a separate public transport and public media',
    () async {
      final network = ImportedExtension();
      addTearDown(network.close);
      for (final target in [
        'file:///video.mp4',
        'http://localhost/clip',
        'http://192.168.1.10/clip',
        'https://user@studio.example.org/clip',
      ]) {
        expect(ImportedExtension.web(target), isFalse);
        expect(
          () => ImportedExtension.validatePlayback(
            ExtensionBangumiWatch(
              type: ExtensionWatchBangumiType.mp4,
              url: target,
            ),
          ),
          throwsA(isA<SourcePageException>()),
        );
      }
      await expectLater(
        network.client.get<String>('http://127.0.0.1/'),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'cause',
            isA<SourcePageException>(),
          ),
        ),
      );
      await expectLater(
        ExtensionAttachment.describe(_script.split('export default').first),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'choosing a friend sends a snapshot and Install takes one click',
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
      expect(find.text('Review code'), findsOneWidget);
      await tester.ensureVisible(find.text('Install'));
      chat.pending = Completer<void>();
      await tester.runAsync(() => tester.tap(find.text('Install')));
      await tester.pump();
      expect(find.text('Checking…'), findsOneWidget);
      chat.followup = true;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.text('Hello'), findsOneWidget);
      expect(find.text('Checking…'), findsOneWidget);
      await tester.runAsync(() async => chat.pending!.complete());
      await waitFor(find.text('Installed'));
      expect(chat.reads, 1);
      expect(find.text('Installed'), findsOneWidget);
      expect(ExtensionUtils.runtimes['studio.orbita']?.isinit, isFalse);
      expect(ExtensionUtils.runtimes['studio.orbita']?.publicOnly, isTrue);
      await tester.runAsync(() async {
        await ExtensionUtils.setEnabled('studio.orbita', false);
        await ExtensionUtils.setEnabled('studio.orbita', true);
      });
      expect(ExtensionUtils.runtimes['studio.orbita']?.publicOnly, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a different file with the same ID cannot claim to be installed',
    (tester) async {
      final incoming = await tester.runAsync(() async {
        await installLocal(_script);
        return ExtensionAttachment.describe('$_script\n// changed');
      });
      final chat = _Chat()..message = incoming!.message;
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
      expect(find.textContaining('different copy'), findsOneWidget);
      expect(find.text('Installed'), findsNothing);
      expect(find.text('Install'), findsNothing);
      expect(chat.reads, 0);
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
      expect(service.publicOnly, isTrue);
      final list = await service.latest(1);
      expect(list.single.title, 'Órbita');
      final episodes = (await service.detail(
        list.single.url,
      )).episodes!.single.urls;
      expect(episodes, hasLength(2));
      for (final episode in episodes) {
        final watch = await service.watch(episode.url) as ExtensionBangumiWatch;
        expect(watch.headers, isNot(contains('Cookie')));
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
  if (Platform.environment['ERI_LIVE_EXTENSION_TEST'] == '1') {
    test(
      'live private chat to installed QuickJS catalogue and native player',
      () async {
        expect(native, isTrue, reason: 'Requires Linux x64, Isar and QuickJS');
        const hls =
            'https://test-streams.mux.dev/x36xhzz/url_2/193039199_mp4_h264_aac_ld_7.m3u8';
        const mp4 =
            'https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4';
        final script = _script.replaceFirst('\n}\n', '''
        async detail(url) {
          return {title:"Órbita",episodes:[
            {title:"S1",urls:[{name:"1",url:"$hls"}]},
            {title:"S2",urls:[{name:"2",url:"$mp4"}]}
          ]};
        }
        async watch(url) {return {type:url.endsWith(".mp4")?"mp4":"hls",url};}
      }
      ''');
        await installLocal(script);
        final share = await ExtensionShare.fromInstalled('studio.orbita');
        await reset();
        await HttpOverrides.runWithHttpOverrides(
          () => _roundTrip(share),
          _LiveHttp(),
        );
        final service = ExtensionUtils.runtimes['studio.orbita']!;
        expect(service.publicOnly, isTrue);
        final list = await service.latest(1);
        final seasons = (await service.detail(list.single.url)).episodes!;
        expect(seasons, hasLength(2));
        MediaKit.ensureInitialized(
          libmpv: Platform.environment['ERI_TEST_LIBMPV'],
        );
        final player = Player(
          configuration: const PlayerConfiguration(vo: 'null'),
        );
        try {
          final backend = player.platform as NativePlayer;
          await backend.setProperty('vid', 'auto');
          await backend.setProperty('ao', 'null');
          for (final season in seasons) {
            final result =
                await service.watch(season.urls.single.url)
                    as ExtensionBangumiWatch;
            expect(result.headers, isNot(contains('Cookie')));
            expect(
              await startEpisodeStream(
                player,
                result.url,
                result.headers!,
                active: () => true,
                timeout: const Duration(seconds: 20),
              ),
              isTrue,
            );
            final start = player.state.position;
            await Future<void>.delayed(const Duration(milliseconds: 1200));
            expect(player.state.position, greaterThan(start));
            expect(player.state.width, greaterThan(0));
            stdout.writeln(
              '${result.type.name} ${player.state.width}x${player.state.height} ${player.state.position}',
            );
          }
        } finally {
          await player.dispose();
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}

// Opt in explicitly to real networking. Only two temporary test accounts
// created here talk to each other, and only the fixed test script is sent.
class _LiveHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = HttpClient.findProxyFromEnvironment;
}

Future<void> _roundTrip(ExtensionShare share) async {
  final a = ManagedVault(ManagedVault.random()),
      b = ManagedVault(ManagedVault.random());
  final x = await ProfileKey.parse(ProfileKey.generate()),
      y = await ProfileKey.parse(ProfileKey.generate());
  final created = <ProfileKey, ManagedVault>{};
  try {
    for (final entry in {x: a, y: b}.entries) {
      await entry.value.exchange(
        'create',
        entry.key.access,
        0,
        await entry.key.seal({'test': true}, 1),
      );
      created[entry.key] = entry.value;
    }
    Future<Json> first(String action, Json args) =>
        a.send(x.access, action, {'v': 2, ...args});
    Future<Json> second(String action, Json args) =>
        b.send(y.access, action, {'v': 2, ...args});
    final sender = (await first('enable', {
      'name': 'Test A',
      'color': 1,
    }))['code'];
    final receiver = (await second('enable', {
      'name': 'Test B',
      'color': 2,
    }))['code'];
    await first('request', {'target': receiver});
    await second('accept', {'target': sender});
    final sent = await first('share_extension', {
      'target': receiver,
      'clientId': newPartyKey(),
      'message': share.message,
      'file': base64Encode(utf8.encode(share.attachedScript!)),
    });
    final thread = await second('chat', {'target': sender});
    final message = (thread['messages'] as List).cast<Json>().single;
    expect(message['id'], sent['id']);
    expect(message['text'], share.message);
    await ExtensionAttachment.read(message['text'] as String)!.install(
      cancellation: DiscoverCancellation(),
      download: () async =>
          (await second('get_extension', {
                'target': sender,
                'id': message['id'],
              }))['file']
              as String,
      review: (script) async => script == share.attachedScript,
    );
  } on SyncFailure catch (e) {
    throw StateError('Service: ${e.reason}');
  } finally {
    await Future.wait(
      created.entries.map((entry) async {
        for (var i = 0; i < 3; i++) {
          try {
            await entry.value.exchange('erase', entry.key.access, 1);
            return;
          } on SyncFailure catch (e) {
            if (e.reason == 'missing') return;
            if (i == 2) rethrow;
          }
        }
      }),
    );
    stdout.writeln('Removed ${created.length} temporary libraries');
  }
}
