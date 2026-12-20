import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/services/watch_party/room_lobby.dart';
import 'package:jiruhub/services/watch_party/session.dart';

import 'lobby_fixture.dart';

Future<void> until(bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    if (elapsed.elapsed > const Duration(seconds: 4)) {
      fail('Waiting for lobby event');
    }
    await Future<void>.delayed(const Duration(milliseconds: 4));
  }
}

void main() {
  late LobbyHub transport;
  late RoomLobby host;
  late String code;
  late bool visible;
  setUp(() {
    transport = LobbyHub();
    code = PartyInvite.internet(newPartyKey()).code;
    visible = true;
    host = RoomLobby(
      invitation: () => visible ? code : null,
      changed: () {},
      connect: transport.connect,
    );
  });
  tearDown(() => host.close());

  Future<RoomLink> publish(RoomVisibility mode) async {
    host.select(mode);
    await until(() => host.link != null);
    return host.link!;
  }

  RoomVisitor visitor(RoomLink link, {void Function()? onWaiting}) =>
      RoomVisitor(
        link,
        connect: transport.connect,
        retry: const Duration(milliseconds: 70),
        firstReply: const Duration(seconds: 2),
        onWaiting: onWaiting,
      );

  test(
    'public admission survives a lost response and no invitation appears on the wire',
    () async {
      expect(host.mode, RoomVisibility.hidden);
      expect(transport.sockets, isEmpty);
      final link = await publish(RoomVisibility.public);
      expect(link.url, isNot(contains(code)));
      transport.drop = true;
      final result = await visitor(link).enter();
      expect(result.status, Admission.accepted);
      expect(result.invite, code);
      expect(
        transport.wire.where((s) => s == 'ask').length,
        greaterThanOrEqualTo(2),
      );
      expect(transport.wire.join(), isNot(contains(code.substring(5))));
      expect(host.pending, isEmpty);
      expect(transport.sockets, hasLength(1));
      host.select(RoomVisibility.hidden);
      expect(host.link, isNull);
      expect(transport.sockets, isEmpty);
    },
  );

  test(
    'only the approved client gets the invitation, repeated requests stay distinct',
    () async {
      final link = await publish(RoomVisibility.request);
      var acknowledgements = 0;
      final alice = visitor(link, onWaiting: () => acknowledgements++);
      final bob = visitor(link, onWaiting: () => acknowledgements++);
      final a = alice.enter('Visitante azul');
      final b = bob.enter('Visitante rosa');
      await until(() => acknowledgements == 2);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(host.pending, hasLength(2));
      expect(acknowledgements, 2);
      final request = host.pending.firstWhere(
        (r) => r.name == 'Visitante rosa',
      );
      host.respond(request, allow: false);
      host.respond(request, allow: true);
      expect((await b).status, Admission.declined);
      expect((await b).invite, isNull);
      expect(host.pending.single.name, 'Visitante azul');
      host.respond(host.pending.single, allow: true);
      expect((await a).invite, code);
      expect(transport.wire.join(), isNot(contains('Visitante')));
      expect(transport.wire.join(), isNot(contains(code.substring(5))));
      expect(host.pending, isEmpty);
    },
  );

  test(
    'request cancellation, expired links, disconnection and retry fail closed',
    () async {
      final old = await publish(RoomVisibility.request);
      final client = visitor(old);
      final outcome = client.enter('Invitado');
      await until(() => host.pending.isNotEmpty);
      client.cancel();
      expect((await outcome).status, Admission.cancelled);
      await until(() => host.pending.isEmpty && transport.sockets.length == 1);
      final client2 = visitor(old);
      final next = client2.enter('Invitado');
      await until(() => host.pending.isNotEmpty);
      final row = host.pending.single;
      visible = false;
      host.refresh();
      expect(host.pending, isEmpty);
      expect(host.link, isNull);
      host.respond(row, allow: true);
      client2.cancel();
      expect((await next).invite, isNull);
      visible = true;
      host.refresh();
      await until(() => host.link != null && transport.sockets.length == 1);
      final fresh = host.link!;
      expect(fresh.code, isNot(equals(old.code)));
      transport.sockets.single.lost();
      expect(host.failed, isTrue);
      expect(host.link, isNull);
      expect(transport.sockets, isEmpty);
      final third = await publish(RoomVisibility.request);
      expect(third.code, isNot(fresh.code));
      final noHost = RoomVisitor(
        old,
        connect: transport.connect,
        firstReply: const Duration(milliseconds: 200),
      );
      expect((await noHost.enter('Demo')).status, Admission.unavailable);
      expect(host.pending, isEmpty);
    },
  );

  test(
    'changing the mode invalidates previous public handles and expires pending names',
    () async {
      host.close();
      host = RoomLobby(
        invitation: () => code,
        changed: () {},
        connect: transport.connect,
        requestTimeout: const Duration(milliseconds: 150),
      );
      final public = await publish(RoomVisibility.public);
      final request = await publish(RoomVisibility.request);
      expect(public.key, isNot(request.key));
      final result = await visitor(request).enter('Ejemplo');
      expect(result.status, Admission.expired);
      expect(result.invite, isNull);
      expect(host.pending, isEmpty);
      expect((await visitor(request).enter('  ')).status, Admission.cancelled);
      expect(
        (await visitor(request).enter('https://example.org')).status,
        Admission.cancelled,
      );
      expect(transport.sockets, hasLength(1));
    },
  );

  test(
    'a withdrawn link ends an acknowledged request before the approval deadline',
    () async {
      final link = await publish(RoomVisibility.request);
      final received = Completer<void>();
      final client = RoomVisitor(
        link,
        connect: transport.connect,
        onWaiting: received.complete,
        firstReply: const Duration(milliseconds: 800),
        timeout: const Duration(seconds: 6),
        retry: const Duration(milliseconds: 200),
      );
      final outcome = client.enter('Visitante');
      await received.future.timeout(const Duration(seconds: 2));
      host.select(RoomVisibility.hidden);
      final result = await outcome.timeout(const Duration(seconds: 3));
      expect(result.status, Admission.unavailable);
      expect(result.invite, isNull);
      expect(host.pending, isEmpty);
      expect(transport.sockets, isEmpty);
    },
  );

  test(
    'late connection after the host revokes access is closed immediately',
    () async {
      final join = Completer<void>();
      host.close();
      host = RoomLobby(
        invitation: () => code,
        changed: () {},
        connect: (link, receive, lost) async {
          final client = await transport.connect(link, receive, lost);
          await join.future;
          return client;
        },
      );
      host.select(RoomVisibility.public);
      await until(() => transport.sockets.isNotEmpty);
      host.close();
      join.complete();
      await until(() => transport.sockets.isEmpty);
      expect(host.link, isNull);
    },
  );

  test(
    'session only advertises while connected and playing, never after leaving or as a guest',
    () async {
      var count = 1;
      late void Function() refresh;
      final room = PartySession(
        PartyPlayer(
          read: () => PartyFrame(partyDigest('fixture'), 100, 1000, true, 1),
          select: (_) => true,
          seek: (_) async {},
          play: () async {},
          pause: () async {},
          rate: (_) async {},
        ),
        cloudRequest: (body) async => body['action'] == 'leave'
            ? {'status': 'end'}
            : {
                'status': 'ok',
                'n': count,
                'frame': body['frame'],
                'topic': 'a' * 64,
                'age': 10,
              },
        cloudListen: (_, callback) async {
          refresh = callback;
        },
        lobbyConnect: transport.connect,
      );
      addTearDown(room.dispose);
      await room.hostOnline();
      await until(() => room.invitation != null && room.people == 1);
      room.lobby.select(RoomVisibility.public);
      expect(transport.sockets, isEmpty);
      final publisher = Object();
      room.discordPlayback(publisher, true);
      await until(() => room.discordActivity != null);
      expect(room.discordActivity!.people, 1);
      final initial = room.discordActivity!.link.code;
      room.discordPlayback(Object(), false);
      expect(room.discordActivity, isNotNull);
      count = 11;
      refresh();
      await until(() => room.people == 11);
      expect(room.discordActivity, isNull);
      count = 3;
      refresh();
      await until(() => room.discordActivity != null);
      expect(room.discordActivity!.link.code, isNot(initial));
      room.discordPlayback(publisher, false);
      expect(transport.sockets, isEmpty);
      await room.leave();
      expect(room.lobby.mode, RoomVisibility.hidden);
      await room.join(code);
      room.discordPlayback(publisher, true);
      room.lobby.select(RoomVisibility.public);
      expect(room.following, isTrue);
      expect(room.discordActivity, isNull);
      expect(transport.sockets, isEmpty);
    },
  );
}
