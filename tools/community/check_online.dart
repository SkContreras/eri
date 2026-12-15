import 'dart:io';
import 'dart:convert';
import 'package:jiruhub/services/profiles/devices.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';

/// Opt-in. Generates synthetic accounts and a transient room. No user data.
Future<void> main() => checkCommunity(postProfile);

Future<void> checkCommunity(Future<Json> Function(String, Json) post) async {
  Future<Json> hub(Json body) => post('hub', body);
  final x = await ProfileKey.parse(ProfileKey.generate()),
      y = await ProfileKey.parse(ProfileKey.generate());
  final a = ManagedVault(ManagedVault.random(), call: hub),
      b = ManagedVault(ManagedVault.random(), call: hub),
      c = ManagedVault(ManagedVault.random(), call: hub);
  final host = newPartyKey(), guest = newPartyKey(), room = partyDigest(host);
  final created = <ProfileKey, ManagedVault>{};
  Future<Json> party(
    String action,
    String key,
    String name, [
    Json args = const {},
  ]) => post('party', {
    'v': 2,
    ...args,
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
      'v': 2,
      'name': 'Test A',
      'color': 1,
    }))['code'];
    final cb = (await c.send(y.access, 'enable', {
      'v': 2,
      'name': 'Test B',
      'color': 4,
    }))['code'];
    Future<Json> sa(String cmd, [Json args = const {}]) =>
        a.send(x.access, cmd, {'v': 2, ...args});
    Future<Json> sb(String cmd, [Json args = const {}]) =>
        c.send(y.access, cmd, {'v': 2, ...args});
    final alias = 'eri_${x.id.substring(0, 14)}';
    final samples = Platform.environment['ERI_TEST_SCREENSHOTS'];
    final png = <String, String>{};
    if (samples != null) {
      for (final slot in ['avatar', 'cover']) {
        final data = await File('$samples/eri-test-$slot.png').readAsBytes();
        png[slot] = 'png:${base64Encode(data)}';
      }
    }
    final revision = (await sa('list'))['revision'];
    if (revision is! int)
      throw StateError('Update hub and apply community_consistency');
    final edit = <String, dynamic>{
      'revision': revision,
      'name': 'Test A',
      'alias': alias,
      'bio': 'Testing',
      'discoverable': false,
      'favorites': ['Caminandes'],
      'avatar': 'a3',
      'cover': 'c2',
      ...png,
    };
    final updated = await sa('edit', edit);
    if (updated['revision'] != revision + 1)
      throw StateError('profile revision');
    await denied('conflict', () => sa('edit', edit));
    // Exercise the public surface without publishing test content.
    final feed = await sa('discuss', {'topic': 'feed'});
    if (feed['entries'] is! List || (await sa('rankings'))['trending'] is! List)
      throw StateError('forum');

    if (updated['alias'] != alias || updated['code'] != ca)
      throw StateError('alias');
    final card = await sb('profile', {'target': '@$alias'});
    if (card['profile']['code'] != ca) throw StateError('profile');
    if (png.isNotEmpty) {
      for (final slot in png.keys) {
        final result = await sb('picture', {
          'target': ca,
          'slot': slot,
          'version': card['profile'][slot],
        });
        if ('png:${result["png"]}' != png[slot]) throw StateError('picture');
      }
      stdout.writeln('normalised avatar and cover PNG round trips passed');
    }
    await denied(
      'not_friends',
      () => sa('send', {
        'clientId': newPartyKey(),
        'target': cb,
        'message': 'test',
      }),
    );
    await sa('request', {'target': cb});
    await denied(
      'not_friends',
      () => sa('invite', {'target': cb, 'room': room}),
    );
    await sb('accept', {'target': ca});
    await denied('changed', () => sa('remove', {'target': cb, 'kind': 'sent'}));
    final message = {
      'clientId': newPartyKey(),
      'target': cb,
      'message': 'test',
    };
    await sa('send', message);
    await sa('send', message);
    if ((await sb('list'))['contacts'][0]['unread'] != 1)
      throw StateError('unread');
    final thread = await sb('chat', {'target': ca});
    if (thread['messages'][0]['text'] != 'test') throw StateError('chat');
    await sb('seen', {
      'target': ca,
      'ids': [thread['messages'][0]['id']],
    });
    if ((await sb('list'))['contacts'][0]['unread'] != 0)
      throw StateError('read');
    stdout.writeln(
      'social alias, lookup, friendship-only chat and read receipts passed',
    );
    final before = await sa('list');
    if (before['contacts'][0]['online'] != null) throw StateError('private');
    await sb('visible', {'show': true});
    await party('host', host, 'Host');
    open = true;
    final join = await party('join', guest, 'Guest');
    if (join['badges'][0][0] != 'Host' || join['badges'][1][0] != 'Guest')
      throw StateError('badges');
    final sent = await sa('invite', {'target': cb, 'room': room});
    if (sent['contacts'][0]['online'] != true) throw StateError('online');
    final received = await sb('list');
    if (received['contacts'][0]['room'] != room) throw StateError('invitation');
    await denied(
      'changed',
      () => sb('dismiss', {'target': ca, 'room': newPartyKey()}),
    );
    if ((await sb('list'))['contacts'][0]['room'] != room)
      throw StateError('stale invitation');
    await sb('dismiss', {'target': ca, 'room': room});
    if ((await sb('list'))['contacts'][0]['room'] != null)
      throw StateError('dismiss');
    final trip = newPartyKey();
    final navigation = await party('sync', host, 'Host', {
      'trip': {'id': trip, 'box': newPartyKey() + newPartyKey()},
    });
    if (navigation['waiting'] != 1)
      throw StateError('Update party and apply party_readiness');
    for (final state in ['ready', 'pending', 'ready']) {
      final result = await party('sync', guest, 'Guest', {state: trip});
      if (result['waiting'] != (state == 'ready' ? 0 : 1))
        throw StateError('readiness');
    }
    await sb('remove', {'target': ca, 'kind': 'friend'});
    if (((await sa('list'))['contacts'] as List).isNotEmpty)
      throw StateError('remove');
    stdout.writeln(
      'private requests, presence, aliases, room invitation and removal passed',
    );
  } on SyncFailure catch (e) {
    throw StateError('Service: ${e.reason}');
  } finally {
    var cleanupFailed = false;
    if (open) {
      try {
        await denied('end', () => party('leave', host, 'Host'));
      } catch (_) {
        cleanupFailed = true;
      }
    }
    for (final e in created.entries) {
      for (var i = 0; i < 3; i++) {
        try {
          await e.value.exchange('erase', e.key.access, 1);
          break;
        } on SyncFailure catch (err) {
          if (err.reason == 'missing') break;
          if (i == 2) cleanupFailed = true;
        }
      }
    }
    if (cleanupFailed) {
      throw StateError(
        'Could not verify cleanup of the test room or libraries',
      );
    }
    if (created.isNotEmpty) stdout.writeln('test libraries erased');
  }
}
