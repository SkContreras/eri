import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/discord/desktop_ipc.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/discord/discord_playback.dart';

/// Exercise the actual Dart client against an isolated, local Discord peer.
/// The socket override prevents contact with any installed desktop client.
void main() {
  for (final folder in ['app/com.discordapp.Discord', 'snap.discord']) {
    test('uses $folder only for the selected Discord socket', () async {
      final dir = await Directory.systemTemp.createTemp('eri_ipc_');
      final root = dir.path;
      await Directory('$root/$folder').create(recursive: true);
      InternetAddress unix(String path) =>
          InternetAddress(path, type: InternetAddressType.unix);
      final name = '$root/discord-ipc-2';
      final packaged = await ServerSocket.bind(
        unix('$root/$folder/discord-ipc-2'),
        0,
      );
      final events = <String>[];
      final subscription = packaged.listen((client) {
        events.add('packaged');
        client.destroy();
      });
      try {
        Future<void> request(String path) async {
          final client = await withDiscordSockets(
            root,
            () => Socket.connect(unix(path), 0),
          );
          await client.drain<void>().timeout(const Duration(seconds: 2));
          client.destroy();
        }

        await expectLater(
          request('$root/discord-ipc-12'),
          throwsA(isA<SocketException>()),
        );
        await expectLater(
          request('$root/other'),
          throwsA(isA<SocketException>()),
        );
        await request(name);
        final native = await ServerSocket.bind(unix(name), 0);
        final listener = native.listen((client) {
          events.add('native');
          client.destroy();
        });
        try {
          await request(name);
          expect(events, ['packaged', 'native']);
        } finally {
          await listener.cancel();
          await native.close();
        }
      } finally {
        await subscription.cancel();
        await packaged.close();
        await dir.delete(recursive: true);
      }
    }, skip: !Platform.isLinux);
  }
  test(
    'IPC handshake, Watching payload and removal over a real Unix socket',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri_discord_');
      final address = InternetAddress(
        '${dir.path}/fixture',
        type: InternetAddressType.unix,
      );
      final server = await ServerSocket.bind(address, 0);
      final outer = Zone.current;
      final commands = <Map<String, dynamic>>[];
      final published = Completer<void>(), cleared = Completer<void>();
      Socket? peer;
      final listener = server.listen((client) {
        peer = client;
        final bytes = <int>[];
        client.listen((chunk) {
          bytes.addAll(chunk);
          while (bytes.length >= 8) {
            final header = ByteData.sublistView(
              Uint8List.fromList(bytes.sublist(0, 8)),
            );
            final length = header.getUint32(4, Endian.little);
            if (bytes.length < 8 + length) return;
            final body =
                jsonDecode(utf8.decode(bytes.sublist(8, 8 + length)))
                    as Map<String, dynamic>;
            bytes.removeRange(0, 8 + length);
            commands.add(body);
            if (header.getUint32(0, Endian.little) == 0) {
              final ready = utf8.encode(
                jsonEncode({
                  'cmd': 'DISPATCH',
                  'evt': 'READY',
                  'data': {
                    'user': {'id': '1', 'username': 'fixture'},
                  },
                }),
              );
              final response = ByteData(8)
                ..setUint32(0, 1, Endian.little)
                ..setUint32(4, ready.length, Endian.little);
              client.add([...response.buffer.asUint8List(), ...ready]);
            } else if (body['cmd'] == 'SET_ACTIVITY') {
              if (body['args']['activity'] == null) {
                if (!cleared.isCompleted) cleared.complete();
              } else if (!published.isCompleted) {
                published.complete();
              }
            }
          }
        }, onDone: client.destroy);
      });
      const options = DiscordOptions(
        enabled: true,
        applicationId: '123456789012345678',
      );
      final sender = DiscordSender(
        options,
        const DiscordEpisode(
          title: 'Río',
          season: 2,
          episode: '5',
          animeId: 154587,
          episodeNumber: 5,
        ),
        es: true,
      );
      try {
        await IOOverrides.runZoned(
          () async {
            sender.update(
              PresenceTime(
                playing: true,
                seconds: 100,
                duration: 1440,
                speed: 1,
                now: 12000,
              ),
            );
            await published.future.timeout(const Duration(seconds: 8));
            await sender.close();
            await cleared.future.timeout(const Duration(seconds: 3));
          },
          socketConnect:
              (host, port, {sourceAddress, int sourcePort = 0, timeout}) =>
                  outer.run(() => Socket.connect(address, 0)),
        );
        expect(commands.first, {'v': 1, 'client_id': options.applicationId});
        final updates = commands
            .where((c) => c['cmd'] == 'SET_ACTIVITY')
            .toList();
        expect(updates, hasLength(2));
        expect(updates.first['args']['pid'], pid);
        expect(updates.first['args']['activity'], {
          'type': 3,
          'details': 'Río',
          'state': 'T2 · Ep. 5 · Reproduciendo',
          'timestamps': {'start': 11900, 'end': 13340},
          'buttons': [
            {
              'label': 'Ver anime',
              'url':
                  'https://eri-watch-party.vercel.app/anime/154587?q=R%C3%ADo&abrir=1',
            },
            {
              'label': 'Ver episodio',
              'url':
                  'https://eri-watch-party.vercel.app/anime/154587/5?q=R%C3%ADo&abrir=1',
            },
          ],
        });
        expect(updates.last['args']['activity'], isNull);
      } finally {
        await sender.close();
        peer?.destroy();
        await listener.cancel();
        await server.close();
        await dir.delete(recursive: true);
      }
    },
    skip: !Platform.isLinux,
  );
}
