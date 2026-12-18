import 'dart:async';
import 'dart:ffi';

import 'package:quickjs_engine/quickjs_engine.dart';

/// Owns the Dart callbacks that can outlive a native extension runtime.
/// Drain QuickJS jobs on ready events instead of waiting for each poll.
class ExtensionJavascriptRuntime extends JavascriptRuntime {
  factory ExtensionJavascriptRuntime({JavascriptRuntime Function()? create}) {
    final timers = _RuntimeTimers();
    try {
      final engine = timers.run(
        create ?? () => getJavascriptRuntime(xhr: false),
      );
      return ExtensionJavascriptRuntime._(engine, timers);
    } catch (_) {
      timers.cancel();
      rethrow;
    }
  }

  factory ExtensionJavascriptRuntime.imported() => ExtensionJavascriptRuntime(
    create: () => QuickJsRuntime2(memoryLimit: 64 * 1024 * 1024)
      ..enableHandlePromises(),
  );

  ExtensionJavascriptRuntime._(this._engine, this._timers)
    : _engineId = _engine.getEngineInstanceId();

  final JavascriptRuntime _engine;
  final _RuntimeTimers _timers;
  final String _engineId;
  bool _closed = false;
  Future<void>? _closing;
  bool _pumpScheduled = false;
  final _waiting = <Completer<JsEvalResult>>{};
  Object? _abort;
  int _replies = 0;

  // Only for a VM that is being discarded. No abandoned JS continuation
  // may run during the next request.
  void cancelPending(Object reason) {
    _abort ??= reason;
    for (final result in _waiting) {
      if (!result.isCompleted) result.completeError(reason);
    }
  }

  // QuickJS converts a Dart Future to a JS promise in a .then callback.
  // Wait until that callback has unwound. Calling the VM inside its own
  // native callback would re-enter the bridge.
  void _notifyReady() {
    if (_closed || _waiting.isEmpty || _abort != null || _pumpScheduled) return;
    _pumpScheduled = true;
    void pump() {
      _pumpScheduled = false;
      if (!_closed && _abort == null && _waiting.isNotEmpty) {
        executePendingJob();
      }
    }

    // Leave an event-loop turn for cancellation and input on long chains.
    if (++_replies >= 8) {
      _replies = 0;
      Timer.run(pump);
    } else {
      scheduleMicrotask(pump);
    }
  }

  T run<T>(T Function() work) => _timers.run(work);

  JsEvalResult get _inactive =>
      JsEvalResult('The extension is inactive.', null, isError: true);

  @override
  Map<String, dynamic> get localContext => _engine.localContext;
  @override
  set localContext(Map<String, dynamic> value) => _engine.localContext = value;
  @override
  Map<String, dynamic> get dartContext => _engine.dartContext;
  @override
  set dartContext(Map<String, dynamic> value) => _engine.dartContext = value;

  @override
  JsEvalResult evaluate(String code, {String? sourceUrl}) => _closed
      ? _inactive
      : run(() => _engine.evaluate(code, sourceUrl: sourceUrl));

  @override
  Future<JsEvalResult> evaluateAsync(String code, {String? sourceUrl}) =>
      _closed
      ? Future.value(_inactive)
      : run(() => _engine.evaluateAsync(code, sourceUrl: sourceUrl));

  @override
  JsEvalResult callFunction(Pointer<NativeType> fn, Pointer<NativeType> obj) =>
      _closed ? _inactive : run(() => _engine.callFunction(fn, obj));

  @override
  T? convertValue<T>(JsEvalResult value) =>
      _closed ? null : run(() => _engine.convertValue<T>(value));

  @override
  String jsonStringify(JsEvalResult value) =>
      _closed ? 'null' : run(() => _engine.jsonStringify(value));

  @override
  int executePendingJob() => _closed ? 0 : run(_engine.executePendingJob);

  @override
  String getEngineInstanceId() => _engineId;

  @override
  void initChannelFunctions() {
    if (!_closed) run(_engine.initChannelFunctions);
  }

  @override
  void setInspectable(bool inspectable) {
    if (!_closed) run(() => _engine.setInspectable(inspectable));
  }

  @override
  bool setupBridge(String channelName, void Function(dynamic args) fn) {
    if (_closed) return false;
    dynamic dispatch(dynamic args) {
      if (_closed) return null;
      return run<dynamic>(() {
        final result = Function.apply(fn, [args]);
        if (result is! Future) return result;
        final reply = Completer<dynamic>();
        unawaited(
          result.then<void>(
            (value) {
              if (!_closed) {
                reply.complete(value);
                _notifyReady();
              }
            },
            onError: (Object error, StackTrace stack) {
              if (!_closed) {
                reply.completeError(error, stack);
                _notifyReady();
              }
            },
          ),
        );
        // An already closed VM has no receiver. Do not resolve its native
        // promise; the pending reply becomes collectable with the callback.
        return reply.future;
      });
    }

    return _engine.setupBridge(channelName, dispatch);
  }

  Future<JsEvalResult> handlePromise(
    JsEvalResult value, {
    Duration? timeout,
  }) async {
    if (_closed) return _inactive;
    final pending = value.rawResult;
    if (pending is Future<dynamic>) {
      final waiter = Completer<JsEvalResult>();
      _waiting.add(waiter);
      // Handle host timers and fetch callbacks outside setupBridge as well.
      // Back off while waiting on slow I/O. Normal calls need no timer tick.
      Timer? fallback;
      var interval = 20;
      void arm() {
        fallback = Timer(Duration(milliseconds: interval), () {
          if (_closed) return;
          executePendingJob();
          if (interval < 160) interval *= 2;
          arm();
        });
      }

      try {
        unawaited(
          pending.then<void>(
            (dynamic data) {
              if (!waiter.isCompleted) {
                waiter.complete(JsEvalResult('$data', pending));
              }
            },
            onError: (Object error, StackTrace trace) {
              if (!waiter.isCompleted) waiter.completeError(error, trace);
            },
          ),
        );
        if (_abort != null) waiter.completeError(_abort!);
        final result = waiter.future;
        _notifyReady();
        arm();
        return await (timeout == null ? result : result.timeout(timeout));
      } finally {
        fallback?.cancel();
        _waiting.remove(waiter);
        if (_waiting.isEmpty) _replies = 0;
      }
    }
    final polling = run(_RuntimeTimers.new);
    try {
      return await polling.run(
        () => HandlePromises(this).handlePromise(value, timeout: timeout),
      );
    } finally {
      // quickjs_engine leaves its polling timer alive after a timeout or a
      // rejected Future. Cancel just that polling, preserving extension timers.
      polling.cancel();
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    cancelPending(StateError("The extension is inactive."));
    _timers.cancel();
    // Drain replies that completed just before close. The engine's .then /
    // .whenComplete callbacks must release their JS references before dispose.
    await _timers.drainCallbacks();
    try {
      _engine.dispose();
    } finally {
      JavascriptRuntime.channelFunctionsRegistered.remove(_engineId);
      _engine.localContext.clear();
      _engine.dartContext.clear();
    }
  }

  @override
  void dispose() => unawaited(close());
}

class _RuntimeTimers {
  _RuntimeTimers() : _parent = Zone.current {
    _zone = _parent.fork(
      specification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final owned = _OwnedTimer(_timers.remove);
          _timers.add(owned);
          owned.timer = parent.createTimer(zone, duration, () {
            _timers.remove(owned);
            if (!_closed) callback();
          });
          if (_closed) owned.cancel();
          return owned;
        },
        createPeriodicTimer: (self, parent, zone, duration, callback) {
          final owned = _OwnedTimer(_timers.remove);
          _timers.add(owned);
          owned.timer = parent.createPeriodicTimer(zone, duration, (_) {
            if (!_closed) callback(owned);
          });
          if (_closed) owned.cancel();
          return owned;
        },
      ),
    );
  }

  final Zone _parent;
  late final Zone _zone;
  final _timers = <_OwnedTimer>{};
  bool _closed = false;

  T run<T>(T Function() work) => _zone.run(work);

  Future<void> drainCallbacks() => _parent.run(() => Future<void>(() {}));

  void cancel() {
    _closed = true;
    for (final timer in _timers.toList()) {
      timer.cancel();
    }
  }
}

class _OwnedTimer implements Timer {
  _OwnedTimer(this._remove);
  final void Function(_OwnedTimer) _remove;
  late final Timer timer;

  @override
  void cancel() {
    timer.cancel();
    _remove(this);
  }

  @override
  bool get isActive => timer.isActive;
  @override
  int get tick => timer.tick;
}
