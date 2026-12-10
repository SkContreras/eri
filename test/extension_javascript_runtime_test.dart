import 'dart:async';
import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/extension_javascript_runtime.dart';
import 'package:quickjs_engine/quickjs_engine.dart';

class _Engine extends JavascriptRuntime {
  _Engine() {
    JavascriptRuntime.channelFunctionsRegistered[getEngineInstanceId()] = {};
  }

  final callbacks = <String, Function>{};
  final events = <String>[];
  int evaluations = 0, jobs = 0, disposals = 0;
  void Function()? onJob;

  dynamic message(String channel, [dynamic args]) =>
      Function.apply(callbacks[channel]!, [args]);

  @override
  bool setupBridge(String channelName, void Function(dynamic args) fn) {
    callbacks[channelName] = fn;
    return true;
  }

  @override
  JsEvalResult evaluate(String code, {String? sourceUrl}) {
    if (disposals != 0) throw StateError('Native evaluation after dispose');
    evaluations++;
    return JsEvalResult(code, code);
  }

  @override
  Future<JsEvalResult> evaluateAsync(String code, {String? sourceUrl}) async =>
      evaluate(code, sourceUrl: sourceUrl);

  @override
  int executePendingJob() {
    if (disposals != 0) throw StateError('Native job after dispose');
    jobs++;
    onJob?.call();
    return 0;
  }

  @override
  void dispose() {
    disposals++;
    events.add('dispose');
  }

  @override
  String getEngineInstanceId() => hashCode.toString();
  @override
  void initChannelFunctions() {}
  @override
  void setInspectable(bool inspectable) {}
  @override
  JsEvalResult callFunction(Pointer<NativeType> fn, Pointer<NativeType> obj) =>
      throw UnimplementedError();
  @override
  T? convertValue<T>(JsEvalResult value) => value.rawResult as T?;
  @override
  String jsonStringify(JsEvalResult value) => value.stringResult;
}

JsEvalResult _promise(Future<dynamic> future) =>
    JsEvalResult(future.toString(), future);

void main() {
  test(
    'active bridge preserves synchronous values, asynchronous results and errors',
    () async {
      final engine = _Engine();
      final runtime = ExtensionJavascriptRuntime(create: () => engine);
      runtime.onMessage('sync', (args) => args);
      runtime.onMessage('async', (args) async => args);
      runtime.onMessage(
        'error',
        (_) async => throw StateError('source failed'),
      );
      final value = {'same': 'value'};

      expect(engine.message('sync', value), same(value));
      expect(await engine.message('async', value), same(value));
      await expectLater(engine.message('error'), throwsStateError);
      expect(
        (await runtime.handlePromise(
          _promise(Future.value('ready')),
        )).stringResult,
        'ready',
      );
      await runtime.close();
      expect(engine.disposals, 1);
    },
  );

  testWidgets(
    'close cancels owned timers and prevents late evaluation from reopening a VM',
    (tester) async {
      final engine = _Engine();
      final runtime = ExtensionJavascriptRuntime(create: () => engine);
      var ticks = 0;
      runtime.run(() {
        Timer.periodic(const Duration(milliseconds: 10), (_) => ticks++);
        Timer(const Duration(seconds: 1), () => engine.evaluate('timeout'));
      });
      await tester.pump(const Duration(milliseconds: 30));
      expect(ticks, greaterThan(0));
      final before = ticks;
      final closed = runtime.close();
      await tester.pump(Duration.zero);
      await closed;
      await tester.pump(const Duration(seconds: 2));

      expect(ticks, before);
      expect(engine.evaluations, 0);
      expect(runtime.evaluate('late XHR').isError, isTrue);
      expect((await runtime.evaluateAsync('late async')).isError, isTrue);
      expect(runtime.executePendingJob(), 0);
      expect(engine.evaluations, 0);
      expect(
        JavascriptRuntime.channelFunctionsRegistered,
        isNot(contains(engine.getEngineInstanceId())),
      );
      await runtime.close();
      expect(engine.disposals, 1);
    },
  );

  testWidgets(
    'closed bridge drops late host replies and consumes their late errors',
    (tester) async {
      final engine = _Engine();
      final runtime = ExtensionJavascriptRuntime(create: () => engine);
      final success = Completer<String>(), failure = Completer<String>();
      runtime.onMessage('success', (_) => success.future);
      runtime.onMessage('failure', (_) => failure.future);
      var replies = 0;
      for (final channel in ['success', 'failure']) {
        final reply = engine.message(channel) as Future;
        unawaited(
          reply.then<void>((_) => replies++, onError: (_) => replies++),
        );
      }
      final closed = runtime.close();
      await tester.pump(Duration.zero);
      await closed;
      success.complete('late');
      failure.completeError(StateError('cancelled transport'));
      await tester.pump(Duration.zero);
      expect(replies, 0);
      expect(engine.disposals, 1);
    },
  );

  testWidgets(
    'already completed host replies release references before native disposal',
    (tester) async {
      final engine = _Engine();
      final runtime = ExtensionJavascriptRuntime(create: () => engine);
      final pending = Completer<String>.sync();
      runtime.onMessage('response', (_) => pending.future);
      final reply = engine.message('response') as Future;
      var disposedDuringReply = false;
      unawaited(
        reply
            .then<void>((_) {
              disposedDuringReply = engine.disposals != 0;
              engine.events.add('reply');
            })
            .whenComplete(() => engine.events.add('free')),
      );
      pending.complete('ready');
      final closed = runtime.close();
      await tester.pump(Duration.zero);
      await closed;
      expect(disposedDuringReply, isFalse);
      expect(engine.events, ['reply', 'free', 'dispose']);
    },
  );

  testWidgets(
    'a timed out promise stops polling without swallowing the timeout',
    (tester) async {
      final engine = _Engine();
      final runtime = ExtensionJavascriptRuntime(create: () => engine);
      final pending = Completer<String>();
      final handled = expectLater(
        runtime.handlePromise(
          _promise(pending.future),
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );
      await tester.pump(const Duration(milliseconds: 60));
      await handled;
      final jobs = engine.jobs;
      expect(jobs, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 200));
      expect(engine.jobs, jobs);
      pending.complete('late');
      await tester.pump(Duration.zero);
      final closed = runtime.close();
      await tester.pump(Duration.zero);
      await closed;
    },
  );

  testWidgets(
    'a rejected promise stops polling and forwards the original error',
    (tester) async {
      final engine = _Engine();
      final runtime = ExtensionJavascriptRuntime(create: () => engine);
      final pending = Completer<String>();
      final failure = StateError('extension rejected');
      final handled = expectLater(
        runtime.handlePromise(_promise(pending.future)),
        throwsA(same(failure)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      pending.completeError(failure);
      await tester.pump(Duration.zero);
      await handled;
      final jobs = engine.jobs;
      await tester.pump(const Duration(milliseconds: 100));
      expect(engine.jobs, jobs);
      final closed = runtime.close();
      await tester.pump(Duration.zero);
      await closed;
    },
  );

  testWidgets(
    'finishing a promise preserves timers scheduled by the extension',
    (tester) async {
      final engine = _Engine();
      final runtime = ExtensionJavascriptRuntime(create: () => engine);
      final pending = Completer<String>();
      var callbacks = 0;
      engine.onJob = () {
        engine.onJob = null;
        Timer(const Duration(milliseconds: 100), () => callbacks++);
        pending.complete('ready');
      };
      final handled = runtime.handlePromise(_promise(pending.future));
      await tester.pump(const Duration(milliseconds: 20));
      expect((await handled).stringResult, 'ready');
      await tester.pump(const Duration(milliseconds: 150));
      expect(callbacks, 1);
      final closed = runtime.close();
      await tester.pump(Duration.zero);
      await closed;
    },
  );
}
