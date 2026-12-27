import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_resolver.dart';
import 'package:jiruhub/data/services/episode_download_source.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/data/services/extension_javascript_runtime.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:quickjs_engine/quickjs_engine.dart';

class _FlakySource extends ExtensionService {
  _FlakySource(this.lookup);
  final Object? Function(int) lookup;
  int calls = 0;

  @override
  Future<Object?> watchForDownload(String url) async => lookup(++calls);
}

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

  const pkg = 'fixture.network';
  final request = EpisodeDownloadRequest(
    identity: ['fixture'],
    title: 'Fixture',
    episode: '1',
    group: 'Series',
    candidates: [const DownloadCandidate(pkg, '1', '/episode/1')],
  );
  _FlakySource source(Object? Function(int) lookup) {
    final runtime = _FlakySource(lookup)
      ..extension = Extension(
        package: pkg, author: 'Test', version: '1', lang: 'en',
        license: 'MIT', type: ExtensionType.bangumi,
        webSite: 'https://example.invalid', name: 'Fixture',
      )
      ..isinit = true;
    ExtensionUtils.runtimes[pkg] = runtime;
    addTearDown(() => ExtensionUtils.runtimes.remove(pkg));
    return runtime;
  }

  test('a transient lookup timeout retries once with a fresh operation', () async {
    final runtime = source((n) {
      if (n == 1) throw TimeoutException('fixture');
      return ExtensionBangumiWatch(
        type: ExtensionWatchBangumiType.mp4,
        url: 'https://example.org/video.mp4',
      );
    });
    final rows = await resolveEpisodeDownloads(request, DownloadToken()).toList();
    expect(rows.single.uri.path, '/video.mp4');
    expect(runtime.calls, 2);
  });

  test('a persistent timeout is bounded and reported', () async {
    final runtime = source((_) => throw TimeoutException('fixture'));
    await expectLater(resolveEpisodeDownloads(request, DownloadToken()).toList(),
      throwsA(isA<DownloadFailure>().having((e) => e.code, 'code', 'resolutionError')));
    expect(runtime.calls, 2);
  });

  test('a provider refusal never starts a second lookup', () async {
    final runtime = source((_) => null);
    expect(await resolveEpisodeDownloads(request, DownloadToken()).toList(), isEmpty);
    expect(runtime.calls, 1);
  });

  test('cancelling a timed out lookup prevents a second request', () async {
    final token = DownloadToken();
    final runtime = source((_) {
      Timer(const Duration(milliseconds: 20), token.cancel);
      throw TimeoutException('fixture');
    });
    await expectLater(resolveEpisodeDownloads(request, token).toList(),
      throwsA(isA<DownloadFailure>().having((e) => e.code, 'code', 'cancelled')));
    expect(runtime.calls, 1);
  });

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
      expect(result.headers, {
        'Referer': 'https://example.invalid/player',
        'User-Agent': 'Download test agent',
      });
      expect(result.downloadAlternatives.single.headers, {
        'User-Agent': 'Download test agent',
      });
      expect(episodeDownloadMedia(result).map((media) => media.uri.path), [
        '/primary.mp4',
        '/alternative.mp4',
      ]);
    },
  );

  test('downloads keep the provider agent regardless of header casing', () async {
    final fixture = provider({
      'type': 'hls',
      'url': 'https://media.example.org/episode.m3u8',
      'headers': {'user-agent': 'Provider agent'},
    });
    final result = await fixture.service.watchForDownload('/episode/1')
        as ExtensionBangumiWatch;
    expect(result.headers, {'user-agent': 'Provider agent'});
  });

  test('a playback-only MP4 does not discard safe download servers', () async {
    const playback = 'https://media.example.org:183/video.mp4';
    const backup = 'https://example.org/backup';
    const stream = 'https://cdn.example.org/episode.m3u8';
    final fixture = provider({
      'type': 'mp4',
      'url': playback,
      'headers': {
        'X-Servers': jsonEncode({'first': playback, 'other': backup}),
        'Cookie': 'private',
      },
    });
    final result = await fixture.service.watchForDownload('/episode/1')
        as ExtensionBangumiWatch;
    expect(episodeDownloadMedia(result), isEmpty);
    expect(EpisodeDownloadTransport.validUri(Uri.parse(playback)), isFalse);
    final requests = <String>[];
    final streams = await episodeDownloadSources(
      result,
      resolveEpisode: (url) async {
        requests.add(url);
        return ExtensionBangumiWatch(
          type: ExtensionWatchBangumiType.hls,
          url: stream,
        );
      },
      resolvePublic: (_) async => null,
      token: DownloadToken(),
      allowed: () => true,
    ).toList();
    expect(requests, [backup]);
    expect(streams.single.url, stream);
    expect(streams.single.headers, {'User-Agent': 'Download test agent'});
  });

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
