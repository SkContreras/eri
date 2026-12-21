import 'dart:async';
import 'dart:isolate';

import 'package:flutter/services.dart' show rootBundle;
import 'package:quickjs_engine/extensions/xhr.dart';
import 'package:quickjs_engine/quickjs_engine.dart' show JsEvalResult;

import 'extension_javascript_runtime.dart';
import 'extension_libraries.dart';

/// QuickJS can spend seconds in one synchronous native call on a small ARM
/// CPU. Each TV source keeps its VM off the Flutter event loop. The host still
/// owns all Eri requests, settings, source permissions and cancellation.
class TvExtensionWorker {
  final _handlers = <String, dynamic Function(dynamic)>{};
  final _ready = Completer<SendPort>();
  final _exit = Completer<void>();
  final _events = ReceivePort();
  Completer<JsEvalResult>? _pending;
  SendPort? _port;
  bool _closed = false;
  bool _started = false;
  int _sequence = 0;

  void onMessage(String name, dynamic Function(dynamic) handler) {
    if (_started) throw StateError('The channel list is already fixed');
    _handlers[name] = handler;
  }

  Future<void> start() async {
    final libraries = await ExtensionLibraries.loadSources();
    final fetch = await rootBundle.loadString(
      'packages/quickjs_engine/assets/js/fetch.js',
    );
    if (_closed) throw StateError('Source closed');
    _started = true;
    _events.listen(_receive);
    final ready = _ready.future.timeout(const Duration(seconds: 10));
    try {
      await Isolate.spawn(
        _run,
        (_events.sendPort, _handlers.keys.toList(), libraries, fetch),
        onExit: _events.sendPort,
        onError: _events.sendPort,
        debugName: 'eri-tv-source',
      );
    } catch (error) {
      _finish();
    }
    _port = await ready;
    if (_closed) throw StateError('Source closed');
  }

  void _receive(dynamic event) {
    if (event is SendPort) {
      if (_closed) {
        event.send(null);
      } else if (!_ready.isCompleted) {
        _ready.complete(event);
      }
    } else if (event is (int, int, String, dynamic)) {
      unawaited(_dispatch(event));
    } else if (event is (int, String, bool)) {
      final pending = _pending;
      if (event.$1 == _sequence && pending != null && !pending.isCompleted) {
        pending.complete(JsEvalResult(event.$2, null, isError: event.$3));
      }
    } else {
      // Isolate error/exit. No stale callback can reach a replacement VM.
      _finish();
    }
  }

  Future<void> _dispatch((int, int, String, dynamic) request) async {
    final (sequence, id, name, args) = request;
    final callback = _handlers[name];
    if (_closed ||
        sequence != _sequence ||
        _pending == null ||
        callback == null)
      return;
    try {
      final value = await callback(args);
      if (!_closed) _port?.send((id, true, value));
    } catch (error) {
      if (!_closed) _port?.send((id, false, error.toString()));
    }
  }

  Future<JsEvalResult> evaluate(
    String code,
    Duration timeout, {
    bool bootstrap = false,
  }) async {
    if (_closed || _port == null) throw StateError('Source closed');
    if (_pending != null) throw StateError('Source is already in use');
    final result = _pending = Completer<JsEvalResult>();
    try {
      _port!.send((++_sequence, code, timeout, bootstrap));
      return await result.future.timeout(timeout);
    } finally {
      _pending = null;
    }
  }

  void cancelPending(Object reason) {
    final pending = _pending;
    if (pending != null && !pending.isCompleted) pending.completeError(reason);
    _closed = true;
    _port?.send(null);
  }

  void _finish() {
    final reason = StateError('Source stopped');
    if (!_ready.isCompleted) _ready.completeError(reason);
    cancelPending(reason);
    _handlers.clear();
    _events.close();
    if (!_exit.isCompleted) _exit.complete();
  }

  Future<void> close() async {
    cancelPending(StateError('Source closed'));
    if (!_started) {
      _events.close();
      _handlers.clear();
      return;
    }
    // Never kill a native VM in a C callback. It disposes itself on the next
    // turn of its own event loop, even if the UI has already moved on.
    await _exit.future.timeout(
      const Duration(milliseconds: 400),
      onTimeout: () {},
    );
  }

  static void _run(
    (SendPort, List<String>, Map<String, String>, String) setup,
  ) {
    final (host, channels, libraries, fetch) = setup;
    final inbox = ReceivePort();
    final vm = ExtensionJavascriptRuntime();
    final replies = <int, Completer<dynamic>>{};
    int sequence = 0, nextId = 0;
    bool closing = false;
    vm.run(() {
      vm.enableXhr();
      final loaded = vm.evaluate(fetch);
      if (loaded.isError) throw StateError('Could not prepare fetch');
      ExtensionLibraries.installSources(vm, libraries);
      for (final channel in channels) {
        vm.onMessage(channel, (dynamic args) {
          final id = ++nextId;
          final result = replies[id] = Completer<dynamic>();
          host.send((sequence, id, channel, args));
          return result.future;
        });
      }
    });

    Future<void> execute((int, String, Duration, bool) action) async {
      final (id, code, timeout, bootstrap) = action;
      sequence = id;
      try {
        final raw = vm.evaluate(code);
        final result = bootstrap || raw.isError
            ? raw
            : await vm.handlePromise(raw, timeout: timeout);
        if (!closing) host.send((id, result.stringResult, result.isError));
      } catch (error) {
        if (!closing) host.send((id, error.toString(), true));
      }
    }

    inbox.listen((dynamic message) async {
      if (message == null) {
        closing = true;
        inbox.close();
        await vm.close();
        Isolate.exit();
      } else if (message is (int, bool, dynamic)) {
        final reply = replies.remove(message.$1);
        if (message.$2) {
          reply?.complete(message.$3);
        } else {
          reply?.completeError(StateError(message.$3.toString()));
        }
      } else if (message is (int, String, Duration, bool)) {
        await execute(message);
      }
    });
    host.send(inbox.sendPort);
  }
}
