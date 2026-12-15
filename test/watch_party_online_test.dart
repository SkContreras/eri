import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/cloud.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/tempo.dart';

class _Device {
  _Device(_Server server) {
    session = PartySession(
      PartyPlayer(
        read: () => PartyFrame(episode, position, 360000, playing, 1),
        select: (id) {
          episode = id;
          return true;
        },
        play: () async {
          playing = true;
        },
        pause: () async {
          playing = false;
        },
        seek: (ms) async {
          position = ms;
        },
        rate: (_) async {},
      ),
      cloudRequest: server.request,
      cloudListen: (topic, callback) async {
        expect(topic, 'realtime:eri-live:${server.signal}');
        server.alerts.add(callback);
      },
    );
  }
  late final PartySession session;
  bool playing = false;
  int position = 0;
  String episode = partyDigest('A');
}

class _Server {
  final signal = 'a' * 64;
  final alerts = <void Function()>[];
  final requests = <PartyData>[];
  final members = <String>{};
  String? owner;
  PartyData? frame;
  bool ended = false;
  String? refusal;
  bool offline = false;
  void notify() {
    for (final alert in alerts) {
      alert();
    }
  }

  Future<PartyData> request(PartyData body) async {
    requests.add(body);
    if (offline) throw StateError('temporarily unavailable');
    if (refusal != null) return {'status': refusal};
    if (ended) return {'status': 'end'};
    final token = body['token'] as String;
    final action = body['action'];
    if (action == 'host') owner = token;
    if (owner == null || body['room'] != partyDigest(owner!)) {
      return {'status': 'missing'};
    }
    if (action == 'leave') {
      if (owner == token) ended = true;
      members.remove(token);
      notify();
      return {'status': 'end'};
    }
    members.add(token);
    if (owner == token) {
      frame = body['frame'] as PartyData?;
    } else {
      expect(body.containsKey('frame'), isFalse);
    }
    if (action == 'state' || action == 'join') notify();
    return {
      'status': 'ok',
      'n': members.length,
      'frame': frame,
      'topic': signal,
      'age': 100,
    };
  }
}

Future<void> waitFor(bool Function() ready) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed.inSeconds >= 5) fail('Watch Party timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test(
    'a paused seek waits for the decoder clock, coalesces and cancels on leave',
    () async {
      final server = _Server(), host = _Device(server)..position = 84000;
      final guest = _Device(server);
      addTearDown(guest.session.dispose);
      addTearDown(host.session.dispose);
      await host.session.hostOnline();
      await guest.session.join(host.session.invitation!);
      await waitFor(() => guest.position == 84000 && host.session.people == 2);
      server.requests.clear();
      host.session.hostSeeked(40000);
      host.session.hostSeeked(5000);
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(server.requests.where((r) => r['action'] == 'state'), isEmpty);
      host.position = 5000;
      await waitFor(() => guest.position == 5000);
      expect(guest.playing, isFalse);
      expect(
        server.requests.where((r) => r['action'] == 'state'),
        hasLength(1),
      );
      host.session.hostSeeked(22000);
      await host.session.leave();
      // The guest still needs one sync to receive the end of the room.
      await waitFor(() => guest.session.phase == PartyPhase.ended);
      expect(
        server.requests.where((r) => r['action'] == 'state'),
        hasLength(1),
      );
      final count = server.requests.length;
      host.position = 22000;
      await Future<void>.delayed(const Duration(milliseconds: 230));
      expect(server.requests.length, count);
    },
  );

  test('small startup drift never triggers a costly seek', () {
    final paused = PartyFrame(partyDigest('x'), 5000, 10000, false, 1);
    final active = PartyFrame(paused.episode, 5000, 10000, true, 1);
    expect(active.correction(paused, 230), isNull);
    expect(active.correction(paused, 450), isNull);
    expect(active.correction(paused, 451), 5451);
    expect(active.correction(active, 90), isNull);
    expect(active.correction(paused, 90), isNull);
  });
  test('temporary speed is bounded, restores, and cancels on a large jump', () {
    fakeAsync((time) {
      final values = <double?>[];
      final tempo = PartyTempo(values.add);
      tempo.adjust(35, 1);
      expect(values, isEmpty);
      tempo.adjust(120, 1);
      expect(values.single, closeTo(1.04, .001));
      time.elapse(const Duration(seconds: 2));
      tempo.adjust(115, 1);
      time.elapse(const Duration(seconds: 1));
      expect(values.last, isNull);
      expect(tempo.base, isNull);
      tempo.adjust(-200, 1.25);
      expect(values.last, closeTo(1.2, .001));
      tempo.adjust(560, 1.25);
      expect(values.last, isNull);
      tempo.adjust(200, 3);
      expect(values.last, isNull);
      tempo.adjust(250, 1);
      expect(values.last, closeTo(1.05, .001));
      tempo.adjust(-60, 1);
      expect(values.last, isNull);
      tempo.adjust(-300, 1);
      expect(values.last, closeTo(.95, .001));
      time.elapse(const Duration(milliseconds: 6500));
      expect(values.last, isNull);
      expect(time.nonPeriodicTimerCount, 0);
    });
  });
  test(
    '30 slider changes keep the final snapshot, renewals are bounded and dispose cancels timers',
    () {
      fakeAsync((time) {
        int pos = 0;
        final writes = <PartyData>[];
        final cloud = PartyCloud(
          invite: PartyInvite.internet(newPartyKey()),
          token: newPartyKey(),
          host: true,
          read: () => PartyFrame(partyDigest('a'), pos, 120000, false, 1),
          receive: (_) {},
          lost: () => fail('unexpected disconnect'),
          request: (body) async {
            writes.add(body);
            return {'status': 'ok', 'n': 2, 'topic': 'a' * 64};
          },
          listen: (_, __) async {},
        );
        cloud.start();
        time.flushMicrotasks();
        writes.clear();
        time.elapse(const Duration(seconds: 301));
        expect(writes.length, 10);
        writes.clear();
        for (int i = 0; i < 30; i++) {
          pos = 1000 * i;
          cloud.publish();
          time.elapse(const Duration(milliseconds: 120));
        }
        time.elapse(const Duration(seconds: 2));
        expect(writes.length, 6);
        expect((writes.last['frame'] as Map)['p'], 29000);
        cloud.publish();
        cloud.close(leave: false);
        time.flushMicrotasks();
        expect(time.nonPeriodicTimerCount + time.periodicTimerCount, 0);
      });
    },
  );
  test(
    'host retries once on user action, preserves the room and never recreates a missing lease',
    () async {
      final server = _Server(), host = _Device(server);
      addTearDown(host.session.dispose);
      await host.session.hostOnline();
      final before = host.session.invitation;
      server.offline = true;
      host.session.changed();
      await waitFor(() => host.session.canRetry);
      expect(host.session.attempt, 1);
      server.offline = false;
      host.session.retryNow();
      host.session.retryNow();
      await waitFor(() => host.session.phase == PartyPhase.hosting);
      expect(host.session.invitation, before);
      expect(server.requests.where((r) => r['action'] == 'host'), hasLength(1));
      expect(server.requests.where((r) => r['action'] == 'sync'), hasLength(1));
      server.offline = true;
      host.session.changed();
      await waitFor(() => host.session.canRetry);
      server.offline = false;
      server.refusal = 'missing';
      host.session.retryNow();
      await waitFor(() => host.session.phase == PartyPhase.unavailable);
      expect(host.session.active, isFalse);
      expect(server.requests.where((r) => r['action'] == 'host'), hasLength(1));
    },
  );

  test(
    'an established room can be ended while the transport reconnects',
    () async {
      final server = _Server();
      final host = _Device(server);
      addTearDown(host.session.dispose);
      await host.session.hostOnline();
      final link = host.session.invitation!;
      expect(host.session.matchesInvitation(link), isTrue);
      server.offline = true;
      host.session.changed();
      await waitFor(() => host.session.canRetry);
      server.offline = false;
      await host.session.leave();
      expect(server.ended, isTrue);
      expect(server.requests.last['action'], 'leave');
    },
  );

  test(
    'a reconnect does not reuse an old playback receipt while loading',
    () async {
      final invite = PartyInvite.internet(newPartyKey());
      final id = newPartyKey(), episode = partyDigest('late');
      final target = PartyDestination.catalog(
        'eriopenanimation',
        'caminandes',
        group: 0,
        sourceKey: episode,
        episode: episode,
      )!;
      final trip = await target.seal(invite.room, id);
      var loading = false, offline = false;
      final requests = <PartyData>[];
      PartyFrame frame() => PartyFrame(episode, 0, 360000, false, 1);
      final guest = PartySession(
        PartyPlayer(
          read: frame,
          select: (_) => false,
          play: () async {},
          pause: () async {},
          seek: (_) async {},
          rate: (_) async {},
        ),
        cloudRequest: (body) async {
          requests.add(body);
          if (offline) throw StateError('offline');
          return {
            'status': 'ok',
            'n': 2,
            'topic': 'a' * 64,
            'age': 0,
            'trip': trip,
            'waiting': body['ready'] == id ? 0 : 1,
            'frame': frame().toMap(),
          };
        },
        cloudListen: (_, callback) async {},
        browse: (_) async {},
        prepared: () => !loading,
      );
      addTearDown(guest.dispose);
      await guest.join(invite.code);
      await waitFor(() => requests.any((r) => r['ready'] == id));
      offline = true;
      guest.resync();
      await waitFor(() => guest.canRetry);
      loading = true;
      offline = false;
      requests.clear();
      guest.retryNow();
      await waitFor(
        () => requests.isNotEmpty && guest.phase == PartyPhase.waiting,
      );
      expect(requests.first['action'], 'join');
      expect(requests.first['ready'], isNull);
      expect(requests.first['pending'], id);
      loading = false;
      guest.confirmPlayback();
      await waitFor(() => requests.any((r) => r['ready'] == id));
    },
  );

  test(
    'joining after an initial outage consumes the invitation only once',
    () async {
      final server = _Server(), host = _Device(server), guest = _Device(server);
      addTearDown(host.session.dispose);
      addTearDown(guest.session.dispose);
      await host.session.hostOnline();
      final code = host.session.invitation!;
      final joined = <String>[];
      server.offline = true;
      await guest.session.join(code, onJoined: joined.add);
      expect(joined, isEmpty);
      expect(guest.session.canRetry, isTrue);
      server.offline = false;
      guest.session.retryNow();
      await waitFor(() => guest.session.phase == PartyPhase.synced);
      expect(joined, [PartyInvite.parse(code)!.room]);
      server.offline = true;
      guest.session.resync();
      await waitFor(() => guest.session.canRetry);
      server.offline = false;
      guest.session.retryNow();
      await waitFor(() => guest.session.phase == PartyPhase.synced);
      expect(joined, hasLength(1));
    },
  );

  test('leave goes out before a blocked snapshot completes', () async {
    final gate = Completer<PartyData>();
    final actions = <String>[];
    final cloud = PartyCloud(
      invite: PartyInvite.internet(newPartyKey()),
      token: newPartyKey(),
      host: true,
      read: () => null,
      receive: (_) {},
      lost: () {},
      listen: (_, _) async {},
      request: (body) async {
        final action = body['action'] as String;
        actions.add(action);
        if (action == 'sync') return gate.future;
        return {'status': 'ok', 'topic': 'a' * 64, 'n': 1};
      },
    );
    await cloud.start();
    cloud.sync();
    await waitFor(() => actions.contains('sync'));
    cloud.close(leave: true);
    await cloud.done.timeout(const Duration(seconds: 1));
    expect(actions, ['host', 'sync', 'leave']);
    gate.complete({'status': 'end'});
  });

  test('leave during backoff prevents a scheduled rejoin', () {
    fakeAsync((time) {
      final server = _Server()..offline = true;
      final host = _Device(server);
      host.session.hostOnline();
      time.flushMicrotasks();
      expect(host.session.canRetry, isTrue);
      host.session.leave();
      server.offline = false;
      time.elapse(const Duration(seconds: 60));
      expect(host.session.active, isFalse);
      expect(server.requests, hasLength(1));
      host.session.dispose();
      time.flushMicrotasks();
      expect(time.nonPeriodicTimerCount + time.periodicTimerCount, 0);
    });
  });

  test('only the configured invitation origin is accepted', () {
    final invite = PartyInvite.internet(newPartyKey());
    expect(invite.shareable, '$partySite/sala#${invite.code}');
    for (final s in [invite.code, invite.message, invite.shareable]) {
      expect(PartyInvite.parse(s)?.room, invite.room);
    }
    for (final s in [
      'https://not-eri.example/#${invite.code}',
      '${invite.code}extra',
      '${invite.shareable}?more',
      'ERI2.abc',
      '${invite.code} ${invite.code}',
    ]) {
      expect(PartyInvite.parse(s), isNull);
    }
  });

  test(
    'Internet follows only authorized snapshots, coalesces signals and forgets the room',
    () async {
      final server = _Server();
      final host = _Device(server)..position = 5000, guest = _Device(server);
      addTearDown(guest.session.dispose);
      addTearDown(host.session.dispose);
      await host.session.hostOnline();
      final code = host.session.invitation!;
      expect(code, startsWith('ERI2.'));
      expect(code, isNot(contains(server.owner!)));
      await guest.session.join(PartyInvite.parse(code)!.message);
      await waitFor(() => guest.position == 5000 && host.session.people == 2);
      expect(guest.session.following, isTrue);
      expect(guest.session.invitation, isNull);
      host.playing = true;
      for (var i = 0; i < 100; i++) {
        host.position = 21000 + i;
        host.session.changed();
      }
      await waitFor(() => guest.playing);
      expect(guest.position, closeTo(21199, 350));
      expect(server.requests.where((m) => m['action'] == 'state').length, 1);
      host.playing = false;
      host.position = 71420;
      host.session.changed();
      await waitFor(() => !guest.playing && guest.position == 71420);
      guest.position = 15;
      guest.session.resync();
      await waitFor(() => guest.position == 71420);
      await host.session.leave();
      await waitFor(() => guest.session.phase == PartyPhase.ended);
      expect(guest.session.active, isFalse);
      expect(server.ended, isTrue);
      final count = server.requests.length;
      server.notify();
      await Future<void>.delayed(const Duration(milliseconds: 130));
      expect(server.requests.length, count);
    },
  );

  test(
    'Internet reconnects as the same participant after a temporary error',
    () async {
      final server = _Server(), host = _Device(server), guest = _Device(server);
      addTearDown(host.session.dispose);
      addTearDown(guest.session.dispose);
      await host.session.hostOnline();
      await guest.session.join(host.session.invitation!);
      await waitFor(() => host.session.people == 2);
      server.offline = true;
      guest.session.resync();
      await waitFor(() => guest.session.phase == PartyPhase.reconnecting);
      server.offline = false;
      await waitFor(() => guest.session.phase == PartyPhase.synced);
      final joins = server.requests
          .where((m) => m['action'] == 'join')
          .toList();
      expect(joins.length, 2);
      expect(joins.first['token'], joins.last['token']);
      expect(server.members.length, 2);
    },
  );

  test('capacity and ended rooms do not keep guest controls locked', () async {
    for (final reason in ['full', 'missing', 'end', 'capacity']) {
      final server = _Server()..refusal = reason;
      final guest = _Device(server);
      await guest.session.join(PartyInvite.internet(newPartyKey()).code);
      expect(guest.session.active, isFalse);
      expect(guest.session.following, isFalse);
      await guest.session.dispose();
    }
  });
}
