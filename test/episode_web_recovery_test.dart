import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/episode_web_session.dart';

class _Player {
  _Player(
    this.tester, {
    bool browsing = false,
    WebServerRanking ranking = const WebServerRanking(),
  }) {
    web = EpisodeWebSession(
      browsing: browsing,
      allowed: () => allowed,
      ranking: ranking,
      onMeasured: (s, sample) => measured.add((s, sample)),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      if (call.method == 'open') id = (call.arguments as Map)['id'] as String;
      if (call.method == 'server') {
        selections.add((call.arguments as Map)['server'] as int);
        return accepts;
      }
      return true;
    });
    addTearDown(() async {
      await web.stop();
      web.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
  }
  final WidgetTester tester;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  static const channel = EpisodeWebSession.channel;
  late final EpisodeWebSession web;
  late String id;
  final methods = <String>[];
  final selections = <int>[];
  final measured = <(WebServer, PlaybackQualityResult)>[];
  bool allowed = true, accepts = true;

  Future<void> start([String host = 'animeyt.cc']) async {
    await web.open(
      Uri.https(host, '/episode'),
      '/fake',
      EpisodeSessionMode.temporary,
    );
    await fire('ready', '200');
  }

  Future<void> fire(String kind, String data) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('event', {'id': id, 'kind': kind, 'data': data}),
      ),
      null,
    );
    await tester.pump();
  }

  Future<void> report(
    int phase,
    int current,
    int mask, [
    List<int> sample = const [],
  ]) => fire('sample', jsonEncode([7, phase, current, mask, ...sample]));

  Future<void> tick([int seconds = 1]) =>
      tester.pump(Duration(seconds: seconds));
}

void main() {
  test(
    'startup balances resolution, reliability and load time within the offered list',
    () {
      const large = SourceObservation(
        height: 1080,
        attempts: 4,
        successes: 3,
        startMs: 11000,
      );
      const quick = SourceObservation(
        height: 720,
        attempts: 5,
        successes: 5,
        startMs: 500,
      );
      const frozen = SourceObservation(
        height: 2160,
        attempts: 4,
        successes: 4,
        runtimeFailures: 4,
      );
      const history = {
        WebServer.byse: large,
        WebServer.omega: quick,
        WebServer.mega: frozen,
      };
      WebServer? choice(SourceMode mode) => WebServerRanking(
        mode: mode,
        read: (s) => history[s]!,
      ).preferred('wvw.animed23.com', history.keys, startup: true);
      expect(choice(SourceMode.quality), WebServer.byse);
      expect(choice(SourceMode.stability), WebServer.omega);
      expect(choice(SourceMode.auto), WebServer.omega);
      expect(choice(SourceMode.data), WebServer.omega);
      expect(choice(SourceMode.manual), isNull);
      expect(choice(SourceMode.favorite), isNull);
      expect(
        const WebServerRanking(
          mode: SourceMode.data,
        ).preferred('latanime.org', [WebServer.mixDrop], startup: true),
        isNull,
      );
      expect(
        const WebServerRanking().preferred('latanime.org', [
          WebServer.byse,
        ], startup: true),
        isNull,
      );
    },
  );

  testWidgets(
    'two loading reports start the preferred server early and keep the default as fallback',
    (tester) async {
      final p = _Player(tester);
      await p.start('latanime.org');
      await p.report(0, 9, 384);
      await p.report(0, 9, 384);
      expect(p.selections, isEmpty);
      await p.report(2, 9, 384);
      expect(p.selections, isEmpty);
      await tester.pump(const Duration(milliseconds: 450));
      await p.report(2, 9, 384);
      expect(p.selections, [8]);
      expect(p.web.observations.containsKey(WebServer.dsvPlay), isFalse);
      expect(p.measured, isEmpty);
      await p.report(3, 8, 384);
      await p.tick();
      expect(p.selections, [8, 9]);
      expect(p.measured.single.$1, WebServer.mixDrop);
      expect(p.measured.single.$2.failed, isTrue);
      await p.report(3, 9, 384);
      await p.tick(60);
      expect(p.selections, [8, 9]);
    },
  );

  testWidgets(
    'a failed fast choice tries a new mirror before revisiting the default',
    (tester) async {
      final p = _Player(tester);
      await p.start('www.anime-jl.net');
      const mask = (1 << 12) | (1 << 6) | (1 << 14);
      await p.report(2, 13, mask);
      await p.report(2, 13, mask);
      await p.report(3, 7, mask);
      await p.tick();
      expect(p.selections, [7, 15]);
      await p.report(3, 15, mask);
      await p.tick();
      expect(p.selections, [7, 15, 13]);
      await p.web.stop();
    },
  );

  testWidgets('actual media and manual selection cancel an early switch', (
    tester,
  ) async {
    final p = _Player(tester);
    await p.start('wvw.animed23.com');
    await p.report(2, 1, 7);
    await p.report(4, 1, 7, [640, 360, 0, 540000, 0, 0]);
    await p.report(2, 1, 7);
    await p.tick();
    expect(p.selections, isEmpty);
    await p.start('wvw.animed23.com');
    await p.report(2, 1, 7);
    await p.report(2, 3, 7);
    await p.report(2, 3, 7);
    await p.tick();
    expect(p.selections, isEmpty);
    await p.start('wvw.animed23.com');
    await p.report(2, 1, 7);
    await p.web.selectServer(WebServer.mega);
    await p.report(2, 3, 7);
    await p.report(2, 3, 7);
    expect(p.selections, [3]);
    expect(p.measured, isEmpty);
    await p.web.stop();
  });

  testWidgets(
    'learns from advancing frames, never from a poster, numbered option or stale reply',
    (tester) async {
      final p = _Player(tester);
      await p.start('www.anime-jl.net');
      await p.report(4, 13, 4160, [1280, 720, 100, 1000000, 1, 0]);
      await p.report(4, 13, 4160, [1280, 720, 500, 1000000, 1, 0]);
      await p.web.selectServer(WebServer.burstCloud);
      await p.report(3, 13, 4160);
      await p.report(4, 7, 4160, [640, 360, 0, 1000000, 0, 0]);
      expect(p.measured, isEmpty);
      await p.report(4, 7, 4160, [640, 360, 120, 1000000, 1, 0]);
      await p.report(4, 7, 4160, [1920, 1080, 1200, 1000000, 1, 0]);
      await p.report(4, 7, 4160, [640, 360, 1210, 1000000, 0, 0]);
      await p.web.stop();
      expect(p.measured.single.$1, WebServer.burstCloud);
      expect(p.measured.single.$2.height, 1080);
      expect(p.measured.single.$2.success, isTrue);
      expect(p.measured.single.$2.failed, isFalse);
    },
  );

  testWidgets(
    'learned startup avoids a failing mirror and honours a working default',
    (tester) async {
      final p = _Player(
        tester,
        ranking: WebServerRanking(
          read: (server) => server == WebServer.mega
              ? const SourceObservation(successes: 2, attempts: 2, height: 1080)
              : const SourceObservation(attempts: 2),
        ),
      );
      await p.start('wvw.animed23.com');
      await p.report(2, 1, 7);
      await p.report(2, 1, 7);
      expect(p.selections, [3]);
      await p.start('wvw.animed23.com');
      await p.report(2, 3, 7);
      await p.report(2, 3, 7);
      expect(p.selections, [3]);
      await p.web.stop();
    },
  );

  testWidgets(
    'error, stale reply, stalled mirror, recovery, then exhaustion without loops',
    (tester) async {
      final p = _Player(tester);
      await p.start();
      await p.report(3, 1, 7);
      await p.tick();
      expect(p.selections, [2]);
      await p.report(3, 1, 7);
      expect(p.web.requested, WebServer.omega);
      for (var i = 0; i < 4; i++) {
        await p.report(4, 2, 7, [1280, 720, 500, 200000, 1, 0]);
      }
      expect(p.web.playback, WebPlayback.stalled);
      await p.tick();
      expect(p.selections, [2, 3]);
      await p.report(4, 3, 7, [1280, 720, 500, 200000, 1, 0]);
      await p.report(4, 3, 7, [1280, 720, 1200, 200000, 1, 0]);
      expect(p.web.confirmed, isTrue);
      await p.report(3, 3, 7);
      await p.tick(60);
      expect(p.web.alternative, isNull);
      expect(p.selections, [2, 3]);
      await p.fire('navigation', '');
      await p.fire('ready', '200');
      await p.report(3, 1, 7);
      await p.tick();
      expect(p.selections, [2, 3, 2]);
      await p.web.stop();
    },
  );

  testWidgets(
    'timeouts skip an opaque server, missing acknowledgement and refused command',
    (tester) async {
      final p = _Player(tester);
      await p.start('latanime.org');
      await p.report(2, 9, 899); // Byse, Omega, MixDrop, DsvPlay, HexLoad.
      await p.tick(14);
      expect(p.selections, [8]);
      expect(p.web.observations[WebServer.dsvPlay], WebPlayback.unverified);
      await p.report(3, 9, 899);
      p.accepts = false;
      await p.tick(14);
      expect(p.selections, [8, 1, 2]);
      expect(p.web.servers, contains(WebServer.hexLoad));
      expect(p.web.observations[WebServer.mixDrop], WebPlayback.unverified);
      expect(p.web.alternative, isNull);
      await p.tick(60);
      expect(p.selections, hasLength(3));
    },
  );

  testWidgets(
    'only offered preferred providers are tried, even with a changed option order',
    (tester) async {
      final p = _Player(tester);
      await p.start('www.anime-jl.net');
      await p.report(3, 13, 4161);
      await p.tick();
      expect(p.web.requested, WebServer.burstCloud);
      await p.start('wvw.animed23.com');
      await p.report(3, 3, 7);
      await p.tick();
      expect(p.web.requested, WebServer.omega);
      await p.start('latanime.org');
      await p.report(3, 9, 257);
      await p.tick();
      expect(p.selections, [7, 2, 1]);
      await p.web.stop();
    },
  );

  testWidgets(
    'gesture, pause, seek, ended, or a late pause never trigger a switch',
    (tester) async {
      final p = _Player(tester);
      await p.start();
      await p.report(1, 1, 3);
      await p.tick(40);
      await p.report(4, 1, 3, [640, 360, 0, 90000, 0, 0]);
      expect(p.web.playback, WebPlayback.openPlayer);
      await p.tick(30);
      await p.report(4, 1, 3, [640, 360, 500, 90000, 1, 0]);
      await p.report(4, 1, 3, [640, 360, 40000, 90000, 1, 0]);
      expect(p.web.confirmed, isFalse);
      await p.report(4, 1, 3, [640, 360, 40500, 90000, 1, 0]);
      expect(p.web.confirmed, isTrue);
      await p.report(3, 1, 3);
      await p.report(4, 1, 3, [640, 360, 40500, 90000, 0, 0]);
      await p.tick(30);
      expect(p.web.playback, WebPlayback.paused);
      await p.report(4, 1, 3, [640, 360, 90000, 90000, 0, 1]);
      await p.tick(30);
      expect(p.web.playback, WebPlayback.ended);
      expect(p.selections, isEmpty);
      await p.web.stop();
    },
  );

  testWidgets('manual selection and lifecycle cancel pending changes', (
    tester,
  ) async {
    final p = _Player(tester);
    await p.start();
    await p.report(3, 1, 7);
    await p.web.selectServer(WebServer.mega);
    await p.report(3, 3, 7);
    p.web.visible(false);
    await p.tick(20);
    p.web.visible(true);
    await p.report(3, 3, 7);
    await p.fire('navigation', '');
    await p.tick();
    await p.fire('ready', '200');
    await p.report(3, 1, 7);
    p.web.setAutomatic(false);
    await p.tick();
    p.web.setAutomatic(true);
    p.allowed = false;
    await p.tick();
    expect(p.selections, [3]);
    await p.web.stop();
  });

  testWidgets('catalog browsing never automatically selects a server', (
    tester,
  ) async {
    final p = _Player(tester, browsing: true);
    await p.start();
    p.web.setAutomatic(true);
    await p.report(3, 1, 3);
    await p.tick(60);
    expect(p.web.automatic, isFalse);
    expect(p.selections, isEmpty);
  });
  test(
    'manual challenges, provider cooldown and a known fallback stay separate',
    () {
      const host = 'wvw.animed23.com';
      const fallback = [
        WebServer.byse,
        WebServer.abyss,
        WebServer.epsilon,
        WebServer.hexLoad,
      ];
      const ranking = WebServerRanking();
      expect(ranking.preferred(host, fallback), WebServer.abyss);
      expect(
        ranking.preferred(host, [WebServer.epsilon, WebServer.hexLoad]),
        isNull,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      SourceObservation row = const SourceObservation().record(
        const PlaybackQualityResult(success: false, failed: true),
        now,
      );
      final learned = WebServerRanking(
        read: (s) => s == WebServer.omega ? row : const SourceObservation(),
      );
      expect(
        learned.preferred(host, [
          WebServer.omega,
          WebServer.abyss,
        ], startup: true),
        WebServer.abyss,
      );
      expect(learned.preferred(host, [WebServer.omega]), isNull);
      row = const SourceObservation().record(
        const PlaybackQualityResult(success: false, failed: true),
        now - 120000,
      );
      expect(learned.preferred(host, [WebServer.omega]), WebServer.omega);
      final working = WebServerRanking(
        read: (_) => const SourceObservation(successes: 1, attempts: 1),
      );
      expect(working.preferred(host, [WebServer.epsilon]), WebServer.epsilon);
      expect(working.preferred(host, [WebServer.hexLoad]), isNull);
      expect(
        ranking.preferred('latanime.org', [WebServer.saveFiles, WebServer.voe]),
        WebServer.voe,
      );
    },
  );

  test('invalid frame counts cannot confirm media or corrupt history', () {
    expect(WebVideoSample.parse('[1280,720,1000,3000,1,0,4,5]'), isNull);
    expect(WebVideoSample.parse('[1280,720,1000,3000,1,0,4,-2]'), isNull);
    expect(WebVideoSample.parse('[1280,720,1000,3000,1,0,4,-1]')?.presented, 4);
    final good = const SourceObservation().record(
      const PlaybackQualityResult(success: true, frames: 300, dropped: 0),
      100,
    );
    final poor = const SourceObservation().record(
      const PlaybackQualityResult(success: true, frames: 300, dropped: 60),
      100,
    );
    final restored = SourceObservation.decode(poor.toJson());
    expect(restored.frames, 300);
    expect(restored.dropped, 60);
    expect(restored.reliability, lessThan(good.reliability));
  });

  testWidgets('a moving clock with frozen frames cannot confirm playback', (
    tester,
  ) async {
    final p = _Player(tester);
    await p.start('wvw.animed23.com');
    for (var i = 1; i <= 4; i++) {
      await p.report(4, 2, 34, [1280, 720, i * 1000, 400000, 1, 0, 120, 5]);
    }
    expect(p.web.confirmed, isFalse);
    expect(p.web.playback, WebPlayback.stalled);
    await p.tick();
    expect(p.selections, [6]);
    await p.report(4, 6, 34, [1280, 720, 100, 400000, 1, 0, 3, 0]);
    await p.report(4, 6, 34, [1280, 720, 1200, 400000, 1, 0, 28, 1]);
    expect(p.web.confirmed, isTrue);
    await p.report(4, 6, 34, [1280, 720, 1200, 400000, 1, 0, 28, 1]);
    await p.report(4, 6, 34, [1280, 720, 2200, 400000, 1, 0, 52, 2]);
    await p.web.stop();
    final sample = p.measured.last.$2;
    expect(sample.interruptions, 1);
    expect(sample.frames, 49);
    expect(sample.dropped, 2);
  });

  testWidgets(
    'muted pause backs off and audio wakes; background suspension is cancellable',
    (tester) async {
      final p = _Player(tester);
      await p.start('latanime.org');
      for (var i = 0; i < 7; i++) {
        await p.report(4, 8, 136, [1280, 720, 90000, 400000, 0, 0]);
        await p.tick(4);
      }
      // First paused check at 1s, then 5, 9, 13, 17 and 32s.
      final samples = p.methods.where((s) => s == 'sample').length;
      await p.tick(3);
      expect(p.methods.where((s) => s == 'sample').length, samples);
      await p.tick();
      expect(p.methods.where((s) => s == 'sample').length, samples + 1);
      await p.fire('audio', '');
      expect(p.methods.where((s) => s == 'sample').length, samples + 2);
      p.web.visible(false);
      await p.tick(3);
      p.web.visible(true);
      await p.tick(3);
      expect(p.methods, isNot(contains('suspend')));
      p.web.visible(false);
      await p.tick(6);
      expect(p.methods.where((s) => s == 'suspend'), hasLength(1));
      await p.web.stop();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Latanime only remaps an OK selection to a replacement MEGA button',
    (tester) async {
      final p = _Player(tester);
      await p.start('latanime.org');
      await p.report(1, 8, 136);
      await p.web.selectServer(WebServer.ok);
      await p.report(2, 3, 140);
      expect(p.web.requested, WebServer.ok);
      await p.report(2, 3, 132);
      expect(p.web.requested, isNull);
      expect(p.web.server, WebServer.mega);
      await p.web.stop();
    },
  );
}
