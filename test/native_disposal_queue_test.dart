import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
// Verify the small ERI patch in the vendored implementation directly.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/utils/native_disposal_queue.dart';
import 'package:media_kit/media_kit.dart';

class _ReleaseTestPlayer extends PlatformPlayer {
  _ReleaseTestPlayer() : super(configuration: const PlayerConfiguration());
}

void main() {
  test('exit waits for scheduled native destruction to actually finish', () {
    fakeAsync((clock) {
      final queue = NativeDisposalQueue();
      final destroyed = Completer<void>();
      var calls = 0;
      var drained = false;
      queue.track(
        Future<void>.delayed(const Duration(seconds: 5), () async {
          calls++;
          await destroyed.future;
        }),
      );
      unawaited(queue.drain().then((_) => drained = true));

      clock.elapse(const Duration(seconds: 4));
      expect(calls, 0);
      expect(drained, isFalse);
      clock.elapse(const Duration(seconds: 1));
      expect(calls, 1);
      expect(drained, isFalse);
      clock.elapse(const Duration(seconds: 10));
      expect(drained, isFalse);

      destroyed.complete();
      clock.flushMicrotasks();
      expect(drained, isTrue);
      expect(calls, 1);
    });
  });

  test(
    'a failed destruction still waits for the other pending destruction',
    () async {
      final queue = NativeDisposalQueue();
      final failed = Completer<void>();
      final slow = Completer<void>();
      final error = StateError('native destruction failed');
      queue.track(failed.future);
      queue.track(slow.future);
      var finished = false;
      final result = queue.drain().then<Object?>(
        (_) {
          finished = true;
          return null;
        },
        onError: (Object failure, StackTrace _) {
          finished = true;
          return failure;
        },
      );

      failed.completeError(error);
      await Future<void>.delayed(Duration.zero);
      expect(finished, isFalse);
      slow.complete();
      expect(await result, same(error));
      await expectLater(queue.drain(), throwsA(same(error)));
    },
  );

  test('a failure before the exit request stays observable', () async {
    final queue = NativeDisposalQueue();
    final failure = StateError('earlier native release failed');
    queue.track(Future<void>.error(failure));
    await Future<void>.delayed(Duration.zero);
    await expectLater(queue.drain(), throwsA(same(failure)));
  });

  test('concurrent drains include a destruction added while waiting', () async {
    final queue = NativeDisposalQueue();
    final first = Completer<void>();
    final second = Completer<void>();
    queue.track(first.future);
    var completions = 0;
    final drainA = queue.drain().then((_) => completions++);
    final drainB = queue.drain().then((_) => completions++);
    queue.track(second.future);
    first.complete();
    await Future<void>.delayed(Duration.zero);
    expect(completions, 0);
    second.complete();
    await Future.wait([drainA, drainB]);
    expect(completions, 2);
  });

  test(
    'public drain is harmless when no native player was initialized',
    () async {
      await MediaKit.waitForPendingDisposals();
    },
  );

  test(
    'failed rendering cleanup waits for other callbacks and propagates',
    () async {
      final player = _ReleaseTestPlayer();
      final remaining = Completer<void>();
      final failure = StateError('video rendering resources remain live');
      var secondStarted = false;
      var finished = false;
      player.release.add(() async => throw failure);
      player.release.add(() async {
        secondStarted = true;
        await remaining.future;
      });
      final result = player.dispose().then<Object?>(
        (_) {
          finished = true;
          return null;
        },
        onError: (Object error, StackTrace _) {
          finished = true;
          return error;
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(secondStarted, isTrue);
      expect(finished, isFalse);
      remaining.complete();
      expect(await result, same(failure));
    },
  );
}
