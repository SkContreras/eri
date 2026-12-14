import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/cloud.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';

Future<void> _wait(bool Function() ok) async {
  final timer = Stopwatch()..start();
  while (!ok()) {
    if (timer.elapsed.inSeconds >= 8) fail('Realtime condition timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test(
    'an older all-ready reply cannot release a guest who withdrew',
    () async {
      final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final connected = Completer<WebSocket>();
      local.transform(WebSocketTransformer()).listen((ws) {
        connected.complete(ws);
        ws.listen((data) {
          final packet = jsonDecode(data as String) as Map;
          if (packet['event'] != 'phx_join') return;
          ws.add(
            jsonEncode({
              'event': 'phx_reply',
              'topic': packet['topic'],
              'ref': packet['ref'],
              'payload': {'status': 'ok'},
            }),
          );
        });
      });
      final topic = 'b' * 64;
      final trip = {'id': newPartyKey(), 'box': 'x' * 60};
      PartyData reply(int n) => {
        'status': 'ok',
        'topic': topic,
        'n': 2,
        'age': 0,
        'trip': trip,
        'waiting': n,
      };
      final blocked = Completer<PartyData>();
      var calls = 0;
      final waiting = <int>[];
      final cloud = PartyCloud(
        host: true,
        token: newPartyKey(),
        invite: PartyInvite.internet(newPartyKey()),
        navigation: () => {'v': 2, 'trip': trip},
        read: () => null,
        receive: (event) {
          if (event['t'] == 'navigation') waiting.add(event['waiting'] as int);
        },
        lost: () => fail('lost local connection'),
        openSocket: () => WebSocket.connect('ws://127.0.0.1:${local.port}'),
        request: (body) async {
          calls++;
          if (calls == 2) return blocked.future;
          return reply(1);
        },
      );
      addTearDown(() async {
        if (!blocked.isCompleted) blocked.complete(reply(1));
        cloud.close(leave: false);
        if (connected.isCompleted) await (await connected.future).close();
        await local.close(force: true);
      });
      await cloud.start();
      await _wait(() => cloud.live);
      cloud.sync();
      await _wait(() => calls == 2);
      final peer = await connected.future;
      peer.add(
        jsonEncode({
          'event': 'broadcast',
          'topic': 'realtime:eri-live:$topic',
          'payload': {'event': 'seats', 'payload': <String, dynamic>{}},
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      blocked.complete(reply(0));
      await _wait(() => calls >= 3 && waiting.length >= 2);
      expect(waiting, [1, 1]);
    },
  );

  test(
    'a stale snapshot, transient HTTP failure and dropped socket keep one guest lease',
    () async {
      final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final peers = <WebSocket>[];
      final events = <PartyData>[];
      final tokens = <String>{};
      final topic = 'c' * 64;
      final raw = PartyFrame(
        partyDigest('test'),
        10000,
        600000,
        false,
        1,
      ).toMap();
      final reply = <String, dynamic>{
        'status': 'ok',
        'topic': topic,
        'n': 2,
        'age': 0,
        'frame': raw,
      };
      final gate = Completer<PartyData>();
      int requests = 0, lost = 0;
      bool interrupt = false;
      local.transform(WebSocketTransformer()).listen((ws) {
        peers.add(ws);
        ws.listen((data) {
          final packet = jsonDecode(data as String) as Map;
          ws.add(
            jsonEncode({
              'event': 'phx_reply',
              'topic': packet['topic'],
              'ref': packet['ref'],
              'payload': {'status': 'ok'},
            }),
          );
        });
      });
      final cloud = PartyCloud(
        host: false,
        token: newPartyKey(),
        invite: PartyInvite.internet(newPartyKey()),
        read: () => null,
        receive: events.add,
        lost: () {
          lost++;
        },
        openSocket: () => WebSocket.connect('ws://127.0.0.1:${local.port}'),
        request: (message) async {
          tokens.add(message['token'] as String);
          requests++;
          if (requests == 2) return gate.future;
          if (interrupt) {
            interrupt = false;
            throw const HttpException('temporary');
          }
          return reply;
        },
      );
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete(reply);
        cloud.close(leave: false);
        for (final ws in peers) {
          await ws.close();
        }
        await local.close(force: true);
      });
      void broadcast(String event, PartyData body) {
        peers.last.add(
          jsonEncode({
            'event': 'broadcast',
            'topic': 'realtime:eri-live:$topic',
            'payload': {'event': event, 'payload': body},
          }),
        );
      }

      await cloud.start();
      await _wait(() => cloud.live && requests == 2);
      broadcast('members', {'n': 3});
      broadcast('frame', {
        'frame': {...raw, 'p': 20000},
        'rtt': 60,
      });
      await _wait(() => events.any((e) => e['live'] == true));
      gate.complete(reply);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(events.lastWhere((e) => e['t'] == 'count')['n'], 3);
      expect(events.lastWhere((e) => e['t'] == 'state')['frame']['p'], 20000);
      cloud.sync(force: true);
      await _wait(
        () => events.lastWhere((e) => e['t'] == 'state')['frame']['p'] == 10000,
      );
      broadcast('frame', {
        'frame': {...raw, 'p': 21000},
        'rtt': 60,
      });
      await _wait(
        () => events.lastWhere((e) => e['t'] == 'state')['frame']['p'] == 21000,
      );
      broadcast('refresh', {});
      await _wait(
        () => events.lastWhere((e) => e['t'] == 'state')['frame']['p'] == 10000,
      );
      interrupt = true;
      cloud.sync();
      await _wait(() => cloud.recovering);
      expect(cloud.live, isTrue);
      await _wait(() => !cloud.recovering && requests >= 4);
      await peers.first.close();
      await _wait(() => !cloud.live);
      await _wait(() => peers.length == 2 && cloud.live);
      broadcast('frame', {
        'frame': {...raw, 'p': 34000},
      });
      await _wait(() => events.any((e) => e['frame']?['p'] == 34000));
      expect(lost, 0);
      expect(tokens.length, 1);
      cloud.close(leave: false);
      expect(cloud.live, isFalse);
    },
  );
}
