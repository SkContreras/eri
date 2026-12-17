import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/hls_segment_session.dart';
import 'package:jiruhub/services/media/hls_segment_timeline.dart';
import 'package:media_kit/media_kit.dart';

const _master = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=400000,RESOLUTION=320x180
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1600000,RESOLUTION=1280x720
high.m3u8
''';

String _playlist(String name) =>
    '''#EXTM3U
#EXT-X-TARGETDURATION:2
#EXT-X-MEDIA-SEQUENCE:17
#EXTINF:2.000,
$name-0.ts?token=private
#EXTINF:2.000,
$name-1.ts?token=private
#EXT-X-ENDLIST
''';

// Minimal transport headers for the boundary checks. The native suite also
// exercises real FFmpeg-encoded H.264/AAC packets.
Uint8List _packets(int index, {int shift = 0, int channel = 1, int slice = 5}) {
  final pts = 126000 + index * 180000 + shift;
  final bytes = Uint8List(376);
  bytes.setAll(0, [
    0x47,
    0x41,
    0,
    0x10,
    0,
    0,
    1,
    0xe0,
    0,
    0,
    0x80,
    0x80,
    5,
    0x21 | ((pts >> 29) & 14),
    (pts >> 22) & 255,
    ((pts >> 14) & 254) | 1,
    (pts >> 7) & 255,
    ((pts << 1) & 254) | 1,
    0,
    0,
    1,
    0x67,
    0,
    0,
    1,
    0x68,
    0,
    0,
    1,
    0x60 | slice,
  ]);
  bytes.setAll(188, [
    0x47,
    0x41,
    1,
    0x10,
    0,
    0,
    1,
    0xc0,
    0,
    0,
    0x80,
    0x80,
    5,
    ...bytes.sublist(13, 18),
    0xff,
    0xf1,
    0x4c,
    channel << 6,
  ]);
  return bytes;
}

class _Native extends Fake implements NativePlayer {
  @override
  final List<Future<void> Function()> onLoadHooks = [];
  String path = '';
  final options = <String, String>{};

  @override
  Future<String> getProperty(String key, {bool waitForInitialization = true}) async =>
      key == 'path' ? path : options[key] ?? '';

  @override
  Future<void> setProperty(String key, String value, {bool waitForInitialization = true}) async {
    options[key] = value;
  }
}

void main() {
  final base = Uri.parse('https://example.org/episode/top.m3u8');
  test('only aligned, finite and independent TS timelines can be combined', () {
    final text = _playlist('high');
    HlsSegmentTimeline? parse(String source) => HlsSegmentTimeline.parse(base, source);
    final original = parse(text)!;
    expect(original.alignedWith(parse(_playlist('low'))!), isTrue);
    expect(original.playlist(), isNot(contains('private')));
    expect(original.playlist(), contains('#EXT-X-MEDIA-SEQUENCE:17'));
    expect(original.alignedWith(parse(text.replaceFirst('2.000', '1.900'))!), isFalse);
    expect(original.alignedWith(parse(text.replaceFirst(':17', ':18'))!), isFalse);
    for (final source in [
      text.replaceFirst('#EXT-X-ENDLIST', ''),
      text.replaceFirst('2.000', 'NaN'),
      text.replaceFirst('high-0.ts', 'part.m4s'),
      text.replaceFirst('high-0.ts', '//other.example/part.ts'),
      text.replaceFirst('high-0.ts', 'file:///tmp/part.ts'),
      for (final directive in [
        'KEY:METHOD=AES-128',
        'MAP:URI="init.mp4"',
        'DISCONTINUITY',
        'BYTERANGE:256',
        'GAP',
        'PART:DURATION=0.5',
      ])
        text.replaceFirst('#EXTINF', '#EXT-X-$directive\n#EXTINF'),
    ]) {
      expect(parse(source), isNull, reason: source);
    }
  });

  test('switch points require IDR, matching clock, packet framing and audio configuration', () {
    final ref = HlsTsBoundary.read(_packets(0), 0)!;
    expect(ref.matches(HlsTsBoundary.read(_packets(1), 2000000)!), isTrue);
    expect(ref.matches(HlsTsBoundary.read(_packets(1, shift: 90000), 2000000)!), isFalse);
    expect(ref.matches(HlsTsBoundary.read(_packets(1, channel: 2), 2000000)!), isFalse);
    final lateAudio = _packets(1)..setAll(188 + 13, _packets(1, shift: 45000).sublist(13, 18));
    expect(ref.matches(HlsTsBoundary.read(lateAudio, 2000000)!), isFalse);
    expect(HlsTsBoundary.read(_packets(1)..[188 + 13] = 0, 2000000), isNull);
    expect(HlsTsBoundary.read(_packets(1, slice: 1), 2000000), isNull);
    expect(
      HlsTsBoundary.read(
        _packets(0)
          ..[3] = 0x30
          ..[4] = 255,
        0,
      ),
      isNull,
    );
    expect(HlsTsBoundary.read(Uint8List(187), 0), isNull);
  });

  group('session-local HLS delivery', () {
    late HttpServer origin;
    late Uri masterUrl;
    late HlsSourceManifest master;
    late HttpClient client;
    HlsSegmentSession? session;
    final calls = <String>[];
    const headers = {'Referer': 'https://provider.example/episode'};
    var badLow = false, redirect = false, active = true;
    Completer<void>? started, release;
    setUp(() async {
      calls.clear();
      active = true;
      started = release = null;
      badLow = redirect = false;
      origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      masterUrl = Uri.parse('http://127.0.0.1:${origin.port}/top.m3u8');
      master = HlsSourceManifest.parse(_master, masterUrl)!;
      client = HttpClient()..findProxy = (_) => 'DIRECT';
      origin.listen((request) async {
        final path = request.uri.pathSegments.single;
        calls.add(path);
        final response = request.response;
        if (request.headers.value('referer') != headers['Referer']) {
          response.statusCode = 403;
        } else if (path.endsWith('.m3u8')) {
          response.write(_playlist(path.split('.').first));
        } else if (path == 'high-1.ts' && started != null) {
          final large = Uint8List(3200 * 188)..setAll(0, _packets(1));
          response.contentLength = large.length;
          response.add(large.sublist(0, 8192));
          await response.flush();
          started!.complete();
          await release!.future;
          try {
            response.add(large.sublist(8192, 16384));
            await response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 100));
            response.add(large.sublist(16384));
            await response.close();
          } on IOException {
            // The superseded request can be cancelled here.
          }
          return;
        } else if (path.startsWith('low') && redirect) {
          response.statusCode = 302;
          response.headers.set('location', '/unexpected');
        } else if (request.uri.query != 'token=private') {
          response.statusCode = 401;
        } else {
          response.add(
            _packets(
              path.contains('-1.') ? 1 : 0,
              shift: badLow && path.startsWith('low') ? 90000 : 0,
            ),
          );
        }
        await response.close();
      });
    });
    tearDown(() async {
      client.close(force: true);
      await session?.close();
      session = null;
      await origin.close(force: true);
    });

    Future<HlsSegmentSession> start() async {
      session = await HlsSegmentSession.open(
        master,
        headers,
        active: () => active,
        allowLoopbackForTests: true,
      );
      return session!;
    }

    Future<int> read(Uri url, {String? origin}) async {
      final request = await client.getUrl(url);
      if (origin != null) request.headers.set('origin', origin);
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    test('only the session playlist and valid segment indexes are reachable', () async {
      final route = await start();
      final response = await (await client.getUrl(route.url)).close();
      final playlist = await utf8.decoder.bind(response).join();
      expect(playlist, contains('0.ts'));
      expect(playlist, isNot(contains('private')));
      expect(playlist, isNot(contains('127.0.0.1')));
      for (final path in ['/0.ts', '2.ts', '0.ts?url=anything', 'other.ts']) {
        expect(await read(route.url.resolve(path)), 404);
      }
      expect(await read(route.url.resolve('0.ts'), origin: 'https://other.example'), 404);
      expect(calls, hasLength(2));
      expect(await read(route.url.resolve('0.ts')), 200);
      route.select(400000);
      expect(await read(route.url.resolve('1.ts')), 200);
      expect(calls.skip(2), ['high-0.ts', 'low-1.ts']);
      expect(route.takeReceived(), 752);
      expect(route.takeReceived(), 0);
      active = false;
      expect(await read(route.url.resolve('0.ts')), 404);
    });

    for (final moved in [false, true]) {
      test(
        'rejects ${moved ? "a redirect" : "a shifted clock"} and retries the same index',
        () async {
          final route = await start();
          expect(await read(route.url.resolve('0.ts')), 200);
          badLow = !moved;
          redirect = moved;
          route.select(400000);
          expect(await read(route.url.resolve('1.ts')), 200);
          expect(calls.skip(2), ['high-0.ts', 'low-1.ts', 'high-1.ts']);
          expect(route.current, 1600000);
          expect(route.rates, [1600000]);
        },
      );
    }

    test('abandons a heavy in-flight fragment before returning any partial bytes', () async {
      final route = await start();
      expect(await read(route.url.resolve('0.ts')), 200);
      started = Completer<void>();
      release = Completer<void>();
      final response = client.getUrl(route.url.resolve('1.ts')).then((r) => r.close());
      await started!.future;
      route.select(400000);
      release!.complete();
      final data = await (await response).fold<List<int>>([], (all, chunk) => all..addAll(chunk));
      expect(data, _packets(1));
      expect(calls.skip(2), ['high-0.ts', 'high-1.ts', 'low-1.ts']);
      expect(route.rates, [400000, 1600000]);
    });

    test('private origin denied in production, unsupported masters keep native playback', () async {
      expect(await HlsSegmentSession.open(master, headers, active: () => true), isNull);
      for (final source in [
        _master.replaceFirst('low.m3u8', 'https://other.example/low.m3u8'),
        _master.replaceFirst('BANDWIDTH=', 'CODECS="hvc1",BANDWIDTH='),
      ]) {
        expect(
          await HlsSegmentSession.open(
            HlsSourceManifest.parse(source, masterUrl)!,
            headers,
            active: () => true,
            allowLoopbackForTests: true,
          ),
          isNull,
        );
      }
      expect(calls, isEmpty);
    });

    test('a rejected decoder falls back with the original URL and headers', () async {
      final buffer = EpisodeBufferSession(_Native(), SourceMode.auto);
      final opened = <String>[];
      expect(
        await buffer.openAutoHls(
          masterUrl.toString(),
          headers,
          Future.value(master),
          active: () => true,
          allowLoopbackForTests: true,
          open: (url, h) async {
            opened.add(url);
            expect(h, opened.length == 1 ? isEmpty : equals(headers));
            return opened.length == 2;
          },
        ),
        isTrue,
      );
      expect(opened.last, masterUrl.toString());
      await expectLater(read(Uri.parse(opened.first)), throwsA(isA<SocketException>()));
      buffer.cancel();
    });

    test('flatten only the requested native HLS master and always remove its hook', () async {
      final native = _Native();
      final buffer = EpisodeBufferSession(native, SourceMode.auto);
      final url = masterUrl.toString();
      final external = _master.replaceFirst(
        '#EXTM3U',
        '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="dub",NAME="es",URI="es.m3u8"',
      );
      for (final independent in [true, false]) {
        native.options.clear();
        final manifest = independent ? master : HlsSourceManifest.parse(external, masterUrl)!;
        await buffer.openAutoHls(
          url,
          headers,
          Future.value(manifest),
          active: () => true,
          open: (address, _) async {
            expect(address, url);
            expect(native.onLoadHooks, hasLength(independent ? 1 : 0));
            for (final hook in native.onLoadHooks) {
              native.path = 'https://other.example/next.m3u8';
              await hook();
              expect(native.options, isEmpty);
              native.path = url;
              await hook();
            }
            expect(native.options, <String, String>{
              if (independent) 'file-local-options/flatten-editions': 'yes',
            });
            return false;
          },
        );
        expect(native.onLoadHooks, isEmpty);
      }
      expect(calls, isEmpty);
      buffer.cancel();
    });

    test('a slow master opens directly once and cannot replace playback later', () async {
      final buffer = EpisodeBufferSession(_Native(), SourceMode.auto);
      final probe = Completer<HlsSourceManifest?>();
      final opened = <String>[];
      expect(
        await buffer.openAutoHls(
          masterUrl.toString(),
          headers,
          probe.future,
          active: () => true,
          allowLoopbackForTests: true,
          open: (url, h) async {
            opened.add(url);
            expect(h, headers);
            return true;
          },
        ),
        isTrue,
      );
      probe.complete(master);
      await Future<void>.delayed(Duration.zero);
      expect(opened, [masterUrl.toString()]);
      expect(calls, isEmpty);
      buffer.cancel();
    });

    test('pausing keeps the playlist alive and a new episode closes it', () async {
      final buffer = EpisodeBufferSession(_Native(), SourceMode.auto, manageCache: false);
      late Uri playlist;
      expect(
        await buffer.openAutoHls(
          masterUrl.toString(),
          headers,
          Future.value(master),
          active: () => true,
          allowLoopbackForTests: true,
          open: (url, h) async {
            playlist = Uri.parse(url);
            return true;
          },
        ),
        isTrue,
      );
      expect(playlist, isNot(masterUrl));
      buffer.resetSamples();
      expect(await read(playlist.resolve('0.ts')), 200);
      await buffer.prepare('https://example.org/next-episode.mp4');
      // A pooled connection may close before its response headers arrive.
      // A fresh connection instead fails to connect to the closed port.
      await expectLater(
        read(playlist.resolve('1.ts')),
        throwsA(anyOf(isA<SocketException>(), isA<HttpException>())),
      );
      expect(calls.skip(2), ['high-0.ts']);
      buffer.cancel();
    });

    test('a cancelled probe never opens media for a newer episode', () async {
      final buffer = EpisodeBufferSession(_Native(), SourceMode.auto);
      final probe = Completer<HlsSourceManifest?>();
      final result = buffer.openAutoHls(
        masterUrl.toString(),
        headers,
        probe.future,
        active: () => true,
        allowLoopbackForTests: true,
        open: (url, h) async => fail('stale media'),
      );
      buffer.cancel();
      probe.complete(master);
      expect(await result, isFalse);
      expect(calls, isEmpty);
    });
  });
}
