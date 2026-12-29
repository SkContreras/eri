import 'dart:async';

class DiscoverCancelled implements Exception {
  const DiscoverCancelled();
  @override
  String toString() => 'Discover request superseded';
}

/// A generation or individual operation can be cancelled without waiting for JS.
class DiscoverCancellation {
  DiscoverCancellation({
    bool Function()? isCurrent,
    this.background = false,
    this.useDiscoveryLimits = true,
  }) : _isCurrent = isCurrent;

  /// Reader navigation uses the same cancellation queue with playback timeouts.
  final bool useDiscoveryLimits;

  /// Nested parsing inherits the priority of the request that produced it.
  final bool background;

  static final _zoneKey = Object();
  static DiscoverCancellation? get current =>
      Zone.current[_zoneKey] as DiscoverCancellation?;

  // Time spent waiting for a scheduler slot, before entering the VM queue.
  Duration _queueWait = Duration.zero;
  Duration get queueWait => _queueWait;
  Object? _reason;
  final bool Function()? _isCurrent;
  final _listeners = <void Function(Object)>{};
  bool get cancelled {
    // A queued operation may outlive its screen without an explicit event.
    // Check at execution boundaries instead of keeping a polling timer alive.
    if (_reason == null && _isCurrent?.call() == false) cancel();
    return _reason != null;
  }

  void throwIfCancelled() {
    if (cancelled) throw _reason!;
  }

  void Function() onCancel(void Function(Object) listener) {
    if (cancelled) {
      listener(_reason!);
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void cancel([Object reason = const DiscoverCancelled()]) {
    if (_reason != null) return;
    _reason = reason;
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final listener in listeners) {
      listener(reason);
    }
  }

  /// Cancel the underlying request on timeout without exhausting the parent's
  /// budget for other sources. A late completion cannot settle the result twice.
  static Future<T> runWithTimeout<T>(
    Future<T> Function() work, {
    required Duration timeout,
    required bool Function() isCurrent,
    required String label,
  }) async {
    final operation = DiscoverCancellation(isCurrent: isCurrent);
    final result = Completer<T>();
    final stop = operation.onCancel((reason) {
      if (!result.isCompleted) result.completeError(reason);
    });
    final detach = DiscoverCancellation.current?.onCancel(operation.cancel);
    final timer = Timer(
      timeout,
      () => operation.cancel(
        TimeoutException('$label timed out', timeout),
      ),
    );
    try {
      if (!operation.cancelled) {
        unawaited(
          Future<T>.sync(() => operation.run(work)).then(
            (value) {
              if (!result.isCompleted) result.complete(value);
            },
            onError: (Object error, StackTrace stack) {
              if (!result.isCompleted) result.completeError(error, stack);
            },
          ),
        );
      }
      return await result.future;
    } finally {
      timer.cancel();
      detach?.call();
      stop();
      operation.cancel('$label completed');
    }
  }

  T run<T>(T Function() work) => runZoned(work, zoneValues: {_zoneKey: this});
}

class _QueuedRequest {
  _QueuedRequest(this.key, this.start, this.background);
  final Object key;
  final bool background;
  final void Function() start;
}

/// Bound actual running work, not just futures observed by the UI. Cancelled
/// queued jobs never start; a running job retains its slot until it settles.
class DiscoverRequestScheduler {
  DiscoverRequestScheduler({
    int concurrency = 3,
    this.operationTimeout = const Duration(seconds: 15),
    this.queueTimeout = const Duration(seconds: 45),
  }) : assert(concurrency > 0), _concurrency = concurrency;

  static final shared = DiscoverRequestScheduler();
  int _concurrency;
  int get concurrency => _concurrency;

  /// A lower limit drains existing jobs normally. Never replace the scheduler
  /// while it is holding the exclusive slot for a running JS runtime.
  void setConcurrency(int limit) {
    if (limit < 1) throw ArgumentError.value(limit, 'limit');
    _concurrency = limit;
    _pump();
  }

  final Duration operationTimeout, queueTimeout;
  final _pending = <_QueuedRequest>[];
  final _active = Set<Object>.identity();
  int _backgroundActive=0;

  int get activeCount => _active.length;
  int get queuedCount => _pending.length;

  Future<T> schedule<T>(Object runtime, DiscoverCancellation generation,
      Future<T> Function() work,{bool background=false}) {
    if (generation.cancelled) return Future<T>.error(const DiscoverCancelled());
    final result = Completer<T>();
    final waiting = Stopwatch()..start();
    final operation = DiscoverCancellation(background: background);
    late final _QueuedRequest job;
    Timer? timer;
    void Function()? detach;

    void cleanup() {
      timer?.cancel();
      detach?.call();
      detach = null;
    }

    void cancel(Object reason) {
      if (result.isCompleted) return;
      operation.cancel(reason);
      cleanup();
      result.completeError(reason);
      if (_pending.remove(job)) _pump();
      // If already running, do not free the slot until the real future ends.
    }

    Future<void> execute() async {
      operation._queueWait = waiting.elapsed;
      timer?.cancel();
      timer = Timer(operationTimeout, () =>
          cancel(TimeoutException('Extension request timed out', operationTimeout)));
      try {
        // Cancellation listeners are invoked synchronously; a pump triggered
        // by one listener must not start another job of the cancelled parent.
        generation.throwIfCancelled();
        operation.throwIfCancelled();
        final value = await operation.run(work);
        if (!result.isCompleted) result.complete(value);
      } catch (error, stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      } finally {
        cleanup();
        _active.remove(runtime);
        if(background)_backgroundActive--;
        _pump();
      }
    }

    job = _QueuedRequest(runtime, () => unawaited(execute()),background);
    _pending.add(job);
    timer = Timer(queueTimeout, () =>
        cancel(TimeoutException('Extension queue timed out', queueTimeout)));
    detach = generation.onCancel(cancel);
    _pump();
    return result.future;
  }

  void _pump() {
    while (_active.length < concurrency) {
      var index = _pending.indexWhere((job) => !job.background&&!_active.contains(job.key));
      if(index<0&&_backgroundActive==0)index=_pending.indexWhere((job)=>!_active.contains(job.key));
      if (index < 0) return;
      final job = _pending.removeAt(index);
      _active.add(job.key);
      if(job.background)_backgroundActive++;
      job.start();
    }
  }
}

/// Every public operation on a single JS runtime shares one serial queue,
/// including non-Discover callers. Do not let a rejected job poison the queue.
class ExtensionOperationQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() work) async {
    final previous = _tail;
    final turn = Completer<void>();
    _tail = turn.future;
    await previous;
    try {
      DiscoverCancellation.current?.throwIfCancelled();
      return await work();
    } finally {
      turn.complete();
    }
  }
}
