import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_sources.dart';

import 'anime_scene_lookup_test.dart' show StubHttpAdapter;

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

  test(
    'IQDB turns a corroborated series tag into an editable catalog hint',
    () {
      final hits = AnimeSceneSources.parse(SceneSource.iqdb, '''
      <div id="pages">
        <table><tr><td><a href="https://example.org/1">
          <img title="Rating: s Tags: smile person_(hello_world) hello_world girl"></a>
        </td></tr><tr><td>91% similarity</td></tr></table>
        <table><tr><td><a href="https://example.org/2">
          <img title="Rating: s Tags: person_(guess) other_title"></a>
        </td></tr><tr><td>82% similarity</td></tr></table>
        <table><tr><td><a href="https://example.org/3">
          <img title="Rating: e Tags: hidden"></a>
        </td></tr><tr><td>90% similarity</td></tr></table>
      </div>''');
      expect(hits, hasLength(2));
      expect(hits.first.suggestedTitle, 'hello world');
      expect(hits.first.title, 'hello world');
      expect(hits.last.title, isNot(contains('Rating:')));
      expect(hits.last.suggestedTitle, isNull);
    },
  );

  test('IQDB accepts an empty safe set and never suggests ambiguous tags', () {
    String page(String tags) => '''
      <div id="pages"><table><tr><td><a href="https://example.org/1">
      <img alt="$tags"></a></td></tr><tr><td>95% similarity</td></tr></table></div>''';
    expect(
      AnimeSceneSources.parse(SceneSource.iqdb, page('Rating: q Tags: hide')),
      isEmpty,
    );
    final hits = AnimeSceneSources.parse(
      SceneSource.iqdb,
      page('Rating: s Tags: x_(series_a) series_a y_(series_b) series_b'),
    );
    expect(hits.single.suggestedTitle, isNull);
  });

  test('requests send one normalized frame only to the chosen provider', () async {
    final png = Uint8List.fromList([137, 80, 78, 71]);
    final calls = <RequestOptions>[];
    final lookup = AnimeSceneSources(adapter: StubHttpAdapter((options, body, _) async {
      calls.add(options);
      if (body != null) await body.drain<void>();
      return ResponseBody.fromString(switch (options.uri.host) {
        'saucenao.com' => '{"header":{"status":0},"results":[]}',
        'iqdb.org' => '<div>No relevant matches</div>',
        _ => '{"images":[]}',
      }, 200);
    }));
    addTearDown(lookup.close);
    for (final engine in SceneSource.values) {
      expect(await lookup.search(engine, png, CancelToken(),
          apiKey: 'fixture-key', folder: 'fixture-folder'), isEmpty);
    }
    expect(calls.map((c) => c.uri.host),
        ['searchapi.api.cloud.yandex.net', 'saucenao.com', 'iqdb.org']);
    for (final call in calls) {
      expect(call.followRedirects, isFalse);
      expect(call.uri.query, isEmpty);
      expect(call.method, 'POST');
    }
    expect(calls.first.headers['authorization'], 'Api-Key fixture-key');
    expect((calls.first.data as Map<String, String>)['data'], base64Encode(png));
    for (final call in calls.skip(1)) {
      final form = call.data as FormData;
      expect(form.files.single.value.filename, 'frame.png');
      expect(call.headers.containsKey('authorization'), isFalse);
      expect(form.fields.any((entry) => entry.key == 'api_key'),
          call.uri.host == 'saucenao.com');
    }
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
