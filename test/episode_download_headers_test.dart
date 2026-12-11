import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:path/path.dart' as p;

import 'support/download_tls_fixture.dart';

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
final _segment = [0x47, ...List<int>.filled(187, 0)];
const _headers = {
  'Referer':
      'https://player.example.test/watch/episode?token=private-token#fragment',
  'Origin': 'https://player.example.test/watch?token=origin-token#fragment',
  'Cookie': 'sid=private-cookie',
  'Authorization': 'Bearer private-authorization',
};

String _master(Uri cdn) =>
    '#EXTM3U\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=500000,RESOLUTION=640x360\n'
    '${cdn.resolve('variant.m3u8')}\n';

void main() {
  DownloadTlsFixture? tls;
  late Directory temp;
  late HttpServer origin, cdn;
  late Uri originBase, cdnBase;
  late EpisodeDownloadTransport transport;
  late Map<String, Map<String, String?>> seen;

  setUpAll(() async => tls = await DownloadTlsFixture.create());
  tearDownAll(() async => await tls?.dispose());

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('episode-download-headers-');
    seen = {};
    final context = tls!.serverContext();
    final trusted = tls!.clientContext();
    origin = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    cdn = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, context);
    originBase = Uri.parse('https://127.0.0.1:${origin.port}/');
    cdnBase = Uri.parse('https://127.0.0.1:${cdn.port}/');
    transport = EpisodeDownloadTransport(
      allowLoopbackForTests: true,
      securityContextForTests: trusted,
    );

    void serve(HttpServer server, String name) {
      server.listen((request) async {
        seen['$name:${request.uri.path}'] = {
          for (final header in ['referer', 'origin', 'cookie', 'authorization'])
            header: request.headers.value(header),
        };
        final response = request.response;
        try {
          switch (request.uri.path) {
            case '/master.m3u8':
              response.write(_master(cdnBase));
              break;
            case '/variant.m3u8':
              response.write(
                '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n'
                '#EXTINF:4,\nsegment.ts\n#EXT-X-ENDLIST\n',
              );
              break;
            case '/segment.ts':
              response.add(_segment);
              break;
            case '/redirect.mp4':
              response.statusCode = HttpStatus.found;
              response.headers.set(
                HttpHeaders.locationHeader,
                cdnBase.resolve('episode.mp4').toString(),
              );
              break;
            case '/episode.mp4':
              response.headers.contentType = ContentType('video', 'mp4');
              response.add(_mp4);
              break;
            default:
              response.statusCode = HttpStatus.notFound;
          }
          await response.close();
        } catch (_) {
          // A failed test may close the client before the fixture responds.
        }
      }, onError: (Object _) {});
    }

    serve(origin, 'origin');
    serve(cdn, 'cdn');
  });

  tearDown(() async {
    await origin.close(force: true);
    await cdn.close(force: true);
    await temp.delete(recursive: true);
  });

  void expectCdnContext(String path) {
    expect(seen['cdn:$path'], {
      'referer': 'https://player.example.test/',
      'origin': 'https://player.example.test',
      'cookie': null,
      'authorization': null,
    });
  }

  test(
    'downloads a cross-origin HLS variant with scoped CDN headers',
    () async {
      // The download opt-in must not change playback's same-origin selection.
      final playback = HlsSourceManifest.parse(
        _master(cdnBase),
        originBase.resolve('master.m3u8'),
      );
      expect(playback!.variants.single.independent, isFalse);

      final result = await transport.transfer(
        DownloadMedia(
          originBase.resolve('master.m3u8'),
          hls: true,
          headers: _headers,
        ),
        temp,
        DownloadToken(),
        (_, _) {},
      );
      expect(result.entry, 'episode.m3u8');
      expect(seen['origin:/master.m3u8'], {
        'referer':
            'https://player.example.test/watch/episode?token=private-token',
        'origin': 'https://player.example.test',
        'cookie': 'sid=private-cookie',
        'authorization': 'Bearer private-authorization',
      });
      expectCdnContext('/variant.m3u8');
      expectCdnContext('/segment.ts');
      expect(
        await File(p.join(temp.path, 'seg-00000.ts')).readAsBytes(),
        _segment,
      );
      final playlist = await File(
        p.join(temp.path, result.entry),
      ).readAsString();
      expect(playlist, isNot(contains('https://')));
      expect(playlist, isNot(contains('private-token')));
      expect(playlist, isNot(contains('player.example.test')));
    },
  );

  test('keeps safe playback context across an MP4 CDN redirect', () async {
    final result = await transport.transfer(
      DownloadMedia(
        originBase.resolve('redirect.mp4'),
        hls: false,
        headers: _headers,
      ),
      temp,
      DownloadToken(),
      (_, _) {},
    );
    expect(await File(p.join(temp.path, result.entry)).readAsBytes(), _mp4);
    expect(seen['origin:/redirect.mp4']!['cookie'], 'sid=private-cookie');
    expectCdnContext('/episode.mp4');
  });

  test(
    'does not send an HTTPS page referrer to an HTTP media source',
    () async {
      final insecure = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => insecure.close(force: true));
      String? referer, originHeader, cookie, authorization;
      insecure.listen((request) async {
        referer = request.headers.value('referer');
        originHeader = request.headers.value('origin');
        cookie = request.headers.value('cookie');
        authorization = request.headers.value('authorization');
        request.response.add(_mp4);
        await request.response.close();
      });
      final result = await transport.transfer(
        DownloadMedia(
          Uri.parse('http://127.0.0.1:${insecure.port}/episode.mp4'),
          hls: false,
          headers: {
            'Referer': _headers['Referer']!,
            'Cookie': _headers['Cookie']!,
            'Authorization': _headers['Authorization']!,
          },
        ),
        temp,
        DownloadToken(),
        (_, _) {},
      );
      expect(result.entry, 'episode.mp4');
      expect(referer, isNull);
      expect(originHeader, isNull); // No synthetic Origin header.
      expect(cookie, isNull);
      expect(authorization, isNull);
    },
  );
}
