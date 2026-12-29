import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/tv_extension_worker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lib = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  final skip = lib == null || !File(lib).existsSync()
      ? 'Set LIBQUICKJSC_TEST_PATH to the built bridge'
      : false;
  const limit = Duration(seconds: 5);

  test(
    'Los datos y las promesas cruzan el puente sin bloquear Flutter',
    () async {
      final source = TvExtensionWorker();
      addTearDown(source.close);
      source.onMessage('request', (args) async => 'ok ${args[0]}');
      await source.start();
      final init = await source.evaluate(
        'class Source { async search() { return await sendMessage("request","[42]"); } }',
        limit,
        bootstrap: true,
      );
      expect(init.isError, isFalse, reason: init.stringResult);
      final response = await source.evaluate('new Source().search()', limit);
      expect(response.stringResult, 'ok 42');
      final clock = Stopwatch()..start();
      final busy = source.evaluate('''(() => {
      const end = Date.now() + 500;
      while (Date.now() < end) {}
      return 'terminó';
    })()''', limit);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(clock.elapsedMilliseconds, lessThan(400));
      expect((await busy).stringResult, 'terminó');
      final error = await source.evaluate('throw new Error("prueba")', limit);
      expect(error.isError, isTrue);
    },
    skip: skip,
  );

  test('Una cancelación libera al mando e ignora respuestas tardías', () async {
    final source = TvExtensionWorker();
    addTearDown(source.close);
    final started = Completer<void>();
    final result = Completer<String>();
    source.onMessage('request', (args) {
      started.complete();
      return result.future;
    });
    await source.start();
    final waiting = source.evaluate('sendMessage("request","[]")', limit);
    final ended = expectLater(waiting, throwsA(isA<StateError>()));
    await started.future.timeout(limit);
    source.cancelPending(StateError('cancel'));
    await ended;
    await source.close();
    result.complete('obsoleto');
    final other = TvExtensionWorker();
    addTearDown(other.close);
    other.onMessage('request', (args) => 'nuevo');
    await other.start();
    final fresh = await other.evaluate('sendMessage("request","[]")', limit);
    expect(fresh.stringResult, 'nuevo');
  }, skip: skip);
}
