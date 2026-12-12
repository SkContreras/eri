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
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => defaultValue;
  @override
  Stream<BoxEvent> watch({dynamic key}) => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eri-test-');
    await JiruHubDirectory.ensureInitialized(documentsDirectory: temp, cacheDirectory: temp);
    JiruHubStorage.settings = _Settings();
  });
  tearDownAll(() async { await temp.delete(recursive: true); });
  testWidgets('web-only episode mounts without mpv, reports native bounds and closes with its lease', (tester) async {
    const title = 'Sameeri web fixture';
    final service = ExtensionService()..extension = Extension(
      package: 'site.example', webSite: 'https://site.example',
      author: 'Test', version: '1', lang: 'es', license: 'MIT', name: 'Source',
      type: ExtensionType.bangumi,
    );
    ExtensionUtils.runtimes['site.example'] = service;
    final isolation = PlaybackIsolation();
    final lease = isolation.reserveEpisode();
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(EpisodeWebSession.channel, (call) async {
      calls.add(call);
      return true;
    });
    final controller = VideoPlayerController(
      title: title, detailUrl: '/anime', episodeGroupId: 0, playIndex: 0, anilistID: '',
      playbackLease: lease, runtime: service,
      playList: [ExtensionEpisode(name: 'Ep. 1', url: '/episode/1')],
      prepared: ExtensionBangumiWatch(type: ExtensionWatchBangumiType.browser,
          url: 'https://site.example/episode/1'),
    );
    try {
      Get.put<VideoPlayerController>(controller, tag: title);
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: VideoPlayerConten(tag: title))));
      await tester.pump();
      await tester.pump();
      expect(controller.nativeReady.value, isFalse);
      expect(calls.map((e) => e.method), containsAllInOrder(['open', 'bounds']));
      expect(find.text('Ep. 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      unawaited(controller.close());
      await tester.pump(const Duration(milliseconds: 50));
      expect(lease.isActive, isFalse);
      expect(calls.last.method, 'close');
      expect(controller.nativeReady.value, isFalse);
    } finally {
      Get.delete<VideoPlayerController>(tag: title);
      await tester.pump(const Duration(seconds: 4));
      isolation.dispose();
      messenger.setMockMethodCallHandler(EpisodeWebSession.channel, null);
      ExtensionUtils.runtimes.remove('site.example');
    }
  }, timeout: const Timeout(Duration(seconds: 30)));
}
