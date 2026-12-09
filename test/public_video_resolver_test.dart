import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/public_video_resolver.dart';
import 'package:jiruhub/models/extension.dart';

void main() {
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

  test('follows the public MyTsumi player action on its own host', () {
    const markup = '''
      <a id="mytsumi-intro-play" href="/container.php?id=1&amp;open=1">Abrir</a>
    ''';
    expect(
      PublicVideoResolver.readPlayerLinks(
        Uri.parse('https://mytsumi.com/container.php?id=1'),
        markup,
      ).map((uri) => uri.toString()),
      ['https://mytsumi.com/container.php?id=1&open=1'],
    );
    expect(
      PublicVideoResolver.readPlayerLinks(
        Uri.parse('https://other.example/'),
        markup,
      ),
      isEmpty,
    );
  });

  test('reads named HLS metadata published by the OK.ru player', () {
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
      [Uri.parse(stream)],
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
