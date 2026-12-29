import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/utils/windows_updater.dart';
import 'package:jiruhub/views/widgets/compatible_video.dart';

void main() {
  test('normal playback never polls SCM or overrides the decoder', () {
    fakeAsync((time) {
      final guard = VanguardGuard(() => fail('unexpected SCM read'));
      for (final preference in [null, false, 'true', 1]) {
        guard.configureForPlayback(preference);
        guard.refresh();
        time.elapse(const Duration(seconds: 4));
        expect(guard.monitoring, isFalse);
        expect(guard.protected, isFalse);
        for (final mode in EpisodeRenderMode.values) {
          expect(
            resolveEpisodeRenderMode(
              saved: mode.name,
              requireSoftware: guard.blockNow,
            ),
            mode,
          );
        }
      }
      expect(time.periodicTimerCount, 0);
      guard.dispose();
    });
  });

  test('opting out clears restrictions even with a poll in flight', () {
    fakeAsync((time) {
      final pending = Completer<ServiceSample>();
      final guard = VanguardGuard(
        () => VanguardState.active,
        backgroundPoll: () => pending.future,
      );
      final changes = <bool>[];
      guard.addListener(() => changes.add(guard.protected));
      guard.configureForPlayback(true);
      expect(guard.blockNow, isTrue);
      time.elapse(const Duration(seconds: 2));
      guard.configureForPlayback(false);
      pending.complete((state: VanguardState.active, elapsedUs: 99));
      time.elapse(const Duration(seconds: 4));
      expect(guard.blockNow, isFalse);
      expect(guard.monitoring, isFalse);
      expect(changes, [true, false]);
      expect(time.periodicTimerCount, 0);
      expect(time.nonPeriodicTimerCount, 0);
      guard.dispose();
    });
  });

  testWidgets('only opt-in can retire an existing player', (tester) async {
    final guard = VanguardGuard(() => VanguardState.active)
      ..configureForPlayback(null);
    await tester.pumpWidget(
      MaterialApp(
        home: CompatibleVideo(guard: guard, child: const Text('video')),
      ),
    );
    guard.refresh();
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('video'), findsOneWidget);
    guard.configureForPlayback(true);
    await tester.pump();
    expect(find.text('video'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    guard.dispose();
  });

  test('checks immediately, polls once and stops cleanly', () {
    fakeAsync((clock) {
      var state = VanguardState.active;
      var calls = 0;
      final guard = VanguardGuard(() {
        calls++;
        return state;
      });
      var changes = 0;
      guard.addListener(() => changes++);
      guard.start();
      guard.start();
      expect(guard.protected, isTrue);
      expect(calls, 1);
      clock.elapse(const Duration(seconds: 2));
      expect(changes, 1);
      state = VanguardState.inactive;
      clock.elapse(const Duration(seconds: 2));
      expect(guard.protected, isFalse);
      expect(changes, 2);
      expect(calls, 3);
      guard.dispose();
      expect(clock.periodicTimerCount, 0);
    });
  });

  test('admission catches a new service even between ticks', () {
    fakeAsync((clock) {
      var state = VanguardState.inactive;
      final guard = VanguardGuard(() => state)..start();
      expect(guard.blockNow, isFalse);
      state = VanguardState.active;
      expect(guard.blockNow, isTrue);
      clock.flushMicrotasks();
      expect(guard.protected, isTrue);
      guard.dispose();
    });
  });

  test('a failed query cannot enable acceleration or an update', () {
    final guard = VanguardGuard(() => throw StateError('access denied'))
      ..start();
    addTearDown(guard.dispose);
    expect(guard.state, VanguardState.unknown);
    expect(guard.blockNow, isTrue);
  });

  test('software takes priority without changing preferences', () {
    const forced = {'SAMEERI_EPISODE_RENDER_MODE': 'hardware'};
    for (final saved in ['auto', 'hardware', 'software', null]) {
      final mode = resolveEpisodeRenderMode(
        saved: saved,
        environment: forced,
        requireSoftware: true,
      );
      expect(
        mode.desktopConfiguration(isLinux: false, windowsHasHardware: true),
        (hardware: false, hwdec: 'no'),
      );
    }
    expect(
      resolveEpisodeRenderMode(saved: 'auto', environment: forced),
      EpisodeRenderMode.hardware,
    );
  });

  testWidgets('an existing surface retires and never restarts on its own', (
    tester,
  ) async {
    var state = VanguardState.inactive;
    final guard = VanguardGuard(() => state)..start();
    await tester.pumpWidget(
      MaterialApp(
        home: CompatibleVideo(guard: guard, child: const Text('video')),
      ),
    );
    expect(find.text('video'), findsOneWidget);
    state = VanguardState.active;
    guard.refresh();
    await tester.pump();
    expect(find.text('video'), findsNothing);
    expect(find.textContaining('Vanguard'), findsOneWidget);
    state = VanguardState.inactive;
    guard.refresh();
    await tester.pump();
    expect(find.text('video'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    guard.dispose();
  });

  testWidgets('an episode opened with protection can still play', (
    tester,
  ) async {
    final guard = VanguardGuard(() => VanguardState.active)..start();
    await tester.pumpWidget(
      MaterialApp(
        home: CompatibleVideo(guard: guard, child: const Text('software')),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('software'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    guard.dispose();
  });

  test('local service status can be read without opening a game', () {
    final state = windowsVanguardState();
    debugPrint('Vanguard SCM status = ${state.name}');
    if (!Platform.isWindows) expect(state, VanguardState.inactive);
    if (Platform.environment['SAMEERI_TEST_EXPECT_VANGUARD'] == 'active') {
      expect(state, VanguardState.active);
    }
  });

  test(
    'only explicit compatibility gates the production preview and installer',
    () async {
      final guard = VanguardGuard.shared..configureForPlayback(null);
      addTearDown(guard.stop);
      expect(guard.blockNow, isFalse);
      if (const String.fromEnvironment('SAMEERI_YOUTUBE_APP_ID') ==
          'com.skcontreras.sameeri') {
        expect(embeddedYouTubeAvailable, isTrue);
      }
      guard.configureForPlayback(true);
      expect(guard.state, VanguardState.active);
      expect(embeddedYouTubeAvailable, isFalse);
      expect(
        await createDesktopPreviewSession(
          TrailerSource.youtube,
          HomePerformanceProfile.balanced,
        ),
        isNull,
      );
      await expectLater(
        createDesktopMusicYouTubeSession(),
        throwsUnsupportedError,
      );
      await expectLater(
        WindowsUpdater.install('v0.1.26', (_, __) => fail('download')),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'reason',
            WindowsUpdater.pausedMessage,
          ),
        ),
      );
      expect(WindowsUpdater.busy, isFalse);
    },
    skip: Platform.environment['SAMEERI_TEST_EXPECT_VANGUARD'] != 'active',
  );
}
