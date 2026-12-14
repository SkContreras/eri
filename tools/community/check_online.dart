import 'dart:io';
import 'package:jiruhub/services/profiles/devices.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';

/// Opt-in. Generates synthetic accounts and a transient room. No user data.
Future<void> main() async {
  final x = await ProfileKey.parse(ProfileKey.generate()),
      y = await ProfileKey.parse(ProfileKey.generate());
  final a = ManagedVault(ManagedVault.random()),
      b = ManagedVault(ManagedVault.random()),
      c = ManagedVault(ManagedVault.random());
  final host = newPartyKey(), guest = newPartyKey(), room = partyDigest(host);
  final created = <ProfileKey, ManagedVault>{};
  Future<Json> party(String action, String key, String name) =>
      postProfile('party', {
        'action': action,
        'room': room,
        'token': key,
        'badge': [name, 2],
      });
  Future<void> denied(String reason, Future<dynamic> Function() run) async {
    try {
      await run();
    } on SyncFailure catch (e) {
      if (e.reason == reason) return;
      rethrow;
    }
    throw StateError('unexpected acceptance');
  }

  bool open = false;
  try {
    for (final e in {x: a, y: c}.entries) {
      final payload = await e.key.seal({'test': 'demo'}, 1);
      await e.value.exchange('create', e.key.access, 0, payload);
      created[e.key] = e.value;
    }
    final invite = await ManagedVault.parse(await a.pair(x));
    await b.enroll(invite.key, invite.ticket);
    await denied('expired', () => c.enroll(invite.key, invite.ticket));
    final data = await b.exchange('read', x.access, 0);
    if ((await invite.key.open(data.sealed!, 1))['test'] != 'demo')
      throw StateError('restore');
    final devices = (await a.send(x.access, 'devices'))['devices'] as List;
    if (devices.length != 2) throw StateError('devices');
    await a.send(x.access, 'revoke', {'id': devices.last['id']});
    await denied('revoked', () => b.exchange('read', x.access, 0));
    stdout.writeln('device link, single use, decryption and revocation passed');
    final ca = (await a.send(x.access, 'enable', {
      'name': 'Test A',
      'color': 1,
    }))['code'];
    final cb = (await c.send(y.access, 'enable', {
      'name': 'Test B',
      'color': 4,
    }))['code'];
    await a.send(x.access, 'request', {'target': cb});
    await denied(
      'not_friends',
      () => a.send(x.access, 'invite', {'target': cb, 'room': room}),
    );
    await c.send(y.access, 'accept', {'target': ca});
    final before = await a.send(x.access, 'list');
    if (before['contacts'][0]['online'] != null) throw StateError('private');
    await c.send(y.access, 'visible', {'show': true});
    await party('host', host, 'Host');
    open = true;
    final join = await party('join', guest, 'Guest');
    if (join['badges'][0][0] != 'Host' || join['badges'][1][0] != 'Guest')
      throw StateError('badges');
    final sent = await a.send(x.access, 'invite', {'target': cb, 'room': room});
    if (sent['contacts'][0]['online'] != true) throw StateError('online');
    final received = await c.send(y.access, 'list');
    if (received['contacts'][0]['room'] != room) throw StateError('invitation');
    await c.send(y.access, 'remove', {'target': ca});
    if (((await a.send(x.access, 'list'))['contacts'] as List).isNotEmpty)
      throw StateError('remove');
    stdout.writeln(
      'private requests, presence, aliases, room invitation and removal passed',
    );
  } on SyncFailure catch (e) {
    throw StateError('Service: ${e.reason}');
  } finally {
    if (open)
      await denied(
        'end',
        () => party('leave', host, 'Host'),
      ).catchError((Object _) {});
    for (final e in created.entries) {
      for (var i = 0; i < 3; i++) {
        try {
          await e.value.exchange('erase', e.key.access, 1);
          break;
        } on SyncFailure catch (err) {
          if (err.reason == 'missing') break;
          if (i == 2) rethrow;
        }
      }
    }
    stdout.writeln('test libraries erased');
  }
}
