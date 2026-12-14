import 'dart:io';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';

// Opt-in live test. One room by default. Never print invitations.
class _Screen {
  int pos = 0;
  bool playing = false;
  String episode = partyDigest('test-video');
  late final session = PartySession(
    PartyPlayer(
      read: () => PartyFrame(episode, pos, 1440000, playing, 1),
      select: (s) {
        episode = s;
        return true;
      },
      seek: (p) async {
        pos = p;
      },
      play: () async {
        playing = true;
      },
      pause: () async {
        playing = false;
      },
      rate: (_) async {},
    ),
  );
}

Future<void> waitFor(bool Function() match, String why) async {
  final t = Stopwatch()..start();
  while (!match()) {
    if (t.elapsed.inSeconds > 16) throw StateError(why);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> main(List<String> args) async {
  if (args.length == 1 && args.single == '--rooms=16') {
    await _checkCapacity();
    return;
  }
  if (args.isNotEmpty) {
    throw ArgumentError('Expected no arguments or --rooms=16');
  }
  final host = _Screen()..pos = 5300, guest = _Screen();
  final timer = Stopwatch()..start();
  host.session.changes.listen((_) {
    stdout.writeln(
      'host ${host.session.phase} ${host.session.people} t=${timer.elapsedMilliseconds}',
    );
  });
  guest.session.changes.listen((_) {
    stdout.writeln(
      'guest ${guest.session.phase} ${guest.session.people} t=${timer.elapsedMilliseconds}',
    );
  });
  try {
    await host.session.hostOnline();
    await waitFor(() => host.session.invitation != null, 'host');
    final url = PartyInvite.parse(host.session.invitation!)!.shareable;
    if (!url.startsWith('$partySite/sala#ERI2.')) throw StateError('link');
    await guest.session.join(url);
    await waitFor(
      () => guest.pos == 5300 && host.session.people == 2,
      'initial position',
    );
    await waitFor(
      () => host.session.realtimeConnected && guest.session.realtimeConnected,
      'Realtime',
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    timer.reset();
    host.playing = true;
    host.pos = 40000;
    host.session.changed();
    await waitFor(() => guest.playing && guest.pos >= 40000, 'play');
    stdout.writeln('play ${timer.elapsedMilliseconds}ms');
    timer.reset();
    host.playing = false;
    host.pos = 61000;
    host.session.changed();
    await waitFor(() => !guest.playing && guest.pos == 61000, 'pause');
    stdout.writeln('pause ${timer.elapsedMilliseconds}ms');
    timer.reset();
    host.episode = partyDigest('next');
    host.pos = 7000;
    host.session.changed();
    await waitFor(() => guest.episode == host.episode, 'select');
    guest.session.changed();
    await waitFor(() => guest.pos == 7000, 'next');
    stdout.writeln('next ${timer.elapsedMilliseconds}ms');
    // Exercise the lease and WebSocket heartbeat before a second seek.
    await Future<void>.delayed(const Duration(seconds: 40));
    if (!host.session.realtimeConnected || !guest.session.realtimeConnected) {
      throw StateError('Realtime disconnected');
    }
    timer.reset();
    host.pos = 81100;
    host.session.changed();
    await waitFor(() => guest.pos == 81100, 'seek after heartbeat');
    stdout.writeln('after heartbeat ${timer.elapsedMilliseconds}ms');
    await host.session.leave();
    await waitFor(() => guest.session.phase == PartyPhase.ended, 'end');
    stdout.writeln('LIVE PASS');
  } finally {
    await guest.session.dispose();
    await host.session.dispose();
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

// Explicit only. Use on a dedicated idle instance. Never evict another room.
Future<void> _checkCapacity() async {
  final hosts = List.generate(16, (i) => _Screen()..pos = 2000 + 1500 * i);
  final guests = List.generate(16, (_) => _Screen());
  final all = [...hosts, ...guests];
  final watch = Stopwatch()..start();
  final delays = <int>[];
  Future<void> connect(int i) async {
    final host = hosts[i].session, guest = guests[i].session;
    await host.hostOnline();
    if (host.phase == PartyPhase.capacity) throw StateError('Service busy');
    await waitFor(() => host.invitation != null, 'create room $i');
    await guest.join(PartyInvite.parse(host.invitation!)!.shareable);
    await waitFor(
      () =>
          guest.realtimeConnected &&
          host.realtimeConnected &&
          host.people == 2 &&
          guest.people == 2 &&
          guests[i].pos == hosts[i].pos,
      'connect pair $i',
    );
  }

  try {
    for (int start = 0; start < 16; start += 4) {
      await Future.wait([for (int i = start; i < start + 4; i++) connect(i)]);
      stdout.writeln(
        'ready=${start + 4} elapsed_ms=${watch.elapsedMilliseconds}',
      );
    }
    bool ready() =>
        all.every((p) => p.session.realtimeConnected && p.session.people == 2);
    await waitFor(ready, '32 clients online');
    await Future.wait([
      for (int i = 0; i < 16; i++)
        () async {
          // Distinct paused positions expose a cross-room delivery error.
          final target = 50000 + 3000 * i;
          hosts[i].pos = target;
          final timer = Stopwatch()..start();
          hosts[i].session.changed();
          await waitFor(() => guests[i].pos == target, 'seek $i');
          delays.add(timer.elapsedMilliseconds);
        }(),
    ]);
    if (!ready() ||
        [
          for (int i = 0; i < 16; i++) guests[i].pos != hosts[i].pos,
        ].contains(true)) {
      throw StateError('Inconsistent rooms');
    }
    delays.sort();
    stdout.writeln('clients=32 rooms=16 seeks_ms=$delays');
    await Future.wait(hosts.map((h) => h.session.leave()));
    await waitFor(
      () => guests.every((g) => g.session.phase == PartyPhase.ended),
      'close rooms',
    );
    stdout.writeln('16 ROOMS PASS');
  } finally {
    for (final h in hosts) {
      await h.session.dispose();
    }
    for (final g in guests) {
      await g.session.dispose();
    }
  }
}
