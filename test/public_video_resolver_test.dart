import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/public_video_resolver.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_parse_pool.dart';

void main() {
  test(
    'direct streams bypass the browser and large page parsing is cancellable',
    () async {
      addTearDown(ExtensionParsePool.shared.closeIdle);
      final token = DiscoverCancellation();
      const address = 'https://example.com/video.m3u8?quality=1';
      expect(
        (await PublicVideoResolver.resolve(address, cancellation: token))?.type,
        ExtensionWatchBangumiType.hls,
      );
      final page = Uri.parse('https://example.com/watch');
      final body =
          '<video src="/clip.mp4"></video><script>${'x' * 16000}</script>';
      expect(
        await PublicVideoResolver.extractLinks(page, body, cancellation: token),
        PublicVideoResolver.readPlayerLinks(page, body),
      );
      token.cancel();
      expect(
        await PublicVideoResolver.resolve(address, cancellation: token),
        isNull,
      );
      await expectLater(
        PublicVideoResolver.extractLinks(page, body, cancellation: token),
        throwsA(isA<DiscoverCancelled>()),
      );
    },
  );

  test('reads advertised player links and ignores downloads and scripts', () {
    final page = Uri.parse('https://example.com/episode');
    final result = PublicVideoResolver.readPlayerLinks(page, '''
      <video><source src="/movie.mp4?token=a&amp;lang=es"></video>
      <iframe src="about:blank" data-src="https://player.example/embed"></iframe>
      <button data-player-url="https://cdn.example/master.m3u8">HLS</button>
      <a href="https://cdn.example/download.mp4">Download</a>
      <script>const sample = "https://cdn.example/sample.mp4";</script>
      <iframe src="file:///tmp/test"></iframe>
      <iframe width="0" src="https://stats.example/collect"></iframe>
    ''');

    expect(result.map((uri) => uri.toString()), [
      'https://example.com/movie.mp4?token=a&lang=es',
      'https://player.example/embed',
      'https://cdn.example/master.m3u8',
    ]);
    expect(
      PublicVideoResolver.mediaType(result.first),
      ExtensionWatchBangumiType.mp4,
    );
    expect(
      PublicVideoResolver.mediaType(result.last),
      ExtensionWatchBangumiType.hls,
    );
  });

  test(
    'reads literal episode player lists without evaluating scripts or following download ads',
    () {
      final links = PublicVideoResolver.readPlayerLinks(
        Uri.parse('https://tv.example/episode'),
        r'''
      <script>
        var videos = [["A","https:\/\/player.example\/e\/123",0,0],
          ["B","https://cdn.example/main.m3u8",0],["C","https://cdn.example/fallback.mp4"],
          ["Ad","https://ad.example/download.zip"],["Local","https://127.0.0.1/embed/x"],
          ["Bad","javascript:alert(1)"],["Private","https://me@tv.example/e/a"]];
      </script>
      <script>let videos = [["X", execute("https://bad.example/e/1")]];</script>
      <script src="/external.js">var videos = [["X","https://bad.example/e/2"]];</script>
    ''',
      );
      expect(links.map((u) => u.toString()), [
        'https://player.example/e/123',
        'https://cdn.example/main.m3u8',
        'https://cdn.example/fallback.mp4',
      ]);
    },
  );

  test('only desktop recognizes the MyTsumi action on its own host', () {
    const markup = '''
      <a id="mytsumi-intro-play" href="/container.php?id=1&amp;open=1">Abrir</a>
    ''';
    expect(
      PublicVideoResolver.readPlayerLinks(
        Uri.parse('https://mytsumi.com/container.php?id=1'),
        markup,
      ).map((uri) => uri.toString()),
      isStoreEdition
          ? isEmpty
          : ['https://mytsumi.com/container.php?id=1&open=1'],
    );
    expect(
      PublicVideoResolver.readPlayerLinks(
        Uri.parse('https://other.example/'),
        markup,
      ),
      isEmpty,
    );
  });

  test('only desktop reads the OK.ru player metadata', () {
    const stream = 'https://cdn.example/public.m3u8?video=1';
    final options = jsonEncode({
      'flashvars': {
        'metadata': jsonEncode({'ondemandHls': stream}),
      },
    }).replaceAll('"', '&quot;');
    final content = '<div data-options="$options"></div>';
    expect(
      PublicVideoResolver.readPlayerLinks(
        Uri.parse('https://ok.ru/videoembed/1'),
        content,
      ),
      isStoreEdition ? isEmpty : [Uri.parse(stream)],
    );
    expect(
      PublicVideoResolver.readPlayerLinks(
        Uri.parse('https://other.example/'),
        content,
      ),
      isEmpty,
    );
  });

  test('rejects unsafe or cancelled discovery requests', () async {
    expect(
      await PublicVideoResolver.resolve('file:///tmp/example.mp4'),
      isNull,
    );
    expect(
      await PublicVideoResolver.resolve(
        'https://name:password@example.com/episode',
      ),
      isNull,
    );
    expect(
      await PublicVideoResolver.resolve(
        'https://example.com/',
        isActive: () => false,
      ),
      isNull,
    );
  });
}
