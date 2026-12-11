import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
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
  Future<void> dispose({bool synchronized = true}) => _streams.dispose();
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
        expect(native.writes, ['network-timeout', 'demuxer-lavf-o']);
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
}
