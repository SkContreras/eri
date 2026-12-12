import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_sources.dart';

void main() {
  test('Yandex keeps the image and its origin separate and filters invalid links', () {
    final hits = AnimeSceneSources.parse(SceneSource.yandex, jsonEncode({
      'images': [
        {'url': 'file:///tmp/x'},
        {'pageUrl': 'javascript:alert(1)'},
        {'pageUrl': 'https://user:pass@example.org/test'},
        {'pageUrl': 'https://example.org/page', 'url': 'https://cdn.example.org/clean.png',
         'pageTitle': 'Clean frame'},
        {'pageUrl': 'https://example.org/page'},
      ],
    }));
    expect(hits.single.title, 'Clean frame');
    expect(hits.single.image?.path, '/clean.png');
    expect(hits.single.page.path, '/page');
    expect(hits.single.similarity, isNull);
  });

  test('SauceNAO preserves attribution and excludes hidden matches', () {
    final hits = AnimeSceneSources.parse(SceneSource.sauce, jsonEncode({
      'header': {'status': 0},
      'results': [
        {'header': {'similarity': '94.12'}, 'data': {
          'member_name': 'Author', 'title': 'Art',
          'ext_urls': ['file:///tmp/missing', 'https://www.pixiv.net/artworks/1'],
        }},
        {'header': {'hidden': 1}, 'data': {'ext_urls': ['https://example.org/2']}},
      ],
    }));
    expect(hits.single.author, 'Author');
    expect(hits.single.page.host, 'www.pixiv.net');
    expect(hits.single.similarity, 94.12);
  });

  test('IQDB skips the query, parses links and handles a browser challenge', () {
    final hits = AnimeSceneSources.parse(SceneSource.iqdb, '''
      <div id="pages"><table><tr><td>Your image</td></tr></table>
      <table><tr><td><a href="//danbooru.donmai.us/posts/42"><img title="character"></a></td></tr>
      <tr><td>97% similarity</td></tr></table></div>''');
    expect(hits.single.page.toString(), 'https://danbooru.donmai.us/posts/42');
    expect(hits.single.similarity, 97);
    expect(AnimeSceneSources.parse(SceneSource.iqdb, '<p>No relevant matches</p>'), isEmpty);
    expect(() => AnimeSceneSources.parse(SceneSource.iqdb, 'JavaScript required'),
        throwsA(isA<SceneLookupFailure>()));
  });

  test('cancelled or unconfigured searches never start an upload', () async {
    final lookup = AnimeSceneSources();
    addTearDown(lookup.close);
    for (final source in SceneSource.values) {
      final token = CancelToken();
      if (source == SceneSource.iqdb) token.cancel();
      await expectLater(lookup.search(source, Uint8List(12), token),
          throwsA(isA<SceneLookupFailure>().having((e) => e.code, 'code',
              source == SceneSource.iqdb ? 'cancelled' : 'access')));
    }
  });
}
