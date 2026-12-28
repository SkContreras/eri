import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';

PartyDestination _episode(int n) {
  final key = partyDigest('fixture-$n');
  return PartyDestination.catalog(
    'eriopenanimation',
    'caminandes',
    group: 0,
    sourceKey: key,
    episode: key,
  )!;
}

class _Viewer {
  _Viewer(this.duration);
  final int duration;
  PartyDestination episode = _episode(1);
  bool playing = false, completed = false, loading = false;
  int position = 0, starts = 0;
  late final session = PartySession(
    PartyPlayer(
      read: () => PartyFrame(episode.episode!, position, duration, playing, 1),
      completed: () => completed,
      select: (_) => false,
      seek: (ms) async {
        position = ms;
        completed = false;
      },
      pause: () async {
        playing = false;
      },
      play: () async {
        if (completed) position = 0; // media_kit restarts on play after EOF.
        completed = false;
        playing = true;
        starts++;
      },
      rate: (_) async {},
    ),
    location: () => episode,
    browse: (target) async {
      if (target == null) return;
      episode = target;
      position = 0;
      playing = completed = false;
    },
    prepared: () => !loading && !completed,
  );
}

Future<void> _wait(bool Function() condition, String reason) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 4)) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late _Viewer host, guest;
  setUp(() async {
    host = _Viewer(120000);
    guest = _Viewer(118000);
    addTearDown(host.session.dispose);
    addTearDown(guest.session.dispose);
    await host.session.host(address: InternetAddress.loopbackIPv4);
    await _wait(() => host.session.invitation != null, 'no host');
    await guest.session.join(host.session.invitation!);
    await _wait(
      () =>
          host.session.people == 2 &&
          !host.session.holding &&
          host.session.waitingFor == 0 &&
          guest.session.phase == PartyPhase.synced,
      'no guest',
    );
  });

  test(
    'a paused room clears the guest waiting indicator when all are ready',
    () async {
      await _wait(
        () => !guest.session.waitingForPlayback,
        'stale waiting indicator',
      );
      expect(guest.starts, 0);
      guest.loading = true;
      guest.session.confirmPlayback();
      await _wait(
        () => host.session.holding && guest.session.waitingForPlayback,
        'no withdrawal',
      );
      guest.loading = false;
      guest.session.confirmPlayback();
      await _wait(
        () => !host.session.holding && !guest.session.waitingForPlayback,
        'still pending',
      );
      expect(host.starts, 0);
      expect(guest.starts, 0);
    },
  );

  test(
    'a buffering host keeps play intent without starting a guest early',
    () async {
      host.loading = host.playing = true;
      host.position = 1800;
      host.session.changed();
      await _wait(() => guest.position == 1800, 'did not sync while loading');
      expect(guest.starts, 0);
      guest.loading = true;
      guest.session.confirmPlayback();
      await _wait(() => host.session.holding && !host.playing, 'host not held');
      guest.loading = false;
      guest.session.confirmPlayback();
      await _wait(() => host.session.waitingFor == 0, 'guest not ready');
      expect(host.session.holding, isTrue);
      expect(guest.playing, isFalse);
      host.loading = false;
      host.session.changed();
      await _wait(() => host.playing && guest.playing, 'play intent was lost');
      expect(host.starts, 1);
      expect(guest.starts, 1);
    },
  );

  test(
    'a shorter guest does not restart at EOF or block the next episode',
    () async {
      host.position = guest.position = 117900;
      host.playing = true;
      host.session.changed();
      await _wait(() => guest.playing, 'guest did not start');
      guest.position = guest.duration;
      guest.playing = false;
      guest.completed = true;
      guest.session.confirmPlayback();
      host.position = 119000;
      host.session.changed();
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(guest.starts, 1);
      expect(guest.completed, isTrue);
      expect(host.session.holding, isFalse);
      expect(guest.session.phase, PartyPhase.synced);

      guest.loading = true;
      host.episode = _episode(2);
      host.position = 0;
      host.playing = false;
      await host.session.move(host.episode, autoplay: true);
      await _wait(
        () =>
            guest.episode.sameEpisode(host.episode) &&
            host.session.waitingFor == 1,
        'old receipt released new episode',
      );
      expect(host.playing, isFalse);
      guest.loading = false;
      guest.session.changed();
      await _wait(
        () => host.playing && guest.playing,
        'new episode did not start',
      );
      expect(guest.starts, 2);
    },
  );

  test(
    'EOF is not a permanent hold, and a deliberate rewind still works',
    () async {
      host.position = 120000;
      host.completed = true;
      guest.position = 118000;
      guest.completed = true;
      host.session.changed();
      await Future<void>.delayed(const Duration(milliseconds: 190));
      guest.session.confirmPlayback();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(guest.session.phase, PartyPhase.synced);
      expect(host.session.holding, isFalse);
      expect(guest.starts, 0);
      host.completed = false;
      host.position = 1500;
      host.session.changed();
      await _wait(
        () => guest.position == 1500 && !guest.completed,
        'rewind ignored',
      );
      expect(guest.playing, isFalse);
      expect(guest.session.phase, PartyPhase.synced);
    },
  );
}
