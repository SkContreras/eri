// Test-side host for verify_directory.mjs. Uses disposable grants on stdin
// and only synthetic, unregistered admission codes. No local profile or IPC.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:jiruhub/services/watch_party/guild_directory.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/services/watch_party/room_lobby.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1 || args.single != '--fixture') {
    throw StateError('Use verify_directory.mjs --online');
  }
  final stream = StreamIterator(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
  Future<String> next() async {
    if (!await stream.moveNext().timeout(const Duration(seconds: 40))) {
      throw StateError('Missing input');
    }
    return stream.current;
  }

  final guild = GuildBinding.read(await next());
  if (guild == null) throw StateError('Invalid test server');
  final hosts = <RoomLobby>[];
  final private = <String>[];
  final changes = StreamController<void>.broadcast();
  try {
    for (final mode in [RoomVisibility.public, RoomVisibility.request]) {
      final id = hosts.length;
      final code = PartyInvite.internet(newPartyKey()).code;
      private.add(code);
      late final RoomLobby host;
      host = RoomLobby(
        invitation: () => code,
        changed: () => changes.add(null),
        directory: () => (
          server: guild,
          current: () => host.link == null
              ? null
              : (
                  link: host.link!,
                  title: 'Prueba ${id + 1} · 流れ星',
                  episode: id + 3,
                  people: id + 1,
                ),
        ),
      );
      hosts.add(host);
      host.select(mode);
      await changes.stream
          .firstWhere(
            (_) => host.directoryStatus == GuildStatus.listed || host.failed,
          )
          .timeout(const Duration(seconds: 15));
      if (host.failed) throw StateError('Host not connected');
    }
    stdout.writeln('ready');
    for (final i in [0, 1]) {
      final link = RoomLink.parse(await next());
      if (link == null || link.code != hosts[i].link?.code) {
        throw StateError('Wrong room');
      }
      final visit = RoomVisitor(link).enter('Invitado');
      if (link.approval) {
        await changes.stream
            .firstWhere((_) => hosts[i].pending.isNotEmpty)
            .timeout(const Duration(seconds: 10));
        hosts[i].respond(hosts[i].pending.single, allow: true);
      }
      final result = await visit;
      if (result.status != Admission.accepted || result.invite != private[i]) {
        throw StateError('Admission failed');
      }
      hosts[i].select(RoomVisibility.hidden);
      stdout.writeln('hidden');
    }
    if (await next() != 'close') throw StateError('Expected close');
  } finally {
    for (final host in hosts) {
      host.close();
    }
    await changes.close();
    await stream.cancel();
  }
}
