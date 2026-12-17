import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';
import 'package:jiruhub/data/services/extension_javascript_runtime.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/extension_setting.dart';
import 'package:jiruhub/models/jiruhub_detail.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/utils/custom_source.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/extension_updates.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:quickjs_engine/quickjs_engine.dart' show JavascriptRuntime;

class _FixtureSettings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => switch (key) {
    SettingKey.androidWebviewUA ||
    SettingKey.windowsWebviewUA => 'NativeSourceFixture/1.0',
    _ => defaultValue,
  };
}

const _source =
    'https://catalogue.example/library/'
    '?note=%22quoted%22&literal=__ERI_SOURCE_NAME__';
const _name = 'Native "quoted" \\source __ERI_SOURCE_URL__';
const _series = 'https://catalogue.example/series/river/';
const _episode = '${_series}episode-1';
const _media = 'https://cdn.example/public/river.mp4?quality=720';

const _pages = <String, String>{
  _source: '''
    <!doctype html><html><head><title>Public catalogue</title></head><body>
      <nav><a href="/login">Log in</a></nav>
      <article class="card"><a href="/series/river/">
        <img src="//images.example/river.jpg"><h2>River &amp; Forest</h2>
      </a></article>
      <script>globalThis.remoteScriptExecuted = true;</script>
    </body></html>
  ''',
  _series: '''
    <html><body><h1>River &amp; Forest</h1>
      <div class="poster"><img src="/covers/river.jpg"></div>
      <p class="synopsis">A public journey through forests and rivers.</p>
      <div class="episodes"><a href="./episode-1">Episode 1: Arrival</a></div>
    </body></html>
  ''',
  _episode:
      '''
    <html><body><h1>Episode 1: Arrival</h1>
      <video controls><source src="$_media" type="video/mp4"></video>
    </body></html>
  ''',
};

Future<UrlSourceImport> _generatedSource({
  String address = _source,
  String name = _name,
}) => UrlSourceImporter(
  // This test exercises generated script/runtime behavior. Network preflight
  // and installation have their own tests, so preparation uses a neutral item.
  probe: (_, _, _) async => [
    ExtensionListItem(title: 'River & Forest', url: _series),
  ],
).prepare(address, name: name);

Future<Object?> _jsonCall(
  ExtensionJavascriptRuntime runtime,
  String expression,
) async {
  final result = await runtime.handlePromise(
    runtime.evaluate('(async () => JSON.stringify(await ($expression)))()'),
    timeout: const Duration(seconds: 5),
  );
  expect(result.isError, isFalse, reason: result.stringResult);
  return jsonDecode(result.stringResult);
}

Map<String, dynamic> _requestOptions(dynamic value) {
  final options = Map<String, dynamic>.from(value as Map);
  expect(options['publicSource'], isTrue);
  expect(options['timeoutMs'], 8000);
  final headers = Map<String, dynamic>.from(options['headers'] as Map);
  expect(headers['Accept'], 'text/html,application/xhtml+xml');
  expect(headers['Referer'], _source);
  expect(headers.containsKey('Cookie'), isFalse);
  return options;
}

void _replaceRequestBridge(
  ExtensionJavascriptRuntime runtime,
  Future<String> Function(dynamic) fixture,
) {
  // QuickJS refuses duplicate bridge registration. Remove this runtime's
  // production callback first, then retain the wrapper's normal lifetime guard.
  final callbacks = JavascriptRuntime
      .channelFunctionsRegistered[runtime.getEngineInstanceId()]!;
  expect(callbacks.remove('request'), isNotNull);
  expect(runtime.setupBridge('request', fixture), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Match the optional native-runtime gate used by the existing engine tests.
  final library = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  final nativeAvailable = library != null && File(library).existsSync();
  final nativeSkip = nativeAvailable
      ? false
      : 'Set LIBQUICKJSC_TEST_PATH to a built quickjs_engine bridge';
  final isarLibrary = File('${Directory.current.path}/app/lib/libisar.so');
  final serviceAvailable =
      nativeAvailable &&
      Platform.isLinux &&
      Abi.current() == Abi.linuxX64 &&
      isarLibrary.existsSync();
  final serviceSkip = !nativeAvailable
      ? nativeSkip
      : serviceAvailable
      ? false
      : 'The real ExtensionService fixture also needs the bundled Linux x64 Isar core';
  Directory? directory;

  setUpAll(() async {
    JiruHubStorage.settings = _FixtureSettings();
    if (nativeAvailable) {
      directory = await Directory.systemTemp.createTemp('url-source-runtime-');
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: directory,
        cacheDirectory: directory,
      );
    }
    if (serviceAvailable) {
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: isarLibrary.absolute.path},
      );
      JiruHubStorage.database = await Isar.open(
        [ExtensionSettingSchema, JiruHubDetailSchema],
        directory: directory!.path,
        name: 'url-source-runtime',
      );
    }
  });

  tearDownAll(() async {
    if (directory != null) {
      if (serviceAvailable) await JiruHubStorage.database.close(deleteFromDisk: true);
      await directory!.delete(recursive: true);
    }
  });

  test('custom reader uses the live template and edited methods in QuickJS', () async {
    final draft = await UrlSourceImporter(probe: (_, _, _) async => [
      ExtensionListItem(title: 'Fixture', url: _series),
    ]).prepare(_source, name: _name, customCode: customSourceTemplate);
    final service = ExtensionService.deferred(
      ExtensionUtils.parseExtension(draft.script), script: draft.script,
    );
    addTearDown(service.retire);
    await service.ensureReady();
    _replaceRequestBridge(service.runtime, (dynamic args) async {
      final request = args as List;
      _requestOptions(request[1]);
      return _pages[request[0]]!;
    });
    final items = await service.probeUrlCatalog(custom: true);
    expect(items.single.title, 'River & Forest');
    final details = await service.detail(items.single.url);
    final watch = await service.watch(details.episodes!.single.urls.single.url)
        as ExtensionBangumiWatch;
    expect(watch.url, _media);

    // A known domain must still run the author's code. No real HTTP is needed.
    const address = 'https://animeyt.cc/';
    final code = customSourceTemplate
        .replaceFirst('return this.reader.latest(page);',
            'return [{title: "Custom", url: sourceUrl}];')
        .replaceFirst('return this.reader.detail(url);',
            'return {title: "Custom", episodes: [{title: "Season 1", urls: [{name: "One", url}]}]};');
    const importer = UrlSourceImporter();
    final edited = await importer.prepare(address, customCode: code);
    expect(edited.itemCount, 1);
    expect(edited.script, contains(code));
    final replay = ExtensionService.deferred(
      ExtensionUtils.parseExtension(edited.script), script: edited.script,
    );
    addTearDown(replay.retire);
    expect((await replay.latest(1)).single.title, 'Custom');
    for (final broken in [
      code.replaceFirst('async watch', 'async missing'),
      code.replaceFirst('async latest', 'async !latest'),
    ]) {
      await expectLater(importer.prepare(address, customCode: broken),
          throwsA(isA<UrlSourceImportException>().having(
            (e) => e.code, 'code', 'invalid_code')));
    }
    await expectLater(
      importer.prepare(address, customCode: code.replaceFirst(
          'async latest(page) {', 'async latest(page) { throw new Error("Missing card");')),
      throwsA(isA<UrlSourceImportException>().having(
          (e) => e.diagnostic, 'diagnostic', 'Error: Missing card')),
    );
    await expectLater(
      importer.prepare(address, customCode: code.replaceFirst(
          'episodes: [{title: "Season 1", urls: [{name: "One", url}]}]', 'episodes: []')),
      throwsA(isA<UrlSourceImportException>().having(
          (e) => e.code, 'code', 'no_episodes')),
    );
  }, skip: serviceSkip);

  test('older Cuevana keeps its catalogue and recovers failed details in QuickJS', () async {
    final script = buildUrlSourceScript('https://cuevana3n.pro/', name: 'Cuevana 3')
        .replaceFirst('@author ERI', '@author サメeri');
    final hook = await cuevanaDetailFallback(ExtensionUtils.parseExtension(script));
    expect(hook, isNotEmpty);
    final runtime = ExtensionJavascriptRuntime();
    try {
      final loaded = runtime.evaluate('''
        class Extension {
          async request() {
            return '<h1>River</h1><div class="tabs-video"><button class="video-play"></button></div>';
          }
        }
        var instance = {
          latest() { return ['original']; },
          async detail() { throw Error('old parser'); },
          async watch() { throw Error('old player'); }
        };
        ((original) => { $hook })(instance);
      ''');
      expect(loaded.isError, isFalse, reason: loaded.stringResult);
      expect(await _jsonCall(runtime, 'instance.latest()'), ['original']);
      final restored = await _jsonCall(runtime, 'instance.watch("/serie/river/episodio-1x2")') as Map;
      expect(restored['url'], 'https://cuevana3n.pro/serie/river/episodio-1x2');
      final detail = await _jsonCall(runtime, 'instance.detail("/pelicula/river")') as Map;
      expect(detail['title'], 'River');
      expect(detail['episodes'], hasLength(1));
      final watch = await _jsonCall(runtime, 'instance.watch("/pelicula/river")') as Map;
      expect(watch['url'], 'https://cuevana3n.pro/pelicula/river');
    } finally {
      await runtime.close();
    }
  }, skip: nativeSkip);

  test(
    'generated catalogue runs in native QuickJS without DOMParser or URL',
    () async {
      final imported = await _generatedSource();
      final runtime = ExtensionJavascriptRuntime();
      final requests = <String>[];
      try {
        runtime.onMessage('fixtureRequest', (dynamic args) async {
          final list = args as List;
          expect(list[0], '');
          final options = _requestOptions(list[1]);
          final headers = Map<String, dynamic>.from(options['headers'] as Map);
          final address = headers['Miru-Url'] as String;
          expect(
            _pages.containsKey(address),
            isTrue,
            reason: 'Unexpected fixture request: $address',
          );
          requests.add(address);
          return _pages[address]!;
        });
        final script = imported.script.replaceFirst(
          'export default class extends Extension',
          'class GeneratedSource extends Extension',
        );
        final initialized = runtime.evaluate('''
          globalThis.DOMParser = undefined;
          globalThis.URL = undefined;
          class Extension {
            async request(url, options) {
              return await sendMessage('fixtureRequest', JSON.stringify([url, options]));
            }
          }
          $script
          var sourceInstance = new GeneratedSource();
        ''');
        expect(initialized.isError, isFalse, reason: initialized.stringResult);

        final catalogue =
            await _jsonCall(runtime, 'sourceInstance.latest(1)') as List;
        expect(catalogue, [
          {
            'title': 'River & Forest',
            'url': _series,
            'cover': 'https://images.example/river.jpg',
          },
        ]);
        final detail =
            await _jsonCall(
                  runtime,
                  'sourceInstance.detail(${jsonEncode(_series)})',
                )
                as Map;
        expect(detail['title'], 'River & Forest');
        expect(detail['desc'], 'A public journey through forests and rivers.');
        expect((detail['episodes'] as List).single['urls'], [
          {'name': 'Episode 1: Arrival', 'url': _episode},
        ]);
        expect(
          await _jsonCall(
            runtime,
            'sourceInstance.watch(${jsonEncode(_episode)})',
          ),
          {
            'type': 'mp4',
            'url': _media,
            'headers': {'Referer': _episode},
          },
        );
        expect(await _jsonCall(runtime, '({sourceUrl, sourceName})'), {
          'sourceUrl': _source,
          'sourceName': _name,
        });
        expect(
          runtime.evaluate('typeof remoteScriptExecuted').stringResult,
          'undefined',
        );
        expect(requests, [_source, _series, _episode]);
      } finally {
        await runtime.close();
      }
    },
    skip: nativeSkip,
  );

  test(
    'real ExtensionService preserves escaped metadata and publicSource through catalogue detail and watch',
    () async {
      final imported = await _generatedSource();
      final metadata = ExtensionUtils.parseExtension(imported.script);
      final service = ExtensionService.deferred(
        metadata,
        script: imported.script,
      );
      final requests = <String>[];
      try {
        await service.ensureReady();
        expect(service.isinit, isTrue);
        expect(
          await _jsonCall(service.runtime, '''({
          sourceUrl, sourceName,
          runtimeName: ${service.className}Instance.name,
          runtimePackage: ${service.className}Instance.package
        })'''),
          {
            'sourceUrl': _source,
            'sourceName': _name,
            'runtimeName': _name,
            'runtimePackage': imported.package,
          },
        );
        // Keep the production Extension.request and bootstrap. Substitute only
        // its host callback so no DNS, cookies, or external requests are used.
        _replaceRequestBridge(service.runtime, (dynamic args) async {
          final list = args as List;
          final address = list[0] as String;
          final options = _requestOptions(list[1]);
          expect(options['method'], 'get');
          expect(
            _pages.containsKey(address),
            isTrue,
            reason: 'Unexpected fixture request: $address',
          );
          requests.add(address);
          return _pages[address]!;
        });

        final catalogue = await service.probeUrlCatalog();
        expect(requests, [_source, _series]);
        expect(catalogue.single.title, 'River & Forest');
        expect(catalogue.single.url, _series);
        expect(catalogue.single.cover, 'https://images.example/river.jpg');
        final detail = await service.detail(catalogue.single.url);
        expect(detail.title, 'River & Forest');
        expect(detail.cover, 'https://catalogue.example/covers/river.jpg');
        expect(detail.desc, 'A public journey through forests and rivers.');
        final episode = detail.episodes!.single.urls.single;
        expect(episode.name, 'Episode 1: Arrival');
        expect(episode.url, _episode);
        final watched =
            await service.watch(episode.url) as ExtensionBangumiWatch;
        expect(watched.type, ExtensionWatchBangumiType.mp4);
        expect(watched.url, _media);
        expect(watched.headers, {'Referer': _episode});
        expect(
          service.runtime.evaluate('typeof remoteScriptExecuted').stringResult,
          'undefined',
        );
        expect(requests, [_source, _series, _episode]);
      } finally {
        await service.retire();
      }
    },
    skip: serviceSkip,
  );

  test(
    'fresh runtime reopens a CDN episode from its own saved detail',
    () async {
      final imported = await _generatedSource();
      final metadata = ExtensionUtils.parseExtension(imported.script);
      final first = ExtensionService.deferred(
        metadata,
        script: imported.script,
      );
      try {
        await first.ensureReady();
        _replaceRequestBridge(
          first.runtime,
          (_) async =>
              '<h1>River</h1><a class="episode" href="$_media">Episode 1</a>',
        );
        final detail = await first.detail(_series);
        expect(detail.episodes!.single.urls.single.url, _media);
        await DatabaseService.putJiruHubDetail(
          imported.package,
          _series,
          detail,
        );
      } finally {
        await first.retire();
      }
      final fresh = ExtensionService.deferred(
        metadata,
        script: imported.script,
      );
      try {
        final watch =
            await fresh.watchForDownload(_media) as ExtensionBangumiWatch;
        expect(watch.url, _media);
        expect(watch.headers!['Referer'], _series);
        expect(
          await DatabaseService.savedEpisodePage('another.source', _media),
          isNull,
        );
      } finally {
        await fresh.retire();
      }
    },
    skip: serviceSkip,
  );

  test(
    'real bootstrap treats quoted names as data and metadata-only HTML stays empty',
    () async {
      const name =
          'Native "; globalThis.nameInjected = true; // __ERI_SOURCE_URL__';
      final imported = await _generatedSource(name: name);
      final service = ExtensionService.deferred(
        ExtensionUtils.parseExtension(imported.script),
        script: imported.script,
      );
      try {
        await service.ensureReady();
        expect(
          await _jsonCall(service.runtime, '${service.className}Instance.name'),
          name,
        );
        expect(
          service.runtime.evaluate('typeof nameInjected').stringResult,
          'undefined',
        );
        _replaceRequestBridge(service.runtime, (dynamic args) async {
          expect((args as List)[0], _source);
          _requestOptions(args[1]);
          return '<html><head><title>Public Catalogue</title>'
              '<meta property="og:image" content="/logo.jpg"></head>'
              '<body><div id="root"></div></body></html>';
        });
        expect(await service.probeUrlCatalog(), isEmpty);
      } finally {
        await service.retire();
      }
    },
    skip: serviceSkip,
  );

  test(
    'generic import in QuickJS rejects a listing with only unrelated watch links',
    () async {
      final imported = await _generatedSource();
      final service = ExtensionService.deferred(
        ExtensionUtils.parseExtension(imported.script),
        script: imported.script,
      );
      addTearDown(service.retire);
      await service.ensureReady();
      _replaceRequestBridge(service.runtime, (dynamic args) async {
        if (args[0] == _source) return _pages[_source]!;
        expect(args[0], _series);
        return '<h1>River</h1><a href="/watch/other">Other series</a>';
      });
      expect(await service.latest(1), hasLength(1));
      await expectLater(
        service.probeUrlCatalog(),
        throwsA(predicate((e) => e.toString().contains('ERI_NO_PUBLIC_EPISODES'))),
      );
    },
    skip: serviceSkip,
  );

  test(
    'QuickJS keeps streamed links and numbered episodes across the parse worker',
    () async {
      const info = 'https://catalogue.example/anime/info?id=12';
      const watch = 'https://catalogue.example/anime/watch?id=12&ep=1&lang=es';
      const series = 'https://catalogue.example/anime/forest';
      const pages = {
        _source: '<template id="B:1"></template><div hidden id="S:1">'
            '<a href="$info"><h2>River</h2></a><a href="$watch">Play</a>'
            '<article class="card"><a href="$series"><h2>Forest</h2></a></article>'
            '<ul class="episodes"><li><a href="/ver/a-2">Moon 2</a></li>'
            '<li><a href="/ver/b-1">Sun 1</a></li></ul></div>'
            r'<script>$RC("B:1","S:1");throw Error("never run");</script>',
        info: '<h1>River</h1>',
        watch: '<div id="player"></div>',
        series: '<h1>Forest</h1><aside><ul class="episodes-list"></ul></aside>'
            '<script>var anime_info=["123","forest"];var episodes=[2,1,2];</script>',
      };
      final imported = await _generatedSource();
      final service = ExtensionService.deferred(
        ExtensionUtils.parseExtension(imported.script),
        script: imported.script,
      );
      addTearDown(ExtensionParsePool.shared.closeIdle);
      addTearDown(service.retire);
      await service.ensureReady();
      _replaceRequestBridge(service.runtime, (dynamic args) async {
        return '${pages[args[0]]!}<!--${"x" * 12000}-->';
      });
      final items = await service.probeUrlCatalog();
      expect(items.map((item) => item.url), [info, series]);
      final river = await service.detail(info);
      expect(river.episodes!.single.urls.single.url, watch);
      final player = await service.watch(watch) as ExtensionBangumiWatch;
      expect(player.type, ExtensionWatchBangumiType.browser);
      expect(player.url, watch);
      final forest = await service.detail(series);
      expect(forest.episodes!.single.urls.map((row) => row.url), [
        'https://catalogue.example/ver/forest-1',
        'https://catalogue.example/ver/forest-2',
      ]);
    },
    skip: serviceSkip,
  );

  test(
    'large public pages keep results only and preserve detail and media',
    () async {
      final imported = await _generatedSource();
      final service = ExtensionService.deferred(
        ExtensionUtils.parseExtension(imported.script),
        script: imported.script,
      );
      addTearDown(ExtensionParsePool.shared.closeIdle);
      addTearDown(service.retire);
      await service.ensureReady();
      final requests = <String>[];
      _replaceRequestBridge(service.runtime, (dynamic args) async {
        final url = args[0] as String;
        requests.add(url);
        return '${_pages[url]!}<!--${"z" * 120000}-->';
      });
      final rows = await service.probeUrlCatalog();
      expect((await service.latest(1)).single.title, rows.single.title);
      final detail = await service.detail(rows.single.url);
      final episode = detail.episodes!.single.urls.single;
      expect(episode.url, _episode);
      final watch = await service.watch(episode.url) as ExtensionBangumiWatch;
      expect(watch.url, _media);
      expect(requests, [_source, _series, _episode]);
      expect(
        service.runtime.evaluate('typeof remoteScriptExecuted').stringResult,
        'undefined',
      );
      final cache = '${service.className}Instance._cache';
      expect(
        service.runtime
            .evaluate('[...$cache.values()].every(v=>!v.doc.nodes)')
            .stringResult,
        'true',
      );
    },
    skip: serviceSkip,
  );

  test(
    'cancelling a stuck operation closes its VM and the next call starts clean',
    () async {
      final imported = await _generatedSource();
      final service = ExtensionService.deferred(
        ExtensionUtils.parseExtension(imported.script),
        script: imported.script,
      );
      addTearDown(service.retire);
      await service.ensureReady();
      final original = service.runtime;
      final entered = Completer<void>();
      final pending = Completer<String>();
      _replaceRequestBridge(original, (dynamic args) {
        entered.complete();
        return pending.future;
      });
      final scope = DiscoverCancellation();
      final handled = expectLater(
        scope.run(() => service.latest(1)),
        throwsA(isA<DiscoverCancelled>()),
      );
      await entered.future.timeout(const Duration(seconds: 3));
      scope.cancel();
      await handled.timeout(const Duration(seconds: 3));
      expect(service.isinit, isFalse);
      expect(service.isAvailable, isTrue);
      expect(original.evaluate('1').isError, isTrue);
      await service.ensureReady();
      expect(identical(service.runtime, original), isFalse);
      pending.completeError(StateError('late transport failure'));
      _replaceRequestBridge(
        service.runtime,
        (dynamic args) async => _pages[_source]!,
      );
      expect((await service.latest(1)).single.url, _series);
      await scope.run(service.retire);
      expect(service.isAvailable, isFalse);
      expect(service.runtime.evaluate('1').isError, isTrue);
    },
    skip: serviceSkip,
  );

  test(
    'large selector reads share documents without crossing requests or concurrent sources',
    () async {
      final imported = await _generatedSource();
      final service = ExtensionService.deferred(
        ExtensionUtils.parseExtension(imported.script),
        script: '''
export default class extends Extension {
  async latest(page) {
    const suffix='<!--'+'z'.repeat(17000)+'-->';
    const a='<a href="/first">First'+page+'</a>'+suffix;
    const b='<a href="/second">Second</a>'+suffix;
    const values=await Promise.all([
      this.querySelector(a,'a').text, this.getAttributeText(a,'a','href'),
      this.querySelector(b,'a').text, this.queryXPath(a,'//a').text,
      this.querySelector(a,'a').text]);
    return [{title:values.join('|'),url:"/1"}];
  }
}
''',
      );
      addTearDown(ExtensionParsePool.shared.closeIdle);
      addTearDown(service.retire);
      for (var i = 1; i <= 2; i++) {
        expect(
          (await service.latest(i)).single.title,
          'First$i|/first|Second|First$i|First$i',
        );
        expect(
          service.runtime.evaluate('Element.reads===null').stringResult,
          'true',
        );
      }
    },
    skip: serviceSkip,
  );
}
