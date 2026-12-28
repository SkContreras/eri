import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_media_info.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/tempo.dart';
import 'package:media_kit/media_kit.dart';

Future<void> _wait(bool Function() condition, String reason) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 10)) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

PartySession _room(Player player) {
  final key = partyDigest('native-local-video');
  return PartySession(
    PartyPlayer(
      read: () {
        final state = player.state;
        if (state.duration <= Duration.zero) return null;
        return PartyFrame(
          key,
          state.position.inMilliseconds,
          state.duration.inMilliseconds,
          state.playing,
          state.rate,
        );
      },
      select: (_) => false,
      seek: (ms) => player.seek(Duration(milliseconds: ms)),
      pause: player.pause,
      play: player.play,
      rate: player.setRate,
    ),
  );
}

void registerNativePartyTest() {
  test(
    'Watch Party synchronizes two native local video players',
    () async {
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['ERI_TEST_LIBMPV'],
      );
      final players = <Player>[];
      final sessions = <PartySession>[];
      try {
        for (var i = 0; i < 2; i++) {
          // These two repository fixtures contain H.264 video and audio,
          // with separate encodes of the same timeline at 24 and 60 fps.
          final fps = i == 0 ? 24 : 60;
          final file = File(
            'docs/pruebas/cadencia-60fps/cadence-$fps.mp4',
          ).absolute;
          expect(await file.exists(), isTrue, reason: file.path);
          final player = Player(
            configuration: const PlayerConfiguration(
              vo: 'null',
              muted: true,
              protocolWhitelist: ['file', 'data'],
            ),
          );
          players.add(player);
          // A headless Player has no VideoController to enable decoding.
          final native = player.platform as NativePlayer;
          await native.setProperty('vid', 'auto');
          await native.setProperty('ao', 'null');
          await player.open(Media(file.uri.toString()), play: false);
          await _wait(
            () =>
                player.state.duration.inSeconds >= 18 &&
                EpisodeMediaInfo.frame(player.state.videoParams) != null,
            'libmpv did not load the local video',
          );
          expect(EpisodeMediaInfo.frame(player.state.videoParams)?.width, 960);
          sessions.add(_room(player));
        }
        final host = sessions.first, guest = sessions.last;
        final leader = players.first, follower = players.last;
        int delta() => (leader.state.position - follower.state.position)
            .inMilliseconds
            .abs();
        await host.host(address: InternetAddress.loopbackIPv4);
        await _wait(() => host.invitation != null, 'Failed to host');
        await guest.join(host.invitation!);
        await _wait(
          () => guest.phase == PartyPhase.synced,
          'Guest failed to join',
        );
        await leader.seek(const Duration(seconds: 8));
        await _wait(
          () => leader.state.position.inMilliseconds >= 7900,
          'Host seek',
        );
        host.changed();
        await _wait(() => delta() <= 120, 'Guest did not follow a paused seek');
        final seekError = delta();
        await leader.play();
        await _wait(() => leader.state.playing, 'Host play');
        host.changed();
        await _wait(
          () =>
              follower.state.position.inMilliseconds > 9100 &&
              leader.state.playing &&
              follower.state.playing &&
              delta() <= 450,
          'Videos did not advance together',
        );
        final playError = delta();
        await leader.pause();
        await _wait(() => !leader.state.playing, 'Host pause');
        host.changed();
        await _wait(
          () => !follower.state.playing && delta() <= 120,
          'Guest pause',
        );
        final pauseError = delta();
        await host.leave();
        await _wait(() => guest.phase == PartyPhase.ended, 'Room cleanup');
        // Check the speed on libmpv itself, not just the player state cache.
        final engine = follower.platform as NativePlayer;
        final original = follower.state.rate;
        Future<void>? applied;
        final tempo = PartyTempo((value) {
          applied = follower.setRate(value ?? original);
        });
        try {
          tempo.adjust(180, original);
          await applied!;
          final adjusted = double.parse(await engine.getProperty('speed'));
          expect(adjusted, closeTo(original * 1.04, .001));
        } finally {
          tempo.clear();
          await applied!;
        }
        final restored = double.parse(await engine.getProperty('speed'));
        expect(restored, closeTo(original, .001));
        // ignore: avoid_print
        print('ERI_PARTY_NATIVE tempo=ok restored=$restored');
        // ignore: avoid_print
        print(
          'ERI_PARTY_NATIVE players=2 seek_ms=$seekError playing_ms=$playError paused_ms=$pauseError',
        );
      } finally {
        for (final room in sessions.reversed) {
          await room.dispose();
        }
        for (final player in players.reversed) {
          await player.dispose();
        }
        await MediaKit.waitForPendingDisposals().timeout(
          const Duration(seconds: 20),
        );
      }
    },
    skip:
        !(Platform.isLinux || Platform.isWindows) ||
        Platform.environment['ERI_NATIVE_SHUTDOWN_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
