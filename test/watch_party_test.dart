import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/relay.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/playlist.dart';
import 'package:jiruhub/models/extension.dart';

final first = partyDigest('first');
final second = partyDigest('second');
final loopback = InternetAddress.loopbackIPv4;

class _Screen {
  String episode = first;
  int position = 0, duration = 1440000, seeks = 0, selections = 0;
  bool playing = false, ready = true;
  double rate = 1;
  Completer<void>? hold;
  PartyFrame? read() =>
      ready ? PartyFrame(episode, position, duration, playing, rate) : null;
  late final session = PartySession(
    PartyPlayer(
      read: read,
      select: (id) {
        if (id != second && id != first) return false;
        selections++;
        episode = id;
        ready = false;
        return true;
      },
      play: () async {
        playing = true;
      },
      pause: () async {
        playing = false;
      },
      rate: (r) async {
        rate = r;
      },
      seek: (p) async {
        seeks++;
        await hold?.future;
        position = p;
      },
    ),
  );
}

Future<void> until(bool Function() matches) async {
  final timer = Stopwatch()..start();
  while (!matches()) {
    if (timer.elapsed > const Duration(seconds: 6)) {
      fail('State did not settle');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<(_Screen, _Screen)> pair() async {
  final host = _Screen(), guest = _Screen();
  addTearDown(() async {
    await guest.session.dispose();
    await host.session.dispose();
  });
  await host.session.host(address: loopback);
  await until(() => host.session.invitation != null);
  await guest.session.join(host.session.invitation!);
  await until(
    () => guest.session.phase == PartyPhase.synced && host.session.people == 2,
  );
  return (host, guest);
}

void main() {
  test('only private IPv4 invitations or explicit WSS relays', () {
    final key = newPartyKey();
    expect(validKey(key), isTrue);
    final invite = PartyInvite(Uri.parse('ws://192.168.0.10:41055/party'), key);
    expect(PartyInvite.parse(invite.code)?.code, invite.code);
    expect(PartyInvite.parse(invite.message)?.code, invite.code);
    expect(PartyInvite.parse('Text ${invite.message}'), isNull);
    expect(PartyInvite.parse('${invite.message} extra'), isNull);
    expect(PartyInvite.parse('${invite.code} ${invite.code}'), isNull);
    expect(
      PartyInvite.parse('ERI1.$key.wss://watch.example.org/party')?.room,
      key,
    );
    for (final value in [
      '',
      'http://192.168.2.3:33/party',
      'ws://example.org:222/party',
      'ws://8.8.8.8:80/party',
      'ws://192.168.1.1:20/other',
      'wss://u@server.com/party',
      'wss://server.com/party?q=1',
      'wss://server.com/party#x',
    ]) {
      expect(PartyInvite.parse('ERI1.$key.$value'), isNull, reason: value);
    }
    expect(PartyInvite.parse('ERI1.short.ws://127.0.0.1:99/party'), isNull);
    expect(PartyInvite.parse('hello'), isNull);
    expect(readPartyMessage('x' * 520), isNull);
    expect(readPartyMessage('not json'), isNull);
  });

  test(
    'matches verified releases across sources and refuses ambiguous episode labels',
    () {
      final a = ExtensionEpisode(
        name: 'Episodio 4',
        url: 'https://private.invalid/video?x=1',
      );
      final b = ExtensionEpisode(name: 'Episodio 5', url: 'local-file-name');
      final l = PartyPlaylist(
        package: 'A',
        detail: '/one',
        group: 0,
        episodes: [a, b],
        canonical: {
          0: (releaseId: 42, number: 4),
          1: (releaseId: 42, number: 5),
        },
      );
      final r = PartyPlaylist(
        package: 'B',
        detail: '/another',
        group: 1,
        episodes: [b, a],
        canonical: {
          1: (releaseId: 42, number: 4),
          0: (releaseId: 42, number: 5),
        },
      );
      expect(r.resolve(l.at(0)!), 1);
      expect(r.resolve(l.at(1)!), 0);
      final repeated = PartyPlaylist(
        package: 'C',
        detail: '/three',
        group: 1,
        episodes: [a, a, b],
        canonical: {},
      );
      expect(repeated.at(0), isNull);
      expect(repeated.at(1), isNull);
      expect(repeated.at(2), isNotNull);
      expect(repeated.resolve(l.at(0)!), isNull);
      expect(repeated.at(-1), isNull);
      expect(repeated.at(3), isNull);
    },
  );

  test(
    'drift budget uses rate, ignores jitter and clamps target and malformed frames',
    () {
      final remote = PartyFrame(first, 4000, 15000, true, 1.5);
      expect(
        remote.correction(PartyFrame(first, 3710, 15000, true, 1), 100),
        isNull,
      );
      expect(
        remote.correction(PartyFrame(first, 2000, 15000, true, 1), 100),
        4150,
      );
      expect(remote.target(9000), 15000);
      final paused = PartyFrame(first, 8000, 15000, false, 1);
      expect(paused.target(3500), 8000);
      expect(
        paused.correction(PartyFrame(first, 7500, 15000, false, 1), 0),
        8000,
      );
      expect(remote.matches(PartyFrame(second, 4000, 15000, true, 1)), isFalse);
      expect(remote.matches(PartyFrame(first, 4000, 23000, true, 1)), isFalse);
      for (final bad in [
        {'r': 1000},
        {'r': double.nan},
        {'p': -5},
        {'p': 20000},
        {'e': 'a URL'},
        {'a': 1},
        {'d': 0},
      ]) {
        expect(PartyFrame.parse({...remote.toMap(), ...bad}), isNull);
      }
      expect(remote.toMap().keys, unorderedEquals(['e', 'p', 'd', 'a', 'r']));
    },
  );

  test(
    'two real sockets follow host play, seek, pause, rate and episode until leave',
    () async {
      final (host, guest) = await pair();
      expect(guest.session.following, isTrue);
      expect(guest.session.invitation, isNull);
      final elapsed = Stopwatch()..start();
      host
        ..position = 20000
        ..rate = 1.5
        ..playing = true;
      host.session.changed();
      await until(() => guest.playing);
      final firstUpdate = elapsed.elapsedMilliseconds;
      expect(guest.rate, 1.5);
      expect(guest.position, closeTo(20000, 350));
      for (var i = 0; i < 100; i++) {
        host.position = 50000 + i;
        host.session.changed();
      }
      host.playing = false;
      host.session.changed();
      await until(() => !guest.playing && guest.position == 50099);
      expect(guest.seeks, 2);
      host
        ..episode = second
        ..position = 4300;
      host.session.changed();
      await until(() => guest.selections == 1);
      expect(guest.playing, isFalse);
      guest.ready = true;
      guest.session.changed();
      await until(() => guest.position == 4300);
      expect(guest.episode, second);
      expect(guest.selections, 1);
      await guest.session.leave();
      await until(() => host.session.people == 1);
      expect(guest.session.following, isFalse);
      expect(guest.session.active, isFalse);
      // ignore: avoid_print
      print(
        'ERI_PARTY local_clients=2 first_update_ms=$firstUpdate burst_events=100 burst_seeks=1 episode_changes=1',
      );
    },
  );

  test(
    'resync corrects drift and follows host loading without starting early',
    () async {
      final (host, guest) = await pair();
      guest.position = 4200;
      guest.session.resync();
      await until(() => guest.position == 0);
      expect(guest.seeks, 1);
      host.playing = true;
      host.session.changed();
      await until(() => guest.playing);
      host.ready = false;
      host.session.changed();
      await until(() => guest.session.phase == PartyPhase.waiting);
      expect(guest.playing, isFalse);
      host.ready = true;
      host.position = 21000;
      host.session.changed();
      await until(() => guest.playing);
      expect(guest.position, closeTo(21000, 400));
      expect(guest.session.phase, PartyPhase.synced);
    },
  );

  test(
    'playing after a pause immediately switches to the short drift interval',
    () async {
      final (host, guest) = await pair();
      host.playing = true;
      host.session.changed();
      await until(() => guest.playing);
      guest.position = 30000;
      // No more notifications or manual resync. A paused probe would take 10s.
      await until(() => guest.position < 500);
      expect(guest.session.phase, PartyPhase.synced);
    },
  );

  test('ten guests fit and all receive the end of the room', () async {
    final (host, firstGuest) = await pair();
    final guests = List.generate(9, (_) => _Screen());
    final extra = _Screen();
    addTearDown(() async {
      await Future.wait([...guests, extra].map((g) => g.session.dispose()));
    });
    final code = host.session.invitation!;
    await Future.wait(guests.map((g) => g.session.join(code)));
    final all = [firstGuest, ...guests];
    await until(
      () => all.every(
        (g) => g.session.phase == PartyPhase.synced && g.session.people == 11,
      ),
    );
    await extra.session.join(code);
    await until(() => extra.session.phase == PartyPhase.full);
    expect(extra.session.active, isFalse);
    await host.session.leave();
    await until(() => all.every((g) => g.session.phase == PartyPhase.ended));
  });

  test(
    'no seek or autoplay when missing or incompatible, and a stale seek cannot resume after exit',
    () async {
      final (host, guest) = await pair();
      host
        ..playing = true
        ..episode = partyDigest('missing');
      host.session.changed();
      await until(() => guest.session.phase == PartyPhase.mismatch);
      expect(guest.playing, isFalse);
      expect(guest.seeks, 0);
      host
        ..episode = first
        ..duration = 1500000
        ..position = 94000;
      host.session.changed();
      await Future<void>.delayed(const Duration(milliseconds: 230));
      expect(guest.seeks, 0);
      expect(guest.playing, isFalse);
      guest.hold = Completer<void>();
      host.duration = guest.duration;
      host.session.changed();
      await until(() => guest.seeks == 1);
      await guest.session.leave();
      guest.hold!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(guest.playing, isFalse);
    },
  );

  test('room closure ends both clients and drops the invitation', () async {
    final (host, guest) = await pair();
    await host.session.leave();
    await until(() => guest.session.phase == PartyPhase.ended);
    expect(host.session.invitation, isNull);
    expect(guest.session.active, isFalse);
  });

  test(
    'relay isolates rooms, only host can publish and disconnection resyncs',
    () async {
      final relay = await PartyRelay.bind(loopback);
      final endpoint = Uri.parse('ws://127.0.0.1:${relay.port}/party');
      final key = newPartyKey();
      final invite = PartyInvite(endpoint, partyDigest(key));
      final guest = _Screen();
      final stranger = _Screen();
      addTearDown(() async {
        await stranger.session.dispose();
        await guest.session.dispose();
        await relay.close();
      });
      await stranger.session.join(PartyInvite(endpoint, newPartyKey()).code);
      await until(() => stranger.session.phase == PartyPhase.unavailable);
      Future<WebSocket> open(int pos) async {
        final host = await WebSocket.connect(endpoint.toString());
        host.listen((s) {
          final m = readPartyMessage(s);
          if (m?['t'] == 'sync') {
            host.add(
              jsonEncode({
                't': 'state',
                'id': m!['id'],
                'frame': PartyFrame(first, pos, 1440000, true, 1).toMap(),
              }),
            );
          }
        });
        host.add(jsonEncode({'t': 'host', 'key': key}));
        await until(() => relay.roomCount == 1);
        return host;
      }

      final original = await open(10000);
      await guest.session.join(invite.code);
      await until(() => guest.playing);
      final extra = await WebSocket.connect(endpoint.toString());
      extra.add(jsonEncode({'t': 'join', 'key': invite.room}));
      await until(() => guest.session.people == 3);
      extra.add(
        jsonEncode({
          't': 'state',
          'frame': PartyFrame(first, 44000, 1440000, false, 1).toMap(),
        }),
      );
      await until(() => guest.session.people == 2);
      expect(guest.playing, isTrue);
      expect(guest.position, closeTo(10000, 350));
      await extra.close();
      await original.close();
      await until(() => guest.session.phase == PartyPhase.reconnecting);
      expect(guest.playing, isFalse);
      final next = await open(86000);
      await until(() => guest.playing && guest.position >= 86000);
      await guest.session.leave();
      await next.close();
      await until(() => relay.roomCount == 0 && relay.clientCount == 0);
    },
  );
}
