// ERI addition to media_kit 1.2.6. See ERI_PATCH.md for upstream provenance.
import 'dart:async';

/// Tracks the real completion of native destructions scheduled by dispose.
/// This does not change the scheduling or the normal Player.dispose contract.
class NativeDisposalQueue {
  static final shared = NativeDisposalQueue();

  final _pending = <Future<void>>{};
  final _failures = <({Object error, StackTrace stack})>[];

  void track(Future<void> destruction) {
    final settled = Completer<void>();
    _pending.add(settled.future);
    unawaited(destruction.then<void>((_) {
      _pending.remove(settled.future);
      settled.complete();
    }, onError: (Object error, StackTrace stack) {
      // Keep the failure observable even if it preceded the exit request.
      // Observe it here so delayed native disposal has no unhandled Future.
      _failures.add((error: error, stack: stack));
      _pending.remove(settled.future);
      settled.complete();
    }));
  }

  /// Call after blocking new players and awaiting every owner's dispose.
  /// Waits for all destructions, including any added while already draining.
  Future<void> drain() async {
    while (_pending.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_pending));
    }
    if (_failures.isNotEmpty) {
      final failure = _failures.first;
      Error.throwWithStackTrace(failure.error, failure.stack);
    }
  }
}
