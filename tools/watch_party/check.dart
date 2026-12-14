import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';

// This probe uses the same transport as the player, without any media or
// personal information. Never log the invitation or owner key.
PartySession _client(int start) {
  final episode = partyDigest('eri-relay-check');
  var position = start;
  return PartySession(
    PartyPlayer(
      read: () => PartyFrame(episode, position, 60000, false, 1),
      select: (_) => false,
      seek: (ms) async {
        position = ms;
      },
      rate: (_) async {},
      play: () async {},
      pause: () async {},
    ),
  );
}

Future<void> _wait(PartySession client, bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    if (!client.active || elapsed.elapsed >= const Duration(seconds: 12)) {
      throw StateError('Unable to synchronize');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

Future<int> _guest(String code, String? ca) async {
  if (ca != null) SecurityContext.defaultContext.setTrustedCertificates(ca);
  final guest = _client(0);
  try {
    await guest.join(code).timeout(const Duration(seconds: 10));
    await _wait(guest, () => guest.phase == PartyPhase.synced);
    return guest.player.read()!.position;
  } finally {
    await guest.dispose();
  }
}

Future<int> _connectGuest(String code, String? ca) =>
    Isolate.run(() => _guest(code, ca));

Future<void> checkRelay(Uri endpoint, {String? ca}) async {
  if (ca != null) SecurityContext.defaultContext.setTrustedCertificates(ca);
  final host = _client(7300);
  try {
    await host.host(relay: endpoint).timeout(const Duration(seconds: 10));
    await _wait(host, () => host.invitation != null);
    final result = await _connectGuest(host.invitation!, ca);
    if (result != 7300) throw StateError('Unexpected position');
    stdout.writeln(
      'OK · ${endpoint.scheme.toUpperCase()} · 2 clientes · $result ms',
    );
  } finally {
    await host.dispose();
  }
}
