import 'dart:io';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';

// Opt-in live test. It creates one temporary room and does not print its code.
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

Future<void> main() async {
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
    if (!url.startsWith('$partySite/#ERI2.')) throw StateError('link');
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
    await Future<void>.delayed(const Duration(seconds: 28));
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
