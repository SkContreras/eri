import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:media_kit/media_kit.dart';

class _Settings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      key == SettingKey.episodeRenderMode ? 'hardware' : defaultValue;

  @override
  Stream<BoxEvent> watch({dynamic key}) => const Stream.empty();
}

class _PlayerStreams extends PlatformPlayer {
  _PlayerStreams() : super(configuration: const PlayerConfiguration());
}

/// Models media_kit's NativePlayer.setProperty initialization barrier. The
/// decoder is selected by VideoController before that barrier is released.
class _NativePlayer extends Fake implements NativePlayer {
  final _streams = _PlayerStreams();
  final videoReady = Completer<void>();
  final setupStarted = Completer<void>();
  final disposeStarted = Completer<void>();
  Completer<void>? disposing;
  int disposals = 0;
  final properties = <String, String>{};
  final writes = <String>[];

  @override
  PlayerState get state => _streams.state;

  @override
  PlayerStream get stream => _streams.stream;

  @override
  Future<void> setProperty(String name, String value,
      {bool waitForInitialization = true}) async {
    if (!setupStarted.isCompleted) setupStarted.complete();
    if (waitForInitialization) await videoReady.future;
    properties[name] = value;
    writes.add(name);
  }

  @override
  Future<void> pause({bool synchronized = true}) async {}

  @override
  Future<void> stop(
      {bool open = false, bool notify = true, bool synchronized = true}) async {}

  @override
  Future<void> dispose({bool synchronized = true}) async {
    disposals++;
    if (!disposeStarted.isCompleted) disposeStarted.complete();
    await disposing?.future;
    await _streams.dispose();
  }
}

class _Controller extends VideoPlayerController {
  _Controller(Player player, EpisodePlaybackLease lease)
      : super(
          title: 'Initialization regression',
          playList: const [],
          detailUrl: '',
          playIndex: 0,
          episodeGroupId: 0,
          runtime: ExtensionService(),
          anilistID: '',
          playbackLease: lease,
          player: player,
        );

  final playbackStarted = Completer<void>();

  @override
  Future<void> play() async => playbackStarted.complete();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => JiruHubStorage.settings = _Settings());

  test('native setup waits for video initialization and preserves its decoder',
      () async {
    // Native defaults, Linux copy-back, and explicit software selections must
    // all survive the controller's subsequent network configuration.
    for (final hwdec in ['auto', 'auto-copy', 'no']) {
      final native = _NativePlayer();
      final isolation = PlaybackIsolation();
      final lease = isolation.reserveEpisode();
      final controller = _Controller(Player(platformPlayer: native), lease);
      try {
        controller.onInit();
        await native.setupStarted.future;
        expect(native.writes, isEmpty);
        expect(controller.playbackStarted.isCompleted, isFalse);

        native.properties['hwdec'] = hwdec;
        native.videoReady.complete();
        await controller.playbackStarted.future;

        expect(native.properties['hwdec'], hwdec,
            reason: 'onInit must preserve VideoController decoder selection');
        expect(native.properties['sub-ass'], 'yes');
        expect(native.writes, ['network-timeout', 'demuxer-lavf-o', 'sub-ass',
          ...episodeBufferPolicy(SourceMode.auto).keys]);
        expect(native.properties['cache-on-disk'], 'no');
        expect(native.properties['demuxer-max-bytes'], '33554432');
        expect(native.properties['network-timeout'], '5');
        expect(native.properties['demuxer-lavf-o'],
            'reconnect=0,reconnect_delay_max=0');
      } finally {
        if (!native.videoReady.isCompleted) native.videoReady.complete();
        controller.onClose();
        await lease.released;
        isolation.dispose();
      }
    }
  });

  test('closing detaches playback workers before native disposal finishes', () async {
    final native = _NativePlayer()..disposing = Completer<void>();
    final isolation = PlaybackIsolation();
    final lease = isolation.reserveEpisode();
    final controller = _Controller(Player(platformPlayer: native), lease);
    controller.onInit();
    native.videoReady.complete();
    await controller.playbackStarted.future;
    final close = controller.close();
    try {
      await native.disposeStarted.future;
      // A stale sidebar event must not call play() a second time or mutate
      // the sidebar after ownership was transferred to the shutdown path.
      controller.isOpenSidebar.value = true;
      controller.showSidebar.value = true;
      controller.showSidebar.value = false;
      await Future<void>.delayed(Duration.zero);
      expect(controller.isOpenSidebar.value, isTrue);
      expect(native.disposals, 1);
    } finally {
      native.disposing!.complete();
      await close;
      controller.onClose();
      isolation.dispose();
    }
  });

  test('shutdown waits for episode disposal and cancels a pending setup',
      () async {
    final native = _NativePlayer()..disposing = Completer<void>();
    final isolation = PlaybackIsolation();
    final lease = isolation.reserveEpisode();
    final controller = _Controller(Player(platformPlayer: native), lease);
    controller.onInit();
    await native.setupStarted.future;

    var exited = false;
    final exit = isolation.shutdown.shutdown();
    unawaited(exit.then((_) => exited = true));
    await native.disposeStarted.future;
    // Navigation can dispose the controller while app cleanup already owns it.
    controller.onClose();
    expect(identical(controller.close(), controller.close()), isTrue);
    native.videoReady.complete();
    await Future<void>.delayed(Duration.zero);
    expect(controller.playbackStarted.isCompleted, isFalse);
    expect(exited, isFalse);
    expect(lease.isActive, isTrue);
    expect(native.disposals, 1);

    native.disposing!.complete();
    await exit;
    expect(lease.isActive, isFalse);
    expect(native.disposals, 1);
    isolation.dispose();
  });

  test('HLS prefetch reuses a matching manifest and discards superseded results', () async {
    final native = _NativePlayer();
    final isolation = PlaybackIsolation();
    final lease = isolation.reserveEpisode();
    final controller = _Controller(Player(platformPlayer: native), lease);
    controller.onInit();
    native.videoReady.complete();
    await controller.playbackStarted.future;
    try {
      Future<HlsSourceManifest?> load(String episode) {
        final url = Uri.parse('https://example.invalid/$episode/master.m3u8');
        controller.watchData = ExtensionBangumiWatch(
          type: ExtensionWatchBangumiType.hls, url: url.toString(),
        );
        controller.preparedManifest = HlsSourceManifest.parse('''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
high.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360
low.m3u8
''', url);
        return controller.getQuality();
      }
      final first = load('one');
      final second = load('two');
      expect(await first, isNull);
      final manifest = await second;
      expect(manifest?.variants, hasLength(2));
      expect(controller.qualityMap.keys, contains('Auto (HLS)'));
      expect(controller.qualityMap.values.every((v) => v.contains('/two/')), isTrue);
      expect(controller.selectedQuality, manifest?.master.toString());
      final stale = load('three');
      controller.watchData = ExtensionBangumiWatch(
        type: ExtensionWatchBangumiType.mp4, url: 'https://example.invalid/file.mp4',
      );
      expect(await controller.getQuality(), isNull);
      expect(await stale, isNull);
      expect(controller.qualityMap, isEmpty);
      expect(controller.selectedQuality, isNull);
    } finally {
      controller.onClose();
      await lease.released;
      isolation.dispose();
    }
  });
}
