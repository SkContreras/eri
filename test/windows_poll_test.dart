import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/windows_timings.dart';
import 'package:jiruhub/services/windows_vanguard.dart';

void main() {
  const poll = Duration(seconds: 2);
  const inactive = (state: VanguardState.inactive, elapsedUs: 82);
  const active = (state: VanguardState.active, elapsedUs: 100);

  test('only confirmed inactive services release protection', () {
    for (final vgc in ServiceState.values) {
      for (final vgk in ServiceState.values) {
        final services = (vgc: vgc, vgk: vgk);
        final states = [vgc, vgk];
        if (states.contains(ServiceState.running) ||
            states.contains(ServiceState.other)) {
          expect(services.policy, VanguardState.active);
        } else if (states.contains(ServiceState.unknown)) {
          expect(services.policy, VanguardState.unknown);
        } else {
          expect(services.policy, VanguardState.inactive);
        }
      }
    }
  });

  test('a slow poll protects the app and does not accumulate workers', () {
    fakeAsync((time) {
      final pending = Completer<ServiceSample>();
      var calls = 0;
      final timings = WindowsTimings();
      final guard = VanguardGuard(
        () => VanguardState.inactive,
        timings: timings,
        backgroundPoll: () =>
            ++calls == 1 ? pending.future : Future.value(inactive),
      )..start();
      time.elapse(poll);
      expect(guard.protected, isFalse);
      time.elapse(const Duration(seconds: 7));
      expect(guard.state, VanguardState.unknown);
      expect(guard.blockNow, isTrue);
      expect(calls, 1);
      expect(timings.snapshot['pollTimeout']!['failed'], 1);
      pending.complete(inactive);
      time.flushMicrotasks();
      expect(guard.state, VanguardState.unknown);
      expect(timings.snapshot['pollRoundTrip']!['failed'], 1);
      time.elapse(poll);
      expect(calls, 2);
      expect(guard.protected, isFalse);
      expect(timings.snapshot['servicePoll']!['meanUs'], 82);
      guard.dispose();
      expect(time.periodicTimerCount, 0);
      expect(time.nonPeriodicTimerCount, 0);
    });
  });

  test('an old result cannot override a more recent admission or resume', () {
    fakeAsync((time) {
      var state = VanguardState.inactive;
      var pending = Completer<ServiceSample>();
      final guard = VanguardGuard(
        () => state,
        backgroundPoll: () => pending.future,
      )..start();
      time.elapse(poll);
      state = VanguardState.active;
      expect(guard.blockNow, isTrue);
      pending.complete(inactive);
      time.flushMicrotasks();
      expect(guard.state, VanguardState.active);
      pending = Completer<ServiceSample>();
      time.elapse(poll);
      state = VanguardState.inactive;
      guard.refresh();
      pending.complete(active);
      time.flushMicrotasks();
      expect(guard.protected, isFalse);
      expect(guard.revision, 2);
      guard.dispose();
    });
  });

  test('an invalidated worker that stays stuck cannot disable monitoring', () {
    fakeAsync((time) {
      final pending = Completer<ServiceSample>();
      final guard = VanguardGuard(
        () => VanguardState.inactive,
        backgroundPoll: () => pending.future,
      )..start();
      time.elapse(poll);
      guard.refresh();
      time.elapse(const Duration(seconds: 1));
      expect(guard.protected, isFalse);
      time.elapse(const Duration(seconds: 1));
      expect(guard.state, VanguardState.unknown);
      pending.complete(inactive);
      time.flushMicrotasks();
      expect(guard.protected, isTrue);
      guard.dispose();
    });
  });

  test('worker errors fail closed and late replies after stop are ignored', () {
    fakeAsync((time) {
      var calls = 0;
      final pending = Completer<ServiceSample>();
      final guard = VanguardGuard(
        () => VanguardState.inactive,
        backgroundPoll: () =>
            ++calls == 1 ? Future.error(StateError('worker')) : pending.future,
      )..start();
      time.elapse(poll);
      expect(guard.protected, isTrue);
      time.elapse(poll);
      guard.stop();
      pending.complete(inactive);
      time.elapse(const Duration(seconds: 5));
      expect(guard.state, VanguardState.unknown);
      expect(calls, 2);
      guard.dispose();
    });
  });

  test('read-only SCM status agrees with Windows on absent services', () {
    if (!Platform.isWindows) return;
    final expected = <String>{
      for (final name in ['vgc', 'vgk'])
        if (Process.runSync(
              '${Platform.environment['SystemRoot']}\\System32\\sc.exe',
              ['query', name],
              stdoutEncoding: null,
              stderrEncoding: null,
            ).exitCode ==
            1060)
          name,
    };
    for (var i = 0; i < 10; ++i) {
      final status = windowsVanguardServices();
      if (i == 0) {
        // ignore: avoid_print
        print(
          'SCM vgc=${status.vgc.name} vgk=${status.vgk.name} '
          'confirmedAbsent=${expected.length}',
        );
      }
      if (expected.contains('vgc')) expect(status.vgc, ServiceState.absent);
      if (expected.contains('vgk')) expect(status.vgk, ServiceState.absent);
    }
  });
}
