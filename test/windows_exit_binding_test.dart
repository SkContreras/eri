import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/windows_exit_binding.dart';

void main() {
  test('idle exit does not wait for another frame', () async {
    final drain = WindowsFrameDrain();
    drain.submitted(17);
    drain.rasterized(17);
    expect(await drain.finish(), isTrue);
    expect(drain.closing, isTrue);
  });

  test('only the last submitted frame or newer can complete exit', () {
    fakeAsync((clock) {
      final drain = WindowsFrameDrain()..submitted(21);
      bool? result;
      final first = drain.finish();
      first.then((success) => result = success);
      expect(drain.closing, isTrue);
      expect(drain.finish(), same(first));
      drain.submitted(22);
      drain.rasterized(20);
      clock.flushMicrotasks();
      expect(result, isNull);
      drain.rasterized(21);
      clock.flushMicrotasks();
      expect(result, isTrue);
      expect(clock.nonPeriodicTimerCount, 0);
    });
  });

  test('a dropped frame cannot hold exit indefinitely', () {
    fakeAsync((clock) {
      final drain = WindowsFrameDrain()..submitted(40);
      bool? result;
      drain.finish().then((success) => result = success);
      clock.elapse(const Duration(milliseconds: 1250));
      expect(result, isFalse);
      drain.rasterized(40);
      clock.flushMicrotasks();
      expect(result, isFalse);
    });
  });
}
