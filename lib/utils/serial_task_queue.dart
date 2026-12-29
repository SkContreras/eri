import 'dart:async';
import 'dart:collection';

/// A FIFO with no retained completed Future from an earlier session/zone.
/// A job occupies the slot until its actual Future settles (not its caller's
/// timeout). Each job starts in the zone where it was submitted.
class SerialTaskQueue {
  final _jobs = Queue<({Zone zone, Future<void> Function() run})>();
  bool _busy = false;

  /// Like a chained Future.then, run on the next microtask and deliver the
  /// result or error to the submitter. A caller's timeout leaves the slot
  /// occupied until the actual work finishes.
  Future<T> run<T>(Future<T> Function() operation) {
    final result = Completer<T>();
    enqueue(() async {
      try {
        result.complete(await Future<T>.microtask(operation));
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  /// A barrier for previously submitted work, including failed jobs.
  Future<void> get idle =>
      _busy ? run<void>(() async {}) : Future<void>.value();

  /// Fire-and-forget jobs start immediately when the queue is free.
  void enqueue(Future<void> Function() run) {
    _jobs.addLast((zone: Zone.current, run: run));
    _drain();
  }

  void _drain() {
    if (_busy || _jobs.isEmpty) return;
    _busy = true;
    final job = _jobs.removeFirst();
    job.zone.run(() {
      Future<void>.sync(job.run).then<void>(
        (_) => _done(),
        onError: (Object error, StackTrace stack) {
          // Individual operations handle their own errors; an unexpected
          // failure must not poison subsequent cleanup or search operations.
          _done();
        },
      );
    });
  }

  void _done() {
    _busy = false;
    _drain();
  }
}
