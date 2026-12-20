// Opt-in smoke test. Only --room creates a real room with synthetic players.
// Run from the repository with dart run tools/watch_party/verify_discord.dart --online.
import 'dart:async';
import 'dart:io';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/services/watch_party/room_lobby.dart';

Future<void> main(List<String> args) async {
  if (!args.contains('--online') ||
      args.any((a) => !['--online', '--room'].contains(a))) {
    throw ArgumentError(
      'Use --online for the lobby, add --room for a real test room',
    );
  }
  final code = PartyInvite.internet(newPartyKey()).code;
  final changes = StreamController<void>.broadcast();
  final host = RoomLobby(
    invitation: () => code,
    changed: () => changes.add(null),
  );
  try {
    for (final mode in [RoomVisibility.public, RoomVisibility.request]) {
      host.select(mode);
      await changes.stream
          .firstWhere((_) => host.link != null || host.failed)
          .timeout(const Duration(seconds: 18));
      if (host.link == null) {
        throw StateError('Could not subscribe to the isolated lobby');
      }
      final visitor = RoomVisitor(host.link!);
      final result = visitor.enter('Prueba');
      if (mode == RoomVisibility.request) {
        await changes.stream
            .firstWhere((_) => host.pending.isNotEmpty)
            .timeout(const Duration(seconds: 15));
        host.respond(host.pending.single, allow: true);
      }
      final reply = await result;
      if (reply.status != Admission.accepted || reply.invite != code) {
        throw StateError(
          'No valid reply for ${mode.name} (${reply.status.name})',
        );
      }
      stdout.writeln(
        'PASS · ${mode.name} · encrypted hand-off via separate clients',
      );
      if (mode == RoomVisibility.request) {
        final next = RoomVisitor(host.link!).enter('Segundo');
        await changes.stream
            .firstWhere((_) => host.pending.isNotEmpty)
            .timeout(const Duration(seconds: 15));
        host.respond(host.pending.single, allow: false);
        final denied = await next;
        if (denied.status != Admission.declined || denied.invite != null) {
          throw StateError('Denial failed');
        }
        stdout.writeln('PASS · refusal received without an invitation');
      }
    }
  } finally {
    host.close();
    await changes.close();
  }
  if (args.contains('--room')) await _verifyRoom();
}

class _TestPlayer {
  int position = 0;
  late final session = PartySession(
    PartyPlayer(
      read: () =>
          PartyFrame(partyDigest('test-video'), position, 1440000, false, 1),
      select: (_) => true,
      seek: (value) async {
        position = value;
      },
      play: () async {},
      pause: () async {},
      rate: (_) async {},
    ),
  );
}

// Create one temporary room between simulated players. Keep its invitation in
// memory, never in a log or a Discord profile. Close it even if the test fails.
Future<void> _verifyRoom() async {
  final a = _TestPlayer()..position = 5300;
  final b = _TestPlayer();
  final host = a.session, guest = b.session;
  Future<void> wait(bool Function() ready, String reason) async {
    final elapsed = Stopwatch()..start();
    while (!ready()) {
      if (elapsed.elapsed.inSeconds >= 20) throw StateError(reason);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  try {
    await host.hostOnline();
    await wait(() => host.invitation != null, 'Host offline');
    host.discordPlayback(Object(), true);
    host.lobby.select(RoomVisibility.request);
    await wait(() => host.discordActivity != null, 'Lobby offline');
    final link = RoomLink.parse(host.discordActivity!.link.url)!;
    if (!link.approval || link.url.contains(host.invitation!)) {
      throw StateError('Unexpected activity link');
    }
    final result = RoomVisitor(link).enter('Prueba');
    await wait(() => host.lobby.pending.length == 1, 'Missing request');
    host.lobby.respond(host.lobby.pending.single, allow: true);
    final approved = await result;
    if (approved.status != Admission.accepted ||
        approved.invite != host.invitation) {
      throw StateError('Approval failed');
    }
    await guest.join(approved.invite!);
    await wait(
      () => a.position == b.position && host.discordActivity?.people == 2,
      'Room sync',
    );
    host.lobby.select(RoomVisibility.hidden);
    if (host.discordActivity != null || host.lobby.link != null) {
      throw StateError('Room is still visible');
    }
    a.position = 23000;
    host.changed();
    await wait(() => b.position == 23000, 'Admitted participant lost sync');
    await host.leave();
    await wait(() => guest.phase == PartyPhase.ended, 'Guest did not leave');
    stdout.writeln('PASS · online room · approval, sync, hiding, seek and end');
  } finally {
    await guest.dispose();
    await host.dispose();
  }
}
