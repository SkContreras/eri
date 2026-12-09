import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/serial_task_queue.dart';

void main() {
  test('queue releases completed work and does not retain a future from a fake clock', () async {
    final queue=SerialTaskQueue();
    final order=<int>[];
    fakeAsync((clock){
      queue.enqueue(() async { await Future<void>.delayed(const Duration(milliseconds:1)); order.add(1); });
      clock.elapse(const Duration(milliseconds:1));
      clock.flushMicrotasks();
      expect(order,[1]);
    });
    final done=Completer<void>();
    queue.enqueue(() async { order.add(2); done.complete(); });
    await done.future.timeout(const Duration(seconds:1));
    expect(order,[1,2]);
  });

  test('queue keeps exclusive slot until completion, resumes after failure and preserves FIFO', () async {
    final queue=SerialTaskQueue();
    final release=Completer<void>();
    final done=Completer<void>();
    final order=<String>[];
    queue.enqueue(() async { order.add('start'); await release.future; order.add('released'); });
    queue.enqueue(() async { order.add('failed'); throw StateError('fixture'); });
    queue.enqueue(() async { order.add('next'); done.complete(); });
    expect(order,['start']);
    release.complete();
    await done.future.timeout(const Duration(seconds:1));
    expect(order,['start','released','failed','next']);
  });
}
