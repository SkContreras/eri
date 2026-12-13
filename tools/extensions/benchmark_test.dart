import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:quickjs_engine/quickjs_engine.dart' show JavascriptRuntime;

class _Settings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => 'Fixture';
}

// Linux reports aggregate user + kernel CPU time for the tester process.
// Include VM, GC, timers and worker threads. Use batches to reduce tick noise.
final int _hz = int.parse(
  (Process.runSync('getconf', ['CLK_TCK']).stdout as String).trim(),
);
int _cpuTicks() {
  final stat = File('/proc/self/stat').readAsStringSync();
  final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
  return int.parse(fields[11]) + int.parse(fields[12]);
}

Future<void> _measure(
  String name,
  Future<void> Function() run, {
  int count = 9,
}) async {
  await run();
  final before = _cpuTicks();
  final times = <int>[], gaps = <int>[];
  for (var i = 0; i < count; i++) {
    final clock = Stopwatch()..start();
    var previous = 0, largest = 0;
    void sample() {
      final now = clock.elapsedMicroseconds;
      final gap = now - previous;
      if (gap > largest) largest = gap;
      previous = now;
    }

    final timer = Timer.periodic(
      const Duration(milliseconds: 1),
      (_) => sample(),
    );
    try {
      await run();
      sample();
    } finally {
      timer.cancel();
    }
    times.add(clock.elapsedMicroseconds);
    gaps.add(largest);
  }
  final ticks = _cpuTicks() - before;
  times.sort();
  gaps.sort();
  stdout.writeln(
    'EXT $name median=${times[count ~/ 2]}us gap=${gaps[count ~/ 2]}us cpu=${(ticks * 1000 / _hz).round()}ms per $count',
  );
}

ExtensionService _service(String source, {String package = 'bench.test'}) =>
    ExtensionService.deferred(
      Extension(
        package: package,
        author: '',
        version: '1',
        lang: 'es',
        license: '',
        type: ExtensionType.bangumi,
        webSite: 'https://catalogue.example/',
        name: 'Test',
      ),
      script: source,
    );
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native extension engine comparison, synthetic pages only', () async {
    JiruHubStorage.settings = _Settings();
    final directory = await Directory.systemTemp.createTemp(
      'eri-extension-bench-',
    );
    await Isar.initializeIsarCore(
      libraries: {Abi.linuxX64: File('app/lib/libisar.so').absolute.path},
    );
    final db = JiruHubStorage.database = await Isar.open([
      ExtensionSettingSchema,
      JiruHubDetailSchema,
    ], directory: directory.path);
    const empty =
        'export default class extends Extension {\n async latest(){return [];}\n}';
    final cards = [
      for (var i = 0; i < 80; i++)
        '<article class="card"><a href="/item/$i"><h2>Series $i</h2><img src="/cover-$i.jpg"></a></article>',
    ].join();
    final html = '<html><body>$cards<!--${"x" * 128000}--></body></html>';
    final host = _service('''
export default class extends Extension {
  async latest(page) {
    const html = ${jsonEncode(html)};
    const result = [];
    for(let i=0;i<8;i++) {
      const selector=page===1 ? "article.card a h2" : 'a[href="/item/' + i + '"] h2';
      const row=this.querySelector(html, selector);
      result.push({title:await row.text,url:"/item/"+i});
    }
    return result;
  }
}
''');
    final plain = _service(empty);
    final template = await File(
      'assets/js/url_source_adapter.js',
    ).readAsString();
    final adapter = _service(
      template
          .replaceFirst('__ERI_SOURCE_URL__', '"https://catalogue.example/"')
          .replaceFirst('__ERI_SOURCE_NAME__', '"Test"'),
      package: 'urlsource.bench',
    );
    try {
      await _measure('cold', () async {
        final s = _service(empty);
        try {
          await s.ensureReady();
        } finally {
          await s.retire();
        }
      });
      await plain.ensureReady();
      await _measure('simple', () async {
        expect(await plain.latest(1), isEmpty);
      });
      await host.ensureReady();
      await _measure('selectors', () async {
        final rows = await host.latest(1);
        expect(rows, hasLength(8));
        expect(rows.last.title, 'Series 0');
      });
      await _measure('distinct', () async {
        final rows = await host.latest(2);
        expect(rows, hasLength(8));
        expect(rows.last.title, 'Series 7');
      });
      await adapter.ensureReady();
      final runtime = adapter.runtime;
      JavascriptRuntime
          .channelFunctionsRegistered[runtime.getEngineInstanceId()]!
          .remove('request');
      runtime.setupBridge('request', (dynamic args) async => html);
      await _measure('coldPage', () async {
        runtime.evaluate('${adapter.className}Instance._cache.clear();void 0');
        final rows = await adapter.latest(1);
        expect(rows.length, 80);
        expect(rows.last.title, 'Series 79');
      });
      await _measure('warmPage', () async {
        expect(await adapter.latest(1), hasLength(80));
      });
      final stats = runtime.evaluate('''(() => {
        const page=${adapter.className}Instance._cache.values().next().value.doc;
        return page.nodes ? page.nodes.length : 0;
      })()''');
      expect(stats.isError, isFalse);
      stdout.writeln(
        'EXT pageLength=${html.length} retainedNodes=${stats.stringResult}',
      );
    } finally {
      await plain.retire();
      await host.retire();
      await adapter.retire();
      await db.close();
      await directory.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
