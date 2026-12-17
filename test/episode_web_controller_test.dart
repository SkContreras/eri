import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/pages/extension/extension_web_page.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/media/episode_web_session.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/watch/video/video_player_content.dart';

class _Settings extends Fake implements Box<dynamic> {
  final changes = StreamController<BoxEvent>.broadcast(sync: true);
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => defaultValue;
  @override
  Stream<BoxEvent> watch({dynamic key}) => changes.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late _Settings settings;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eri-test-');
    await JiruHubDirectory.ensureInitialized(documentsDirectory: temp, cacheDirectory: temp);
    JiruHubStorage.settings = settings = _Settings();
  });
  tearDownAll(() async {
    await settings.changes.close();
    await temp.delete(recursive: true);
  });
  testWidgets('catalog opens on demand, handles navigation, switches providers and revokes access', (tester) async {
    const package = 'animeyt.cc';
    final source = ExtensionService()..extension = Extension(
      package: package, webSite: 'https://animeyt.cc', name: 'AnimeYT',
      author: 'Test', version: '1', lang: 'es', license: 'MIT', type: ExtensionType.bangumi,
    );
    ExtensionUtils.runtimes[package] = source;
    const channel = EpisodeWebSession.channel;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async { calls.add(call); return true; });
    try {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) =>
        TextButton(onPressed: () => openExtensionWeb(context, package, query: 'One Piece'),
            child: const Text('Catalog'))))));
      expect(calls, isEmpty);
      await tester.tap(find.text('Catalog'));
      await tester.pump();
      await tester.pump();
      final opened = calls.singleWhere((c) => c.method == 'open').arguments as Map;
      final page = Uri.parse(opened['url'] as String);
      if (isStoreEdition) {
        // Never forward a title to a guessed search route on an external site.
        expect(page.toString(), 'https://animeyt.cc/');
      } else {
        expect(page.queryParameters['s'], 'One Piece');
      }
      expect(opened['mode'], 'temporary');
      expect(PlaybackIsolation.shared.episodeReserved, isTrue);
      Future<void> fire(String kind, String data) async {
        await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(
            MethodCall('event', {'id': opened['id'], 'kind': kind, 'data': data})), null);
        await tester.pump();
      }
      await fire('ready', '200');
      await fire('sample', '[]');
      await tester.pump(const Duration(seconds: 20));
      expect(calls.where((c) => c.method == 'sample'), hasLength(1));
      await fire('audio', '');
      expect(calls.where((c) => c.method == 'sample'), hasLength(2));
      expect(find.text('Playing'), findsNothing);
      await fire('navigation', '');
      await fire('ready', '403');
      expect(find.textContaining('HTTP 403'), findsOneWidget);
      await tester.tap(find.byTooltip('Reload'));
      expect(calls.last.method, 'reload');
      await fire('navigation', '');
      await fire('ready', '200');
      await fire('sample', '[7,3,1,3]');
      expect(find.text('Byse · Video error'), findsOneWidget);
      expect(find.text('Auto'), findsNothing);
      expect(find.textContaining('MEGA'), findsNothing);
      await tester.tap(find.text('Try Omega'));
      await tester.pump();
      expect((calls.singleWhere((c) => c.method == 'server').arguments as Map)['server'], 2);
      await fire('sample', '[7,4,2,3,160,90,10,5000,1,0]');
      expect(find.text('Playing'), findsNothing);
      await fire('sample', '[7,4,2,3,160,90,810,5000,1,0]');
      expect(find.text('Playing'), findsOneWidget);
      expect(find.text('160×90'), findsOneWidget);
      ExtensionUtils.runtimes.remove(package);
      ExtensionUtils.runtimeChanges.value++;
      await tester.pump();
      expect(calls.last.method, 'close');
      expect(find.text('Source no longer available.'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(PlaybackIsolation.shared.episodeReserved, isFalse);
      expect(calls.where((c) => c.method == 'close'), hasLength(1));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      ExtensionUtils.runtimes.remove(package);
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  testWidgets('web-only episode mounts without mpv, reports native bounds and closes with its lease', (tester) async {
    const title = 'Sameeri web fixture';
    final service = ExtensionService()..extension = Extension(
      package: 'site.example', webSite: 'https://site.example',
      author: 'Test', version: '1', lang: 'es', license: 'MIT', name: 'Source',
      type: ExtensionType.bangumi,
    );
    ExtensionUtils.runtimes['site.example'] = service;
    final isolation = PlaybackIsolation();
    late EpisodePlaybackLease lease;
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(EpisodeWebSession.channel, (call) async {
      calls.add(call);
      return true;
    });
    late VideoPlayerController controller;
    try {
      // The channel and subscriptions live on the real event loop. Use
      // Flutter's fake clock only for the widget frames.
      await tester.runAsync(() async {
        lease = isolation.reserveEpisode();
        controller = VideoPlayerController(
          title: title, detailUrl: '/anime', episodeGroupId: 0, playIndex: 0, anilistID: '',
          playbackLease: lease, runtime: service,
          playList: [ExtensionEpisode(name: 'Ep. 1', url: '/episode/1')],
          prepared: ExtensionBangumiWatch(type: ExtensionWatchBangumiType.browser,
              url: 'https://site.example/episode/1'),
        );
        Get.put<VideoPlayerController>(controller, tag: title);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: VideoPlayerConten(tag: title))));
      await tester.pump();
      await tester.pump();
      expect(controller.nativeReady.value, isFalse);
      expect(calls.map((e) => e.method), containsAllInOrder(['open', 'bounds']));
      expect(find.text('Ep. 1'), findsOneWidget);
      const channel = EpisodeWebSession.channel;
      final id = (calls.firstWhere((c) => c.method == 'open').arguments as Map)['id'];
      Future<void> fire(String kind, String data) async {
        await messenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(
            MethodCall('event', {'id': id, 'kind': kind, 'data': data})), null);
        await tester.pump();
      }
      await fire('ready', '200');
      await fire('sample', '[7,3,1,3]');
      expect(find.text('Trying Omega…'), findsOneWidget);
      await tester.tap(find.text('Auto'));
      await tester.pump(const Duration(seconds: 2));
      expect(calls.where((c) => c.method == 'server'), isEmpty);
      expect(find.text('Try Omega'), findsOneWidget);
      await tester.tap(find.text('Auto'));
      await tester.pump(const Duration(seconds: 1));
      expect((calls.singleWhere((c) => c.method == 'server').arguments as Map)['server'], 2);
      await fire('sample', '[7,3,2,3]');
      expect(find.textContaining('No more servers'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(lease.isActive, isTrue);
      expect(settings.changes.hasListener, isTrue);
      await tester.runAsync(() async {
        await controller.close().timeout(const Duration(seconds: 3));
        await lease.released.timeout(const Duration(seconds: 1));
      });
      expect(tester.takeException(), isNull);
      expect(settings.changes.hasListener, isFalse);
      expect(lease.isActive, isFalse);
      expect(calls.last.method, 'close');
      expect(controller.nativeReady.value, isFalse);
    } finally {
      Get.delete<VideoPlayerController>(tag: title);
      await tester.pump();
      isolation.dispose();
      messenger.setMockMethodCallHandler(EpisodeWebSession.channel, null);
      ExtensionUtils.runtimes.remove('site.example');
    }
  }, timeout: const Timeout(Duration(seconds: 30)));
}
