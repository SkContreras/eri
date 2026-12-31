import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';

// Only the HTTP boundary is scripted so a disconnect can occur at an exact
// byte offset. Use the real playlist, writer, quota and checkpoint logic.
typedef _Reply = HttpClientResponse Function(Uri uri);

class _Transport extends EpisodeDownloadTransport {
  _Transport(this.reply);
  final _Reply reply;

  @override
  HttpClient openMediaClient({
    Duration timeout = const Duration(seconds: 25),
  }) => _Client(reply);
}

class _Client extends Fake implements HttpClient {
  _Client(this.reply);
  final _Reply reply;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request(() => reply(url));

  @override
  void close({bool force = false}) {}
}

class _Headers extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  String? value(String name) => null;
  @override
  ContentType? get contentType => null;
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.respond);
  final HttpClientResponse Function() respond;
  @override
  final headers = _Headers();
  @override
  set followRedirects(bool value) {}
  @override
  Future<HttpClientResponse> close() async => respond();
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(super.stream, this.contentLength, {this.statusCode = 200});

  factory _Response.bytes(List<int> data) =>
      _Response(Stream.value(data), data.length);

  @override
  final int contentLength;
  @override
  final int statusCode;
  @override
  final headers = _Headers();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError(invocation.memberName.toString());
}

String _playlist(int count, {bool local = false}) => [
  '#EXTM3U',
  '#EXT-X-TARGETDURATION:4',
  for (var i = 0; i < count; i++) ...[
    '#EXTINF:4,',
    if (local) 'seg-${i.toString().padLeft(5, '0')}.ts' else '$i?key=private',
  ],
  '#EXT-X-ENDLIST',
  '',
].join('\n');

List<int> _part(int i) => [0x47, ...List.filled(187, i)];

Stream<List<int>> _interrupted(Object error) async* {
  yield [0x47, ...List.filled(97, 0xff)];
  throw error;
}

void main() {
  final uri = Uri.parse('https://video.example/playlist');
  late Directory root;
  late Map<String, int> hits;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('eri-retry-');
    addTearDown(() => root.delete(recursive: true));
    hits = {};
  });

  _Transport scripted(int count, HttpClientResponse Function(int, int) serve) {
    return _Transport((request) {
      final path = request.path;
      final attempt = hits[path] = (hits[path] ?? 0) + 1;
      if (path == '/playlist') {
        return _Response.bytes(utf8.encode(_playlist(count)));
      }
      return serve(int.parse(request.pathSegments.last), attempt);
    });
  }

  test(
    'a broken HLS segment retries in place at the exact disk limit',
    () async {
      const count = 86;
      final transport = scripted(count, (part, attempt) {
        if (part == 84 && attempt == 1) {
          return _Response(_interrupted(const HttpException('early EOF')), 188);
        }
        return _Response.bytes(_part(part));
      });
      final budget =
          188 * count + utf8.encode(_playlist(count, local: true)).length;
      final progress = <int>[];
      final result = await transport.transfer(
        DownloadMedia(uri, hls: true),
        root,
        DownloadToken(),
        (bytes, _) => progress.add(bytes),
        byteLimit: budget,
        hlsResume: HlsResume(),
      );
      expect(hits.remove('/84'), 2);
      expect(hits, hasLength(count));
      expect(hits.values, everyElement(1));
      expect(result.bytes, budget);
      expect(progress.last, count * 188);
      expect(progress, [for (var i = 0; i <= count; i++) i * 188]);
      expect(await File('${root.path}/seg-00084.ts').readAsBytes(), _part(84));
    },
  );

  test('a timeout and a truncated body can recover on the last try', () async {
    final transport = scripted(2, (part, attempt) {
      if (part == 0 && attempt == 1) throw TimeoutException('header');
      if (part == 0 && attempt == 2) {
        return _Response(Stream.value(_part(0).sublist(0, 90)), 188);
      }
      return _Response.bytes(_part(part));
    });
    final result = await transport.transfer(
      DownloadMedia(uri, hls: true, lowData: true),
      root,
      DownloadToken(),
      (_, _) {},
    );
    expect(hits, {'/playlist': 1, '/0': 3, '/1': 1});
    expect(result.files['seg-00000.ts']?.size, 188);
    expect(await File('${root.path}/seg-00000.ts').readAsBytes(), _part(0));
  });

  test('the retry budget is per segment, even for parallel writes', () async {
    final transport = scripted(2, (part, attempt) {
      if (attempt == 1) {
        return _Response(_interrupted(const SocketException('reset')), -1);
      }
      return _Response.bytes(_part(part));
    });
    final budget = 376 + utf8.encode(_playlist(2, local: true)).length;
    final result = await transport.transfer(
      DownloadMedia(uri, hls: true),
      root,
      DownloadToken(),
      (_, _) {},
      byteLimit: budget,
    );
    expect(result.bytes, budget);
    expect(hits, {'/playlist': 1, '/0': 2, '/1': 2});
  });

  final request = EpisodeDownloadRequest(
    identity: ['retry'],
    title: 'Fixture',
    group: 'S1',
    episode: '1',
    candidates: const [
      DownloadCandidate('fixture', '1', '/episode/1', stableLocator: true),
    ],
  );

  EpisodeDownloadManager manager(_Transport transport) {
    final manager = EpisodeDownloadManager(
      directory: () => root,
      transport: transport,
      resolver: (_, _) async* {
        yield DownloadMedia(uri, hls: true, lowData: true);
      },
    );
    addTearDown(manager.dispose);
    return manager;
  }

  Future<void> waitFor(EpisodeDownloadManager m, DownloadState state) async {
    for (var i = 0; i < 500; ++i) {
      if (m.entryFor(request.id)?.state == state) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Expected $state, got ${m.entryFor(request.id)?.state}');
  }

  test(
    'pausing a retry keeps verified progress and frees the worker',
    () async {
      final reached = Completer<void>();
      final transport = scripted(2, (part, attempt) {
        if (part == 1 && attempt == 1) {
          reached.complete();
          throw const SocketException('reset');
        }
        return _Response.bytes(_part(part));
      });
      final m = manager(transport);
      await m.enqueue(request);
      await reached.future.timeout(const Duration(seconds: 2));
      final entry = m.entryFor(request.id)!;
      expect(entry.fraction, 0.5);
      expect(entry.received, 188);
      expect(entry.total, isNull);
      m.stop(request.id, pause: true);
      await waitFor(m, DownloadState.paused);
      expect(entry.received, 188);
      expect(hits['/1'], 1);
      await m.retry(request.id);
      await waitFor(m, DownloadState.completed);
      expect(entry.fraction, 1);
      expect(hits, {'/playlist': 2, '/0': 1, '/1': 2});
    },
  );

  test(
    'a persistent disconnect leaves a resumable verified checkpoint',
    () async {
      var offline = true;
      final transport = scripted(3, (part, attempt) {
        if (part == 2 && offline) {
          return _Response(_interrupted(const SocketException('reset')), 188);
        }
        return _Response.bytes(_part(part));
      });
      final original = manager(transport);
      await original.enqueue(request);
      await waitFor(original, DownloadState.failed);
      final path = '${root.path}/${request.id}';
      expect(hits['/2'], 3);
      expect(original.entryFor(request.id)?.received, 376);
      expect(File('$path/staging/seg-00002.ts').existsSync(), isFalse);
      expect(
        File('$path/record.json').readAsStringSync(),
        isNot(contains('private')),
      );
      expect(Directory('$path/media').existsSync(), isFalse);
      await original.pauseForExit();

      offline = false;
      final restored = manager(transport);
      await restored.initialize();
      await restored.retry(request.id);
      await waitFor(restored, DownloadState.completed);
      expect(hits, {'/playlist': 2, '/0': 1, '/1': 1, '/2': 4});
      expect(await restored.open(request.id), isNotNull);
      restored.close(request.id);
    },
  );

  test(
    'the next source is tried only after exhausting the damaged part',
    () async {
      final transport = _Transport((url) {
        final path = url.path;
        hits[path] = (hits[path] ?? 0) + 1;
        if (path.endsWith('/playlist')) {
          return _Response.bytes(utf8.encode(_playlist(2)));
        }
        if (path == '/1') throw const SocketException('reset');
        return _Response.bytes(_part(path.startsWith('/backup/') ? 2 : 1));
      });
      final m = EpisodeDownloadManager(
        directory: () => root,
        transport: transport,
        resolver: (_, _) async* {
          yield DownloadMedia(uri, hls: true, lowData: true);
          yield DownloadMedia(uri.resolve('/backup/playlist'), hls: true);
        },
      );
      addTearDown(m.dispose);
      await m.enqueue(request);
      await waitFor(m, DownloadState.completed);
      expect(hits, {
        '/playlist': 1,
        '/0': 1,
        '/1': 3,
        '/backup/playlist': 1,
        '/backup/0': 1,
        '/backup/1': 1,
      });
      final media = '${root.path}/${request.id}/media';
      expect(await File('$media/seg-00000.ts').readAsBytes(), _part(2));
      expect(await File('$media/seg-00001.ts').readAsBytes(), _part(2));
    },
  );

  test('withdrawn source permission prevents a scheduled retry', () async {
    var allowed = true;
    final attempted = Completer<void>();
    final transport = scripted(1, (_, _) {
      if (!attempted.isCompleted) attempted.complete();
      throw const SocketException('offline');
    });
    final rejected = expectLater(
      transport.transfer(
        DownloadMedia(uri, hls: true, allowed: () => allowed),
        root,
        DownloadToken(),
        (_, _) {},
      ),
      throwsA(
        isA<DownloadFailure>().having(
          (e) => e.code,
          'reason',
          'sourceUnavailable',
        ),
      ),
    );
    await attempted.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 25));
    allowed = false;
    await rejected;
    expect(hits['/0'], 1);
    expect(root.listSync(), isEmpty);
  });

  test('cancelling during backoff wakes both writers without replay', () async {
    final attempts = Completer<void>();
    final transport = scripted(2, (part, attempt) {
      if (hits.length == 3 && !attempts.isCompleted) attempts.complete();
      throw const SocketException('offline');
    });
    final token = DownloadToken();
    final stopped = expectLater(
      transport.transfer(DownloadMedia(uri, hls: true), root, token, (_, _) {}),
      throwsA(
        isA<DownloadFailure>().having((e) => e.code, 'reason', 'cancelled'),
      ),
    );
    await attempts.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 25));
    token.cancel();
    await stopped.timeout(const Duration(milliseconds: 300));
    expect(hits, {'/playlist': 1, '/0': 1, '/1': 1});
    expect(root.listSync(), isEmpty);
  });

  for (final status in [403, 404]) {
    test('a permanent HTTP $status is not retried', () async {
      final transport = scripted(
        1,
        (_, _) =>
            _Response(const Stream<List<int>>.empty(), 0, statusCode: status),
      );
      await expectLater(
        transport.transfer(
          DownloadMedia(uri, hls: true),
          root,
          DownloadToken(),
          (_, _) {},
        ),
        throwsA(
          isA<DownloadFailure>().having((e) => e.code, 'reason', 'httpError'),
        ),
      );
      expect(hits['/0'], 1);
    });
  }

  test('an invalid segment never retries or becomes a playlist', () async {
    final transport = scripted(
      1,
      (_, _) => _Response.bytes(List.filled(188, 0)),
    );
    await expectLater(
      transport.transfer(
        DownloadMedia(uri, hls: true),
        root,
        DownloadToken(),
        (_, _) {},
      ),
      throwsA(
        isA<DownloadFailure>().having((e) => e.code, 'reason', 'invalidMedia'),
      ),
    );
    expect(hits['/0'], 1);
    expect(await File('${root.path}/episode.m3u8').exists(), isFalse);
  });
}
