import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/serial_task_queue.dart';

void main() {
  test(
    'jobs return results and preserve zones after asynchronous and immediate errors',
    () async {
      final queue = SerialTaskQueue();
      final events = <String>[];
      final error = StateError('fixture');
      final first = queue.run<int>(() {
        events.add('first');
        throw error;
      });
      final second = queue.run<int>(() async {
        events.add('second');
        await Future<void>.delayed(Duration.zero);
        throw error;
      });
      final done = runZoned(
        () => queue.run<int>(() async {
          events.add(Zone.current[#request] as String);
          return 7;
        }),
        zoneValues: {#request: 'third'},
      );
      expect(events, isEmpty);
      await Future.wait([
        expectLater(first, throwsA(same(error))),
        expectLater(second, throwsA(same(error))),
        expectLater(done, completion(7)),
      ]);
      expect(events, ['first', 'second', 'third']);
    },
  );

  test(
    'a timed out caller cannot release its slot and each barrier only waits for earlier work',
    () async {
      final queue = SerialTaskQueue();
      final release = Completer<void>();
      final next = Completer<void>();
      final order = <String>[];
      final slow = queue.run<void>(() async {
        order.add('slow');
        await release.future;
        order.add('done');
      });
      final throughSlow = queue.idle;
      queue.enqueue(() async {
        order.add('next');
        await next.future;
      });
      final last = queue.run<int>(() async {
        order.add('last');
        return 42;
      });
      await expectLater(
        slow.timeout(Duration.zero),
        throwsA(isA<TimeoutException>()),
      );
      expect(order, ['slow']);
      release.complete();
      await throughSlow;
      expect(order, containsAllInOrder(['slow', 'done']));
      expect(order, isNot(contains('last')));
      next.complete();
      expect(await last, 42);
      await queue.idle;
      expect(order, ['slow', 'done', 'next', 'last']);
    },
  );

  test(
    'a new request after a simulated clock uses its own scheduler',
    () async {
      final queue = SerialTaskQueue();
      var observed = 0;
      fakeAsync((clock) {
        queue.run(() async => 1).then((value) => observed += value);
        clock.flushMicrotasks();
        expect(observed, 1);
      });
      expect(
        await queue.run(() async => 2).timeout(const Duration(seconds: 1)),
        2,
      );
    },
  );

  test(
    'queue releases completed work and does not retain a future from a fake clock',
    () async {
      final queue = SerialTaskQueue();
      final order = <int>[];
      fakeAsync((clock) {
        queue.enqueue(() async {
          await Future<void>.delayed(const Duration(milliseconds: 1));
          order.add(1);
        });
        clock.elapse(const Duration(milliseconds: 1));
        clock.flushMicrotasks();
        expect(order, [1]);
      });
      final done = Completer<void>();
      queue.enqueue(() async {
        order.add(2);
        done.complete();
      });
      await done.future.timeout(const Duration(seconds: 1));
      expect(order, [1, 2]);
    },
  );

  test(
    'queue keeps exclusive slot until completion, resumes after failure and preserves FIFO',
    () async {
      final queue = SerialTaskQueue();
      final release = Completer<void>();
      final done = Completer<void>();
      final order = <String>[];
      queue.enqueue(() async {
        order.add('start');
        await release.future;
        order.add('released');
      });
      queue.enqueue(() async {
        order.add('failed');
        throw StateError('fixture');
      });
      queue.enqueue(() async {
        order.add('next');
        done.complete();
      });
      expect(order, ['start']);
      release.complete();
      await done.future.timeout(const Duration(seconds: 1));
      expect(order, ['start', 'released', 'failed', 'next']);
    },
  );
}
