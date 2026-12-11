import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:path/path.dart' as p;

import 'support/download_tls_fixture.dart';

// Protocol fixture; native playback is covered separately with a real clip.
List<int> _box(String type, List<int> bytes) => [
  0,
  0,
  0,
  bytes.length + 8,
  ...ascii.encode(type),
  ...bytes,
];
final _mp4 = [
  ..._box('ftyp', ascii.encode('isom0000')),
  ..._box('moov', [1, 2, 3, 4]),
  ..._box('mdat', [1, 2, 3, 4]),
];

void main() {
  DownloadTlsFixture? tls;
  late Directory temp;
  late HttpServer server;
  late Uri base;
  late SecurityContext trusted;
  late Completer<void> releaseSlow;
  var requests = 0;
  String? cookie;

  setUpAll(() async => tls = await DownloadTlsFixture.create());
  tearDownAll(() async => await tls?.dispose());

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('episode-download-https-');
    releaseSlow = Completer<void>();
    requests = 0;
    cookie = null;
    final context = tls!.serverContext();
    trusted = tls!.clientContext();
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    base = Uri.parse('https://127.0.0.1:${server.port}/');
    server.listen(
      (request) async {
        requests++;
        cookie = request.headers.value(HttpHeaders.cookieHeader);
        final response = request.response;
        try {
          response.headers.contentType = ContentType('video', 'mp4');
          response.contentLength = _mp4.length;
          if (request.uri.path == '/slow') {
            response.bufferOutput = false;
            response.add(_mp4.take(16).toList());
            await response.flush();
            await releaseSlow.future;
            response.add(_mp4.skip(16).toList());
          } else {
            response.add(_mp4);
          }
          await response.close();
        } catch (_) {
          // Cancellation intentionally closes an in-flight TLS connection.
        }
      },
      onError: (Object _) {
        // A client rejecting the test certificate may abort before HTTP starts.
      },
    );
  });

  tearDown(() async {
    if (!releaseSlow.isCompleted) releaseSlow.complete();
    await server.close(force: true);
    await temp.delete(recursive: true);
  });

  test(
    'downloads HTTPS using the original host and trusted certificate',
    () async {
      final transport = EpisodeDownloadTransport(
        allowLoopbackForTests: true,
        securityContextForTests: trusted,
      );
      final result = await transport.transfer(
        DownloadMedia(
          base.resolve('episode.mp4'),
          hls: false,
          headers: const {'Cookie': 'fixture=session'},
        ),
        temp,
        DownloadToken(),
        (_, _) {},
      );
      expect(result.entry, 'episode.mp4');
      expect(await File(p.join(temp.path, result.entry)).readAsBytes(), _mp4);
      expect(requests, 1);
      expect(cookie, 'fixture=session');
    },
  );

  test(
    'rejects an untrusted HTTPS certificate before sending HTTP headers',
    () async {
      final transport = EpisodeDownloadTransport(allowLoopbackForTests: true);
      await expectLater(
        transport.transfer(
          DownloadMedia(
            base.resolve('episode.mp4'),
            hls: false,
            headers: const {'Cookie': 'fixture=must-not-be-sent'},
          ),
          temp,
          DownloadToken(),
          (_, _) {},
        ),
        throwsA(isA<HandshakeException>()),
      );
      expect(requests, 0);
      expect(temp.listSync(), isEmpty);
    },
  );

  test('cancels a download while receiving HTTPS media', () async {
    final transport = EpisodeDownloadTransport(
      allowLoopbackForTests: true,
      securityContextForTests: trusted,
    );
    final token = DownloadToken();
    final receiving = Completer<void>();
    final transfer = transport.transfer(
      DownloadMedia(base.resolve('slow'), hls: false),
      temp,
      token,
      (received, _) {
        if (received > 0 && !receiving.isCompleted) receiving.complete();
      },
    );
    final stopped = expectLater(
      transfer,
      throwsA(
        anyOf(
          isA<DownloadFailure>(),
          isA<SocketException>(),
          isA<HttpException>(),
        ),
      ),
    );
    await receiving.future.timeout(const Duration(seconds: 5));
    token.cancel();
    await stopped.timeout(const Duration(seconds: 5));
    expect(
      await File(p.join(temp.path, 'episode.mp4')).length(),
      lessThan(_mp4.length),
    );
  });
}
