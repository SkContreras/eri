import 'dart:async';
import 'dart:io';

import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';

// Opt-in end-to-end test with three independent players. No real playback,
// accounts, library data, invitations or display names are sent to logs.
class _Viewer {
  PartyDestination page = const PartyDestination.home();
  bool ready = false, playing = false, exited = false, catalogReady = true;
  int position = 0, starts = 0, seeks = 0, seekOffset = 0;
  late final room = PartySession(
    PartyPlayer(
      read: () => page.watching
          ? PartyFrame(page.episode!, position, 1440000, playing, 1)
          : null,
      // The shell, not a pre-existing playlist, handles navigation here.
      select: (_) => false,
      play: () async {
        starts++;
        playing = true;
      },
      pause: () async {
        playing = false;
      },
      seek: (value) async {
        seeks++;
        position = value + seekOffset;
      },
      rate: (_) async {},
    ),
    location: () => page,
    browse: (target) async {
      exited = target == null;
      page = target ?? const PartyDestination.home();
      position = 0;
      playing = false;
    },
    prepared: () => ready,
    detailPrepared: (target) => catalogReady && page.samePage(target),
  );

  Future<void> go(PartyDestination next) async {
    await room.move(next, autoplay: next.watching);
    page = next;
    position = next.watching ? 17500 : 0;
    playing = false;
    room.changed();
  }
}

Future<void> verifyNavigation({
  required bool online,
  void Function(String)? log,
}) async {
  final host = _Viewer()..ready = true;
  final a = _Viewer()..ready = true;
  final b = _Viewer();
  final all = [host, a, b];
  final time = Stopwatch()..start();
  Future<void> until(bool Function() condition, String step) async {
    final limit = time.elapsed + Duration(seconds: online ? 22 : 6);
    while (!condition()) {
      if (time.elapsed > limit) {
        final states = all
            .map(
              (v) =>
                  '${v.room.phase.name} people=${v.room.people} pending=${v.room.waitingFor} plays=${v.starts} ready=${v.ready}',
            )
            .join(' | ');
        throw StateError('$step ($states)');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    log?.call('${time.elapsedMilliseconds}ms $step');
  }

  PartyDestination detail(String name) => PartyDestination.catalog(
    'animeav1.com',
    'https://animeav1.com/media/$name',
  )!;
  PartyDestination ep(int i) => PartyDestination.catalog(
    'animeav1.com',
    detail('eri-test').detail,
    group: 0,
    sourceKey: partyDigest('source-$i'),
    episode: partyDigest('ep-$i'),
  )!;
  Future<void> checkWait(int previous) async {
    await until(
      () =>
          host.room.holding && host.room.waitingFor == 1 && b.position == 17500,
      'wait for the slow decoder, align position',
    );
    await Future<void>.delayed(const Duration(milliseconds: 380));
    if (all.any((v) => v.playing || v.starts != previous)) {
      throw StateError('Early playback');
    }
  }

  try {
    if (online) {
      await host.room.hostOnline();
    } else {
      await host.room.host(address: InternetAddress.loopbackIPv4);
    }
    await until(() => host.room.invitation != null, 'created from home');
    final link = PartyInvite.parse(host.room.invitation!)!.shareable;
    await Future.wait([a.room.join(link), b.room.join(link)]);
    await until(
      () => all.every((v) => v.room.people == 3) && host.room.waitingFor == 0,
      'two guests joined from home',
    );
    if (online) {
      await until(
        () => all.every((v) => v.room.realtimeConnected),
        'Realtime connected',
      );
    }
    if (!online) {
      // A burst of catalogue acknowledgments and manual refreshes used to
      // disconnect the guest, releasing the host before the player was ready.
      var disconnected = false;
      final subscriptions = [
        for (final v in all)
          v.room.changes.listen((_) {
            if (v.room.people != 3 || v.room.phase == PartyPhase.reconnecting) {
              disconnected = true;
            }
          }),
      ];
      try {
        for (var i = 0; i < 9; i++) {
          final entry = detail('eri-burst-$i');
          await host.go(entry);
          a.room.resync();
          await until(
            () =>
                !host.room.holding &&
                host.room.waitingFor == 0 &&
                all.every((v) => v.page.samePage(entry)),
            'rapid catalogue transition $i',
          );
        }
        if (disconnected) throw StateError('Browsing dropped a participant');
      } finally {
        await Future.wait(subscriptions.map((s) => s.cancel()));
      }
    }
    final detailPage = detail('eri-test');
    b.catalogReady = false;
    await host.go(detailPage);
    await until(
      () =>
          host.room.waitingFor == 1 &&
          host.room.holding &&
          b.page.samePage(detailPage),
      'wait for catalogue response, not just routing',
    );
    b.catalogReady = true;
    b.room.confirmDetail();
    await until(
      () =>
          all.every((v) => detailPage.sameEpisode(v.page)) &&
          host.room.waitingFor == 0 &&
          !host.room.holding,
      'open catalogue entry',
    );
    await host.go(ep(1));
    await checkWait(0);
    if (b.room.phase == PartyPhase.synced)
      throw StateError('Slow decoder announced sync');
    a.ready = false;
    a.room.confirmPlayback();
    await until(() => host.room.waitingFor == 2, 'guest withdrew readiness');
    b.ready = true;
    b.room.changed();
    await until(() => host.room.waitingFor == 1, 'another guest ready');
    if (host.playing)
      throw StateError('Playback resumed with a stalled decoder');
    a.ready = true;
    a.room.confirmPlayback();
    b.ready = true;
    b.room.changed();
    await until(
      () => all.every((v) => v.playing && v.starts == 1),
      'release first episode',
    );
    b.ready = false;
    await host.go(ep(2));
    await checkWait(1);
    // A delayed acknowledgement of the previous episode cannot release a
    // different selection, even when all three players display a valid frame.
    await host.go(ep(3));
    await until(
      () => all.every((v) => ep(3).sameEpisode(v.page)),
      'replace pending episode',
    );
    await checkWait(1);
    host.ready = false;
    b.ready = true;
    b.room.changed();
    await until(() => host.room.waitingFor == 0, 'host still loading');
    if (!host.room.holding || all.any((v) => v.playing)) {
      throw StateError('Host skipped its own decoder');
    }
    host.ready = true;
    host.room.changed();
    await until(
      () => all.every((v) => v.playing && v.starts == 2),
      'release new episode only',
    );
    await host.go(detail('eri-other'));
    await until(
      () => all.every((v) => v.page.samePage(host.page) && !v.playing),
      'follow another anime',
    );
    await host.go(const PartyDestination.home());
    await until(() => all.every((v) => v.page.home), 'return to home');
    b.ready = false;
    await host.go(ep(4));
    await checkWait(2);
    await b.room.leave();
    await until(
      () => host.room.people == 2 && a.playing && host.playing,
      'release after a guest leaves',
    );
    // A late participant must pause the current episode for everyone.
    final late = _Viewer();
    all.add(late);
    await late.room.join(link);
    await until(
      () =>
          host.room.holding &&
          host.room.waitingFor == 1 &&
          late.page.sameEpisode(host.page) &&
          !host.playing &&
          !a.playing &&
          !late.playing,
      'hold the whole group for a late arrival',
    );
    late.ready = true;
    late.room.changed();
    await until(
      () => host.playing && a.playing && late.playing && !host.room.holding,
      'resume together after a late arrival',
    );
    if (!online) {
      // Simulate a paused decoder which always lands on the wrong keyframe.
      late.seekOffset = 850;
      final before = late.seeks;
      await host.go(ep(5));
      await until(
        () => late.room.phase == PartyPhase.mismatch,
        'bounded seek retries',
      );
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (late.seeks - before != 3 || host.playing) {
        throw StateError('The guest kept seeking or released the barrier');
      }
      late.seekOffset = 0;
      late.room.resync();
      await until(
        () => late.playing && host.playing && a.playing,
        'manual resync after imprecise seek',
      );
    }
    await host.room.leave();
    await until(
      () => a.exited && !a.room.active && a.page.home,
      'host ends room',
    );
  } finally {
    await Future.wait(all.map((v) => v.room.dispose()));
  }
}

Future<void> main(List<String> args) async {
  if (args.isNotEmpty && (args.length != 1 || args.first != '--local')) {
    throw ArgumentError('Expected no arguments or --local');
  }
  await verifyNavigation(online: args.isEmpty, log: stdout.writeln);
}
