import 'dart:async';
import 'dart:ffi';

import 'package:quickjs_engine/quickjs_engine.dart';

/// Owns the Dart callbacks that can outlive a native extension runtime.
/// The engine itself and its JavaScript/bridge behavior remain unchanged.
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

  ExtensionJavascriptRuntime._(this._engine, this._timers)
    : _engineId = _engine.getEngineInstanceId();

  final JavascriptRuntime _engine;
  final _RuntimeTimers _timers;
  final String _engineId;
  bool _closed = false;
  Future<void>? _closing;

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
              if (!_closed) reply.complete(value);
            },
            onError: (Object error, StackTrace stack) {
              if (!_closed) reply.completeError(error, stack);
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
