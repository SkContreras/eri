import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:jiruhub/data/services/discover_request_scheduler.dart';

/// Workers accept only application-defined computations with plain data.
/// Live runtimes, UI state, HTTP clients and cancellation objects stay here.
class ExtensionParsePool {
  ExtensionParsePool({
    int? workers,
    this.idle = const Duration(seconds: 15),
    this.deadline = const Duration(seconds: 8),
    this.maxQueued = 32,
  }) : scheduler = DiscoverRequestScheduler(
         concurrency: workers ?? (Platform.numberOfProcessors >= 4 ? 2 : 1),
         operationTimeout: deadline,
         queueTimeout: deadline,
       );

  static final shared = ExtensionParsePool();
  final Duration idle, deadline;
  final int maxQueued;
  final DiscoverRequestScheduler scheduler;
  final _workers = <_Worker>[];
  int get liveWorkers => _workers.where((w) => w.alive).length;

  Future<T> run<T>(
    Object owner,
    T Function() task, {
    DiscoverCancellation? cancellation,
  }) {
    if (scheduler.queuedCount >= maxQueued) {
      return Future.error(StateError('Extension parser queue is full'));
    }
    final caller =
        cancellation ?? DiscoverCancellation.current ?? DiscoverCancellation();
    // A runtime's timer registry must not own a worker shared by other VMs.
    final completion = Completer<T>();
    Zone.root.run(
      () => scheduler
          .schedule<T>(owner, caller, () async {
            final worker = _workers.firstWhere(
              (w) => !w.busy,
              orElse: () {
                final worker = _Worker();
                _workers.add(worker);
                return worker;
              },
            );
            return worker.run(
              task,
              idle,
              deadline,
              DiscoverCancellation.current!,
            );
          }, background: caller.background)
          .then(completion.complete, onError: completion.completeError),
    );
    return completion.future;
  }

  void release(int session) {
    for (final worker in _workers) {
      worker.clear(session);
    }
  }

  /// Allow shutdown from tests and application teardown without killing
  /// another extension's in-flight computation.
  void closeIdle() {
    for (final worker in _workers) {
      if (!worker.busy) worker.stop();
    }
  }
}

class _Worker {
  Isolate? _isolate;
  SendPort? _port;
  ReceivePort? _events;
  Completer<SendPort>? _started;
  Completer<Object?>? _result;
  Timer? _idle;
  bool busy = false;
  bool get alive => _isolate != null;

  Future<SendPort> _start() async {
    if (_port != null) return _port!;
    final started = _started = Completer<SendPort>();
    final events = _events = ReceivePort();
    events.listen((dynamic message) {
      if (!identical(events, _events)) return;
      if (message is SendPort) {
        _port = message;
        started.complete(message);
      } else if (message is (bool, Object?, String?)) {
        final result = _result;
        if (result == null || result.isCompleted) return;
        if (message.$1) {
          result.complete(message.$2);
        } else {
          result.completeError(message.$2!, StackTrace.fromString(message.$3!));
        }
      } else {
        stop();
      }
    });
    try {
      final isolate = await Isolate.spawn(
        _work,
        events.sendPort,
        onExit: events.sendPort,
        onError: events.sendPort,
        debugName: 'eri-parser',
      );
      if (!identical(_events, events)) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
      return await started.future;
    } catch (_) {
      events.close();
      _events = null;
      rethrow;
    }
  }

  Future<T> run<T>(
    T Function() task,
    Duration idle,
    Duration deadline,
    DiscoverCancellation cancellation,
  ) async {
    busy = true;
    _idle?.cancel();
    void Function()? detach;
    try {
      final port = await _start();
      cancellation.throwIfCancelled();
      final result = _result = Completer<Object?>();
      // A worker executes one synchronous task at a time. Cancelling that
      // task must release the slot even if parsing cannot yield cooperatively.
      port.send(task);
      detach = cancellation.onCancel((reason) {
        if (result.isCompleted) return;
        result.completeError(reason);
        stop();
      });
      final value = await result.future.timeout(
        deadline,
        onTimeout: () {
          stop();
          throw TimeoutException('Extension parser timed out', deadline);
        },
      );
      cancellation.throwIfCancelled();
      return value as T;
    } finally {
      detach?.call();
      _result = null;
      busy = false;
      if (alive) _idle = Timer(idle, stop);
    }
  }

  void clear(int id) => _port?.send(id);

  void stop() {
    _idle?.cancel();
    _events?.close();
    _events = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _port = null;
    final error = StateError('Extension parser exited');
    if (_started?.isCompleted == false) _started!.completeError(error);
    if (_result?.isCompleted == false) _result!.completeError(error);
    _started = null;
  }

  static void _work(SendPort host) {
    final input = ReceivePort();
    host.send(input.sendPort);
    input.listen((dynamic message) {
      if (message is int) {
        if (currentSession == message) {
          retained = null;
          currentSession = null;
        }
        return;
      }
      try {
        final value = (message as Object? Function())();
        host.send((true, value, null));
      } catch (error, stack) {
        try {
          host.send((false, error, stack.toString()));
        } catch (_) {
          host.send((
            false,
            StateError('Extension parser failed'),
            stack.toString(),
          ));
        }
      }
    });
  }

  // At most one request's DOM per worker, and never shared between requests.
  static int? currentSession;
  static Object? retained;
}

T sessionData<T extends Object>(int id, T Function() create) {
  if (_Worker.currentSession != id) {
    _Worker.retained = create();
    _Worker.currentSession = id;
  }
  return _Worker.retained! as T;
}
