import 'dart:io';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'verify_online.dart' show waitFor;

// Real network, simulated media clocks. Delay the guest decoder on purpose.
// No video, external media, registration, or private room identifiers in logs.
class _Clock {
  _Clock(this.startDelay);
  final int startDelay;
  final watch = Stopwatch();
  double base = 10000, speed = 1;
  int corrections = 0;
  int get position => (base + watch.elapsedMicroseconds * speed / 1000).round();

  void setSpeed(double? value) {
    base = position.toDouble();
    watch.reset();
    speed = value ?? 1;
    if (value != null) corrections++;
  }

  late final session = PartySession(
    PartyPlayer(
      read: () => PartyFrame(
        partyDigest('clocks'),
        position,
        200000,
        watch.isRunning,
        speed,
      ),
      select: (_) => false,
      seek: (value) async {
        base = value.toDouble();
        watch.reset();
      },
      play: () async {
        if (startDelay > 0) {
          await Future<void>.delayed(Duration(milliseconds: startDelay));
        }
        watch.start();
      },
      pause: () async => watch.stop(),
      rate: (r) async => setSpeed(r),
      temporaryRate: setSpeed,
    ),
  );
}

Future<void> main() async {
  final host = _Clock(0), guest = _Clock(180);
  final samples = <int>[];
  final controls = <int>[];
  try {
    await host.session.hostOnline();
    await waitFor(() => host.session.invitation != null, 'host');
    await guest.session.join(host.session.invitation!);
    bool ready() =>
        host.session.realtimeConnected &&
        guest.session.realtimeConnected &&
        guest.session.phase == PartyPhase.synced &&
        host.session.people == 2;
    await waitFor(ready, 'Realtime');
    await Future<void>.delayed(const Duration(seconds: 2));
    for (int trial = 1; trial <= 3; trial++) {
      if (!ready()) throw StateError('Connection interrupted');
      final target = 30000 * trial;
      host.base = target.toDouble();
      host.watch.reset();
      final timer = Stopwatch()..start();
      host.session.changed();
      await waitFor(() => guest.position == target, 'seek');
      controls.add(timer.elapsedMilliseconds);
      host.watch.start();
      host.session.changed();
      await waitFor(() => guest.watch.isRunning, 'play');
      final run = <int>[];
      for (int i = 0; i < 80; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (!ready()) throw StateError('Lost Realtime');
        run.add((host.position - guest.position).abs());
      }
      samples.addAll(run);
      stdout.writeln(
        'trial=$trial first_ms=${run.first} last_ms=${run.last} guest_rate=${guest.speed}',
      );
      host.watch.stop();
      timer.reset();
      host.session.changed();
      await waitFor(
        () =>
            !guest.watch.isRunning &&
            (host.position - guest.position).abs() <= 120,
        'pause',
      );
      controls.add(timer.elapsedMilliseconds);
      if (guest.speed != 1) throw StateError('Speed not restored');
    }
    samples.sort();
    controls.sort();
    stdout.writeln(
      'samples=${samples.length} p50_ms=${(samples[119] + samples[120]) / 2} p95_ms=${samples[227]} max_ms=${samples.last} corrections=${guest.corrections} control_ms=$controls',
    );
    await host.session.leave();
    await waitFor(() => guest.session.phase == PartyPhase.ended, 'end');
  } finally {
    await guest.session.dispose();
    await host.session.dispose();
  }
}
