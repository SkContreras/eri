import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:media_kit/media_kit.dart';

// Separate uncompressed video files. No codec tools, sound device, video output,
// third-party stream or player mock is needed on the native Linux job.
Future<File> _video(Directory directory, int id) async {
  final out = BytesBuilder(copy: false)
    ..add('YUV4MPEG2 W64 H48 F24:1 Ip A1:1 C420jpeg\n'.codeUnits);
  for (var n = 0; n < 24 * 24; n++) {
    final frame = Uint8List(64 * 48 * 3 ~/ 2);
    frame.fillRange(0, 64 * 48, 25 + (n + id) % 190);
    frame.fillRange(64 * 48, frame.length, 128);
    out
      ..add('FRAME\n'.codeUnits)
      ..add(frame);
  }
  return File('${directory.path}/local-$id.y4m').writeAsBytes(out.takeBytes());
}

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
      final dir = await Directory.systemTemp.createTemp('eri-party-');
      final players = <Player>[];
      final sessions = <PartySession>[];
      try {
        for (var i = 0; i < 2; i++) {
          final file = await _video(dir, i);
          final player = Player(
            configuration: const PlayerConfiguration(
              vo: 'null',
              muted: true,
              protocolWhitelist: ['file', 'data'],
            ),
          );
          players.add(player);
          await (player.platform as NativePlayer).setProperty('ao', 'null');
          await player.open(Media(file.uri.toString()), play: false);
          await _wait(
            () => player.state.duration.inSeconds >= 23,
            'libmpv did not load the local video',
          );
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
        await dir.delete(recursive: true);
      }
    },
    skip:
        !Platform.isLinux ||
        Platform.environment['ERI_NATIVE_SHUTDOWN_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
