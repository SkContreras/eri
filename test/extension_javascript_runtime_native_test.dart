import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/extension_javascript_runtime.dart';

void main() {
  // quickjs_engine documents this override for tests outside a plugin build.
  final library = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  final nativeAvailable = library != null && File(library).existsSync();
  final nativeSkip = nativeAvailable
      ? false
      : 'Set LIBQUICKJSC_TEST_PATH to a built quickjs_engine bridge';

  test(
    'native runtime preserves arithmetic and asynchronous bridge results',
    () async {
      final runtime = ExtensionJavascriptRuntime();
      try {
        expect(runtime.evaluate('6 * 7').stringResult, '42');
        runtime.onMessage('echo', (args) async => args);
        final result = await runtime.handlePromise(
          runtime.evaluate('sendMessage("echo", JSON.stringify("ready"))'),
          timeout: const Duration(seconds: 2),
        );
        expect(result.stringResult, 'ready');
      } finally {
        await runtime.close();
      }
    },
    skip: nativeSkip,
  );

  test(
    'native rejected promises remain errors and the runtime can close',
    () async {
      final runtime = ExtensionJavascriptRuntime();
      try {
        await expectLater(
          runtime.handlePromise(
            runtime.evaluate('Promise.reject(new Error("native rejection"))'),
            timeout: const Duration(seconds: 2),
          ),
          throwsA(
            predicate((error) => error.toString().contains('native rejection')),
          ),
        );
      } finally {
        await runtime.close();
      }
    },
    skip: nativeSkip,
  );

  for (final fail in [false, true]) {
    test(
      'native close safely ignores a late ${fail ? "failed" : "successful"} host reply',
      () async {
        final runtime = ExtensionJavascriptRuntime();
        final pending = Completer<String>();
        runtime.onMessage('pending', (_) => pending.future);
        await expectLater(
          runtime.handlePromise(
            runtime.evaluate('sendMessage("pending", "[]")'),
            timeout: const Duration(milliseconds: 40),
          ),
          throwsA(isA<TimeoutException>()),
        );
        await runtime.close();
        if (fail) {
          pending.completeError(StateError('transport cancelled'));
        } else {
          pending.complete('late reply');
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(runtime.evaluate('6 * 7').isError, isTrue);
      },
      skip: nativeSkip,
    );
  }

  test('native close cancels JavaScript timeout callbacks', () async {
    final runtime = ExtensionJavascriptRuntime();
    var callbacks = 0;
    runtime.onMessage('later', (_) => callbacks++);
    runtime.evaluate('setTimeout(() => sendMessage("later", "[]"), 10)');
    await runtime.close();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(callbacks, 0);
  }, skip: nativeSkip);
}
