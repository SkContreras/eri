import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/windows_timings.dart';

void main() {
  test('keeps a bounded aggregate and reports slow or failed queries', () {
    final logs = <String>[];
    final timings = WindowsTimings(log: logs.add);
    for (var i = 0; i < 120; ++i) {
      timings.record(WindowsOperation.servicePoll, 500);
    }
    timings.record(WindowsOperation.servicePoll, 17000);
    timings.record(WindowsOperation.servicePoll, 200, failed: true);
    expect(timings.snapshot, {
      'servicePoll': {'count': 122, 'meanUs': 632, 'maxUs': 17000, 'failed': 1},
    });
    expect(logs, hasLength(7));
    expect(logs.last, contains('failed=true'));
    timings.reportState('private value');
    expect(logs.join(), isNot(contains('private value')));
  });

  test('pending notice never releases playback or double-counts a close', () {
    fakeAsync((time) {
      final logs = <String>[];
      final timings = WindowsTimings(log: logs.add);
      final manager = PlaybackShutdown(timings: timings);
      final pending = Completer<void>();
      final owner = manager.register(
        name: 'Local episode',
        close: () => pending.future,
      );
      expect(owner.close(), same(owner.close()));
      var completed = false;
      manager.shutdown().then((_) => completed = true);
      time.elapse(const Duration(seconds: 3));
      expect(completed, isFalse);
      expect(logs.single, contains('pendingUs='));
      pending.complete();
      time.flushMicrotasks();
      expect(completed, isTrue);
      expect(timings.snapshot['offlineClose']!['count'], 1);
      expect(time.nonPeriodicTimerCount, 0);
    });
  });

  test('labels never include owner names or failure details', () async {
    final logs = <String>[];
    final timings = WindowsTimings(log: logs.add);
    final manager = PlaybackShutdown(timings: timings);
    final error = StateError('private failure');
    final owner = manager.register(
      name: 'private title',
      close: () => throw error,
    );
    await expectLater(owner.close(), throwsA(same(error)));
    await expectLater(
      manager.shutdown(),
      throwsA(isA<PlaybackShutdownException>()),
    );
    expect(timings.snapshot['otherClose']!['failed'], 1);
    expect(logs.join(), isNot(contains('private')));
  });

  test('disabled and throwing loggers preserve operation results', () async {
    for (final enabled in [false, true]) {
      final timings = WindowsTimings(
        enabled: enabled,
        log: (_) => throw StateError('sink'),
      );
      final value = await timings.measure(
        WindowsOperation.musicRelease,
        () async => 42,
      );
      expect(value, 42);
      expect(timings.snapshot.isNotEmpty, enabled);
    }
  });
}
