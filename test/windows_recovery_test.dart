import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/media/preview_circuit_breaker.dart';
import 'package:jiruhub/services/media/preview_native_health.dart';
import 'package:jiruhub/services/media/preview_progress_watch.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';
import 'package:jiruhub/utils/windows_startup.dart';
import 'preview_player_contract_test.dart' show FakeHost;

void main() {
  for (final saved in [const Offset(-1600, 60), null]) {
    testWidgets('single awaited bounds change, saved location $saved', (
      tester,
    ) async {
      const channel = MethodChannel('window_manager');
      const screen = MethodChannel('screen_retriever');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final barrier = Completer<void>();
      var displays = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'setBounds') await barrier.future;
        if (call.method.startsWith('is')) return false;
        return null;
      });
      messenger.setMockMethodCallHandler(screen, (call) async {
        displays++;
        const d = {
          'id': 1,
          'visiblePosition': {'x': 0.0, 'y': 0.0},
          'size': {'width': 1920.0, 'height': 1080.0},
        };
        if (call.method == 'getAllDisplays')
          return {
            'displays': [d],
          };
        if (call.method == 'getCursorScreenPoint')
          return {'x': 20.0, 'y': 20.0};
        return d;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(screen, null);
      });
      var ready = false;
      final work = configureWindowsWindow(const Size(1280, 720), saved).then((
        _,
      ) {
        ready = true;
      });
      await tester.pump();
      expect(ready, isFalse);
      final args = calls.singleWhere((c) => c.method == 'setBounds').arguments;
      expect(args['width'], 1280);
      expect(args['height'], 720);
      expect(args['x'], saved?.dx ?? 320);
      expect(args['y'], saved?.dy ?? 180);
      expect(displays, saved == null ? 3 : 0);
      expect(calls.any((c) => ['show', 'focus'].contains(c.method)), isFalse);
      barrier.complete();
      await tester.pump();
      await work;
      expect(ready, isTrue);
    });
  }

  testWidgets(
    'an unresponsive renderer gets one bounded probe and a cooldown',
    (tester) async {
      final circuit = PreviewCircuitBreaker();
      var probes = 0;
      final pending = Completer<bool>();
      final errors = <TrailerError>[];
      final hook = PreviewNativeHealth(
        27,
        () {},
        errors.add,
        circuit: circuit,
        probeRenderer: () {
          probes++;
          return pending.future;
        },
      )..attach();
      addTearDown(hook.detach);
      const unresponsive = MethodCall('failure', {
        'stage': 'rendererUnresponsive',
        'controllerId': 27,
        'status': 2,
      });
      final first = PreviewNativeHealth.dispatch(unresponsive);
      await PreviewNativeHealth.dispatch(unresponsive);
      expect(probes, 1);
      expect(errors, isEmpty);
      await tester.pump(const Duration(seconds: 4));
      await first;
      expect(errors.single.kind, TrailerErrorKind.infrastructure);
      expect(circuit.allows(TrailerSource.youtube), isFalse);
      pending.complete(true);
      await tester.pump();
      expect(errors, hasLength(1));
    },
  );

  test(
    'recovered and detached renderers do not invalidate the current controller',
    () async {
      final pending = Completer<bool>();
      final errors = <TrailerError>[];
      final gate = PreviewCircuitBreaker();
      const event = MethodCall('failure', {
        'stage': 'rendererUnresponsive',
        'controllerId': 1,
        'status': 2,
      });
      final old = PreviewNativeHealth(
        1,
        () {},
        errors.add,
        circuit: gate,
        probeRenderer: () => pending.future,
      )..attach();
      final work = PreviewNativeHealth.dispatch(event);
      old.detach();
      final now = PreviewNativeHealth(
        1,
        () {},
        errors.add,
        circuit: gate,
        probeRenderer: () async => true,
      )..attach();
      addTearDown(now.detach);
      pending.complete(false);
      await work;
      await PreviewNativeHealth.dispatch(event);
      expect(errors, isEmpty);
      expect(gate.allows(TrailerSource.youtube), isTrue);
    },
  );

  testWidgets('only advancing playback renews the playing deadline', (
    tester,
  ) async {
    var faults = 0;
    final watch = PreviewProgressWatch(() => faults++);
    watch.playing();
    await tester.pump(const Duration(seconds: 12));
    watch.progress(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 11));
    expect(faults, 0);
    watch.playing();
    watch.progress(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 5));
    expect(faults, 1);
    watch.playing();
    watch.stop();
    await tester.pump(const Duration(minutes: 3));
    expect(faults, 1);
  });

  testWidgets(
    'stuck disposal unblocks commands without granting a second player',
    (tester) async {
      final gate = PlaybackIsolation();
      final release = Completer<void>();
      final host = FakeHost(disposalBarrier: release.future);
      var created = 0;
      final c = FeaturedMediaController(
        isolation: gate,
        circuit: PreviewCircuitBreaker(),
        createSession: (_, __) {
          created++;
          return PreviewSession(YouTubePreviewPlayer(host));
        },
      );
      final asset = TrailerAsset.youtube('abcdefghijk')!;
      c.select(asset, enabled: true, immediate: true);
      await tester.pump();
      expect(c.state, FeaturedMediaState.playing);
      c.suspend();
      await tester.pump();
      c.select(asset, enabled: true, immediate: true);
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(created, 1);
      expect(c.state, FeaturedMediaState.failed);
      expect(gate.previewReserved, isTrue);
      final check = expectLater(
        gate.shutdown.shutdown(),
        throwsA(
          isA<PlaybackShutdownException>().having(
            (e) => e.onlyPreviewTimeouts,
            'only previews',
            true,
          ),
        ),
      );
      await tester.pump();
      await check;
      release.complete();
      await tester.pump();
      expect(gate.previewReserved, isFalse);
      c.dispose();
      gate.dispose();
    },
  );
}
