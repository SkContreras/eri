import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/data/services/extension_javascript_runtime.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:quickjs_engine/quickjs_engine.dart';

class _Settings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => 'Download test agent';
}

/// Supplies the serialized provider response at the JS bridge boundary. The
/// production runtime still awaits the promise, decodes it, supplies headers,
/// and returns its result through watchForDownload. A second provider call
/// fails so an unavailable response cannot silently trigger another attempt.
class _ProviderEngine extends Fake implements JavascriptRuntime {
  _ProviderEngine(this.response);
  final Object? response;
  int calls = 0;

  @override
  final Map<String, dynamic> localContext = {};
  @override
  final Map<String, dynamic> dartContext = {};
  @override
  String getEngineInstanceId() => 'download-fixture-$hashCode';

  @override
  Future<JsEvalResult> evaluateAsync(String code, {String? sourceUrl}) async {
    if (++calls != 1) throw StateError('Unexpected provider fallback');
    final reply = Future<String>.value(jsonEncode(response));
    return JsEvalResult(reply.toString(), reply);
  }

  @override
  int executePendingJob() => 0;
  @override
  void dispose() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => JiruHubStorage.settings = _Settings());

  ({ExtensionService service, _ProviderEngine engine}) provider(
    Object? response,
  ) {
    final engine = _ProviderEngine(response);
    final runtime = ExtensionJavascriptRuntime(create: () => engine);
    addTearDown(runtime.close);
    final service = ExtensionService()
      ..runtime = runtime
      ..className = 'DownloadFixture'
      ..extension = Extension(
        package: 'download.fixture',
        author: 'Test',
        version: '1',
        lang: 'en',
        license: 'MIT',
        type: ExtensionType.bangumi,
        webSite: 'https://example.invalid',
        name: 'Download fixture',
      )
      ..isinit = true;
    return (service: service, engine: engine);
  }

  for (final unavailable in [null, false]) {
    test(
      'download endpoint returning $unavailable is unavailable without retry',
      () async {
        final fixture = provider(unavailable);
        expect(await fixture.service.watchForDownload('/episode/1'), isNull);
        expect(fixture.engine.calls, 1);
      },
    );
  }

  for (final type in ['mp4', 'hls']) {
    test(
      'legacy $type response reaches the resolver without a capability flag',
      () async {
        final fixture = provider({
          'type': type,
          'url': 'https://media.example.org/episode',
        });
        final result = await fixture.service.watchForDownload(
          '/episode/1',
        ) as ExtensionBangumiWatch;
        expect(result.downloadAllowed, isNull);
        expect(result.toJson().containsKey('downloadAllowed'), isFalse);
        expect(result.headers, {'User-Agent': 'Download test agent'});
        expect(episodeDownloadMedia(result).single.hls, type == 'hls');
        expect(fixture.engine.calls, 1);
      },
    );
  }

  test(
    'an explicit download opt-out survives the runtime and resolver',
    () async {
      final fixture = provider({
        'type': 'mp4',
        'url': 'https://media.example.org/episode.mp4',
        'downloadAllowed': false,
      });
      final result = await fixture.service.watchForDownload(
        '/episode/1',
      ) as ExtensionBangumiWatch;
      expect(result.downloadAllowed, isFalse);
      expect(result.toJson()['downloadAllowed'], isFalse);
      expect(episodeDownloadMedia(result), isEmpty);
      expect(fixture.engine.calls, 1);
    },
  );

  test(
    'download response preserves provider headers and alternatives',
    () async {
      final fixture = provider({
        'type': 'mp4',
        'url': 'https://media.example.org/primary.mp4',
        'downloadAllowed': true,
        'headers': {'Referer': 'https://example.invalid/player'},
        'downloadAlternatives': [
          {'type': 'mp4', 'url': 'https://media.example.org/alternative.mp4'},
        ],
      });
      final result = await fixture.service.watchForDownload(
        '/episode/1',
      ) as ExtensionBangumiWatch;
      expect(result.headers, {'Referer': 'https://example.invalid/player'});
      expect(result.downloadAlternatives.single.headers, {
        'User-Agent': 'Download test agent',
      });
      expect(episodeDownloadMedia(result).map((media) => media.uri.path), [
        '/primary.mp4',
        '/alternative.mp4',
      ]);
    },
  );

  test('runtime leaves browser resolution to the download source resolver', () async {
    final fixture = provider({
      'type': 'browser',
      'url': 'https://example.invalid/player',
    });
    final result = await fixture.service.watchForDownload(
      '/episode/1',
    ) as ExtensionBangumiWatch;
    expect(result.type, ExtensionWatchBangumiType.browser);
    expect(episodeDownloadMedia(result), isEmpty);
    expect(fixture.engine.calls, 1);
  });
}
