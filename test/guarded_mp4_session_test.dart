import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/data/services/imported_extension.dart';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/data/services/public_video_resolver.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/media/guarded_mp4_session.dart';

const _media = 'https://video.example.org:183/videos/test.mp4?t=1';

class _Transport extends EpisodeDownloadTransport {
  _Transport(this.local);
  final Uri local;
  @override
  HttpClient openMediaClient({
    Duration timeout = const Duration(seconds: 10),
  }) => _LocalClient(local);
}

class _LocalClient implements HttpClient {
  _LocalClient(this.local);
  final Uri local;
  final _client = HttpClient()..findProxy = (_) => 'DIRECT';
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.toString(), _media);
    return _client.openUrl(method, local);
  }

  @override
  void close({bool force = false}) => _client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('only progressive MP4 media get the exception', () async {
    expect(ImportedExtension.web(_media), isFalse);
    expect(EpisodePlaybackOptions.alternateMp4(_media), isTrue);
    final watch = ExtensionBangumiWatch(
      type: ExtensionWatchBangumiType.mp4,
      url: _media,
    );
    ImportedExtension.validatePlayback(watch);
    final blocked = throwsA(isA<SourcePageException>());
    for (final type in [
      ExtensionWatchBangumiType.hls,
      ExtensionWatchBangumiType.browser,
      ExtensionWatchBangumiType.torrent,
    ]) {
      expect(
        () => ImportedExtension.validatePlayback(
          ExtensionBangumiWatch(type: type, url: _media),
        ),
        blocked,
      );
    }
    final normal = ExtensionBangumiWatch(
      type: ExtensionWatchBangumiType.mp4,
      url: 'https://video.example.org/file.mp4',
    )..downloadAlternatives = [watch];
    expect(() => ImportedExtension.validatePlayback(normal), blocked);
    for (final bad in [
      'http://media.example:183/a.mp4',
      'https://local:183/a.mp4',
      'https://127.0.0.1:183/a.mp4',
      'https://[::1]:183/a.mp4',
      'https://192.168.1.2:183/a.mp4',
      'https://cdn.local:183/a.mp4',
      'https://cdn.lan:183/a.mp4',
      'https://cdn.internal:183/a.mp4',
      'https://host@cdn.example:183/a.mp4',
      'https://cdn.example:183/playlist.m3u8',
      'https://cdn.example:183/movie.mp4#foo',
      'https://cdn.example:8080/movie.mp4',
      'https://cdn.example:8161/file.mp4',
    ]) {
      expect(EpisodePlaybackOptions.alternateMp4(bad), isFalse, reason: bad);
      expect(
        () => ImportedExtension.validatePlayback(
          ExtensionBangumiWatch(type: ExtensionWatchBangumiType.mp4, url: bad),
        ),
        blocked,
        reason: bad,
      );
    }
    final page = Uri.parse('https://player.example/');
    expect(
      PublicVideoResolver.readPlayerLinks(
        page,
        '<iframe src="$_media"></iframe><div data-player-url="$_media"></div>',
      ),
      isEmpty,
    );
    expect(
      PublicVideoResolver.readPlayerLinks(
        page,
        '<video><source src="$_media"></video>',
      ),
      [Uri.parse(_media)],
    );
    expect(
      (await PublicVideoResolver.resolve(_media))?.type,
      ExtensionWatchBangumiType.mp4,
    );
  });

  group('single-video loopback session', () {
    late HttpServer server;
    late GuardedMp4Session session;
    late HttpClient client;
    late List<HttpRequest> requests;
    var status = 206;
    var mime = 'video/mp4';
    var signature = 'ftyp';
    var invalidRange = false;
    setUp(() async {
      status = 206;
      mime = 'video/mp4';
      signature = 'ftyp';
      invalidRange = false;
      requests = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        requests.add(r);
        final out = r.response..statusCode = status;
        final body = [
          0,
          0,
          0,
          16,
          ...signature.codeUnits,
          ...List.generate(8, (i) => i),
        ];
        final offset = r.headers.value('range') == 'bytes=8-' ? 8 : 0;
        out.headers.contentType = ContentType.parse(mime);
        if (status == 302) out.headers.set('location', 'http://127.0.0.1/no');
        if (status == 206) {
          out.headers.set(
            'content-range',
            invalidRange ? 'bytes 1-16/80' : 'bytes $offset-15/16',
          );
        }
        out.contentLength = body.length - offset;
        if (r.method != 'HEAD') out.add(body.sublist(offset));
        await out.close();
      });
      client = HttpClient()..findProxy = (_) => 'DIRECT';
      session = await GuardedMp4Session.bind(_media, {
        'Referer': 'https://player.example.org/watch?private=1',
        'Cookie': 'example=value',
        'Authorization': 'example',
      }, transport: _Transport(Uri.http('127.0.0.1:${server.port}', '/movie')));
    });
    tearDown(() async {
      await session.close();
      await server.close(force: true);
      client.close(force: true);
    });
    Future<(int, List<int>)> get({
      String? range,
      Uri? uri,
      String method = 'GET',
    }) async {
      final r = await client.openUrl(method, uri ?? session.url);
      if (range != null) r.headers.set('range', range);
      r.headers.set('Cookie', 'should=stay-here');
      final response = await r.close();
      return (
        response.statusCode,
        await response.fold<List<int>>([], (a, b) => a..addAll(b)),
      );
    }

    test(
      'validates the signature, streams ranges and strips credentials',
      () async {
        expect((await get(method: 'HEAD')).$1, 206);
        expect((await get(range: 'bytes=0-')).$2, hasLength(16));
        final seek = await get(range: 'bytes=8-');
        expect(seek.$1, 206);
        expect(seek.$2, List.generate(8, (i) => i));
        expect(
          requests.last.headers.value('referer'),
          'https://player.example.org/',
        );
        expect(requests.last.headers.value('cookie'), isNull);
        expect(requests.last.headers.value('authorization'), isNull);
        await session.close();
        await expectLater(get(), throwsA(isA<IOException>()));
      },
    );
    test(
      'denies arbitrary paths, methods and ranges before connecting',
      () async {
        expect((await get(uri: session.url.replace(path: '/'))).$1, 404);
        expect(
          (await get(uri: session.url.replace(query: 'dst=elsewhere'))).$1,
          404,
        );
        expect((await get(method: 'POST')).$1, 405);
        expect((await get(range: 'bytes=8-')).$1, 416);
        expect((await get(range: 'bytes=0-3,5-7')).$1, 416);
        expect(requests, isEmpty);
      },
    );
    test(
      'rejects redirects, nonmedia, invalid ranges and forged MP4s',
      () async {
        status = 302;
        expect((await get()).$1, 502);
        expect(requests, hasLength(1));
        status = 206;
        mime = 'text/html';
        expect((await get()).$1, 502);
        mime = 'application/octet-stream';
        invalidRange = true;
        expect((await get()).$1, 502);
        invalidRange = false;
        signature = 'html';
        expect((await get()).$1, 502);
        expect((await get(range: 'bytes=8-')).$1, 416);
      },
    );
  });
}
