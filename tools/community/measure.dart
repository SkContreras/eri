import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ffi';
import 'package:dart_discord_presence/dart_discord_presence.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/discord/discord_playback.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';

/// Linux only. flutter test --no-pub --reporter expanded tools/community/measure.dart
/// Captures only encoded sizes. No video, outside services or real contacts.
class _Discord extends Fake implements DiscordRPC {
  int messages = 0;
  @override
  bool isConnected = false;
  @override
  Future<void> initialize(String applicationId) async {
    isConnected = true;
  }

  @override
  Stream<DiscordDisconnectedEvent> get onDisconnected => const Stream.empty();
  @override
  Future<void> setPresence(DiscordPresence presence) async {
    messages++;
  }

  @override
  Future<void> clearPresence() async {}
  @override
  Future<void> dispose() async {
    isConnected = false;
  }
}

class _Clock {
  final watch = Stopwatch();
  int offset = 3000;
  final episode = partyDigest('test');
  int get position => offset + watch.elapsedMilliseconds;
  late final session = PartySession(
    PartyPlayer(
      read: () => PartyFrame(episode, position, 120000, watch.isRunning, 1),
      select: (_) => false,
      play: () async => watch.start(),
      pause: () async => watch.stop(),
      seek: (p) async {
        offset = p;
        watch.reset();
      },
      rate: (_) async {},
    ),
  );
}

void main() {
  test(
    'Linux desktop service costs',
    () async {
      final cpu = DynamicLibrary.process()
          .lookupFunction<Int64 Function(), int Function()>('clock');
      final key = await ProfileKey.parse(ProfileKey.generate());
      final rows = <String, dynamic>{
        for (var i = 0; i < 100; i++)
          'episode-$i': [
            i,
            [i, 1200, false, null, null],
          ],
      };
      final local = InternetAddress.loopbackIPv4;
      Future<void> sample(bool full, int pass) async {
        final app = _Clock(), guest = _Clock(), rpc = _Discord();
        final sender = DiscordSender(
          const DiscordOptions(enabled: true),
          const DiscordEpisode(title: 'Test', episode: '1'),
          es: true,
          create: () => rpc,
        );
        final started = Stopwatch()..start();
        int bytes = 0, encrypted = 0;
        Future<void> wait(bool Function() ready) async {
          while (!ready()) {
            if (started.elapsed.inSeconds > 10) throw StateError('Timeout');
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        }

        final server = await HttpServer.bind(local, 0);
        try {
          await app.session.host(address: local);
          await wait(() => app.session.invitation != null);
          final invitation = PartyInvite.parse(app.session.invitation!)!;
          server.transform(WebSocketTransformer()).listen((ws) async {
            final upstream = await WebSocket.connect(
              invitation.endpoint.toString(),
            );
            void copy(WebSocket from, WebSocket to) {
              from.listen((dynamic data) {
                bytes += utf8.encode(data as String).length;
                if (to.readyState == WebSocket.open) to.add(data);
              }, onDone: () => to.close().ignore());
            }

            copy(ws, upstream);
            copy(upstream, ws);
          });
          if (full) guest.session.badge = const PartyBadge('Demo', 1);
          await guest.session.join(
            PartyInvite(
              Uri.parse('ws://127.0.0.1:${server.port}/party'),
              invitation.room,
            ).code,
          );
          await wait(() => guest.session.phase == PartyPhase.synced);
          app.watch.start();
          app.session.changed();
          final timer = Stopwatch()..start();
          final startCpu = cpu(), rss = ProcessInfo.currentRss;
          int peak = rss;
          final frames = Timer.periodic(const Duration(milliseconds: 17), (_) {
            if (full)
              sender.update(
                PresenceTime(
                  playing: true,
                  seconds: app.position ~/ 1000,
                  duration: 120,
                  speed: 1,
                  now: DateTime.now().millisecondsSinceEpoch ~/ 1000,
                ),
              );
            peak = ProcessInfo.currentRss > peak
                ? ProcessInfo.currentRss
                : peak;
          });
          try {
            if (full) {
              final value = await key.seal(rows, 1);
              encrypted = value.length;
              expect((await key.open(value, 1)).length, 100);
            }
            await Future<void>.delayed(
              Duration(
                milliseconds: (6000 - timer.elapsedMilliseconds).clamp(0, 6000),
              ),
            );
          } finally {
            frames.cancel();
          }
          final endCpu = cpu();
          stdout.writeln(
            'SERVICE_SAMPLE ${jsonEncode({'pass': pass, 'full': full, 'ms': timer.elapsedMilliseconds, 'cpu_percent': 100 * (endCpu - startCpu) / timer.elapsedMicroseconds, 'rss_mib': rss / 1048576, 'peak_mib': peak / 1048576, 'guest_bytes': bytes, 'payload_bytes': encrypted, 'discord_updates': rpc.messages})}',
          );
        } finally {
          await sender.close();
          await guest.session.dispose();
          await app.session.dispose();
          await server.close(force: true);
        }
      }

      await sample(true, 0);
      for (var i = 1; i <= 3; i++) {
        await sample(i.isEven, i);
        await sample(i.isOdd, i);
      }
    },
    skip: !Platform.isLinux,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
