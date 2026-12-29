import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/anime_character_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_lookup.dart';
import 'package:jiruhub/data/services/anime_scene_titles.dart';

import 'anime_scene_lookup_test.dart'
    show StubHttpAdapter, failure, jsonResponse;

const _models = {
  'code': 0,
  'data': [
    {'id': 'retired', 'enabled': false, 'default': true},
    {'id': 'fallback', 'enabled': true},
    {'id': 'active-1.0', 'enabled': true, 'default': true},
  ],
};

const _good = {'work': 'Example', 'character': 'A'};
const _result = {
  'code': 17720,
  'data': [
    {
      'not_confident': false,
      'character': [_good],
    },
  ],
};

void main() {
  final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 10]);

  test('only a currently enabled model can receive a frame', () {
    expect(AnimeCharacterLookup.selectModel(_models), 'active-1.0');
    expect(
      AnimeCharacterLookup.selectModel({
        'code': 200,
        'data': [
          {'id': 'backup', 'enabled': true},
          {'id': 'unsafe/path', 'default': true, 'enabled': true},
        ],
      }),
      'backup',
    );
    expect(
      () => AnimeCharacterLookup.selectModel({
        'code': 0,
        'data': [
          {'id': 'old', 'enabled': false},
        ],
      }),
      failure('providerUnavailable'),
    );
  });

  test(
    'deduplicates across faces, prioritizes confident hits and skips invalid text',
    () {
      final hits = AnimeCharacterLookup.parse({
        'code': 0,
        'data': [
          {
            'not_confident': true,
            'character': [
              _good,
              {'work': 'Example', 'character': 'B'},
            ],
          },
          {
            'not_confident': false,
            'character': [
              _good,
              {'work': 'Unknown', 'character': 'C'},
              {'work': '\u202eSpoof', 'character': 'D'},
            ],
          },
          {
            'character': [
              {'work': '  Other  ', 'character': ' A '},
              {'work': '', 'character': 'E'},
            ],
          },
          {'character': 123},
        ],
      });
      expect(hits.map((h) => (h.work, h.character, h.uncertain)), [
        ('Example', 'A', false),
        ('Example', 'B', true),
        ('Unknown', 'C', true),
        ('Other', 'A', true),
      ]);
      expect(
        AnimeCharacterLookup.parse({'code': 200, 'data': <Object?>[]}),
        isEmpty,
      );
      expect(
        () => AnimeCharacterLookup.parse(null),
        failure('providerResponse'),
      );
      expect(
        () => AnimeCharacterLookup.parse({
          'code': 0,
          'data': <String, Object?>{},
        }),
        failure('providerResponse'),
      );
      expect(
        () => AnimeCharacterLookup.parse({'code': 17708}),
        failure('tooManyFaces'),
      );
      expect(
        () => AnimeCharacterLookup.parse({'code': 17728}),
        failure('quota'),
      );
    },
  );

  test(
    'uses only one PNG per explicit search, no credentials, cookies, redirects or query',
    () async {
      final calls = <RequestOptions>[];
      final lookup = AnimeCharacterLookup(
        adapter: StubHttpAdapter((options, body, _) async {
          calls.add(options);
          if (body != null) await body.drain<void>();
          return jsonResponse(options.method == 'GET' ? _models : _result);
        }),
      );
      addTearDown(lookup.close);
      expect(calls, isEmpty);
      for (var i = 0; i < 2; i++) {
        final frame = Uint8List.fromList(png)..last += i;
        final hits = await lookup.search(frame, CancelToken());
        expect(hits.single.work, 'Example');
      }
      expect(calls.map((call) => call.uri.path), [
        '/v1/model/list',
        '/v1/search',
        '/v1/search',
      ]);
      expect(calls.map((call) => call.method), ['GET', 'POST', 'POST']);
      expect(calls.first.data, isNull);
      for (final call in calls) {
        expect(call.uri.origin, 'https://api.animetrace.com');
        expect(call.uri.query, isEmpty);
        expect(call.followRedirects, isFalse);
        expect(
          call.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('authorization')),
        );
        expect(
          call.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('cookie')),
        );
      }
      for (final call in calls.skip(1)) {
        final form = call.data as FormData;
        expect(Map.fromEntries(form.fields), {
          'model': 'active-1.0',
          'is_multi': '1',
          'ai_detect': '0',
        });
        expect(form.files.single.key, 'file');
        expect(form.files.single.value.filename, 'frame.png');
        expect(form.files.single.value.contentType.toString(), 'image/png');
        expect(form.files.single.value.length, png.length);
      }
    },
  );

  test(
    'disabled models, cancellation and invalid input never start an upload',
    () async {
      final calls = <String>[];
      final lookup = AnimeCharacterLookup(
        adapter: StubHttpAdapter((options, body, _) async {
          calls.add(options.method);
          return jsonResponse({'code': 0, 'data': <Object?>[]});
        }),
      );
      addTearDown(lookup.close);
      await expectLater(
        lookup.search(png, CancelToken()..cancel()),
        failure('cancelled'),
      );
      await expectLater(
        lookup.search(Uint8List(0), CancelToken()),
        failure('imageSize'),
      );
      await expectLater(
        lookup.search(Uint8List(sceneUploadLimit + 1), CancelToken()),
        failure('imageSize'),
      );
      expect(calls, isEmpty);
      await expectLater(
        lookup.search(png, CancelToken()),
        failure('providerUnavailable'),
      );
      expect(calls, ['GET']);
    },
  );

  test('cancelling a model request prevents a late frame upload', () async {
    final started = Completer<void>();
    final pending = Completer<ResponseBody>();
    final lookup = AnimeCharacterLookup(
      adapter: StubHttpAdapter((options, body, _) {
        expect(options.method, 'GET');
        started.complete();
        return pending.future;
      }),
    );
    addTearDown(lookup.close);
    final token = CancelToken();
    final done = expectLater(lookup.search(png, token), failure('cancelled'));
    await started.future;
    token.cancel();
    pending.complete(jsonResponse(_models));
    await done;
  });

  for (final item in [
    (302, 'providerUnavailable'),
    (413, 'imageSize'),
    (429, 'quota'),
    (503, 'providerUnavailable'),
  ]) {
    test(
      'HTTP ${item.$1} does not send a second request to another provider',
      () async {
        var uploads = 0;
        final lookup = AnimeCharacterLookup(
          adapter: StubHttpAdapter((options, body, _) async {
            if (options.method == 'GET') return jsonResponse(_models);
            uploads++;
            if (body != null) await body.drain<void>();
            return ResponseBody.fromString(
              '',
              item.$1,
              headers: {
                'location': ['https://other.test/'],
              },
            );
          }),
        );
        addTearDown(lookup.close);
        await expectLater(lookup.search(png, CancelToken()), failure(item.$2));
        expect(uploads, 1);
      },
    );
  }

  test(
    'large and invalid JSON are rejected without uploading the image',
    () async {
      for (final input in ['{', ' ' * (512 * 1024 + 1)]) {
        final lookup = AnimeCharacterLookup(
          adapter: StubHttpAdapter((options, body, _) async {
            expect(options.method, 'GET');
            return ResponseBody.fromString(input, 200);
          }),
        );
        addTearDown(lookup.close);
        await expectLater(
          lookup.search(png, CancelToken()),
          failure('providerResponse'),
        );
      }
    },
  );

  test(
    'a result is reused for five minutes without a second POST, including empty hits',
    () async {
      var now = DateTime.utc(2026, 1, 2);
      var posts = 0;
      final lookup = AnimeCharacterLookup(
        clock: () => now,
        adapter: StubHttpAdapter((options, body, _) async {
          if (options.method == 'GET') return jsonResponse(_models);
          posts++;
          return jsonResponse({'code': 0, 'data': <Object?>[]});
        }),
      );
      addTearDown(lookup.close);
      expect(await lookup.search(png, CancelToken()), isEmpty);
      now = now.add(const Duration(minutes: 4));
      expect(
        await lookup.search(Uint8List.fromList(png), CancelToken()),
        isEmpty,
      );
      expect(posts, 1);
      now = now.add(const Duration(minutes: 1));
      expect(await lookup.search(png, CancelToken()), isEmpty);
      expect(posts, 2);
    },
  );

  for (final format in ['seconds', 'date', 'missing', 'invalid', 'body']) {
    test(
      'AnimeTrace cooldown with $format Retry-After preserves prior hits',
      () async {
        var now = DateTime.utc(2026, 1, 2);
        final delay = switch (format) {
          'seconds' || 'date' || 'body' => 120,
          _ => 60,
        };
        final retry = now.add(Duration(seconds: delay));
        final header = switch (format) {
          'date' => HttpDate.format(retry),
          'seconds' || 'body' => '120',
          'invalid' => 'unknown',
          _ => null,
        };
        var posts = 0;
        final lookup = AnimeCharacterLookup(
          clock: () => now,
          adapter: StubHttpAdapter((options, body, _) async {
            if (options.method == 'GET') return jsonResponse(_models);
            posts++;
            if (posts != 2) return jsonResponse(_result);
            return ResponseBody.fromString(
              '{"code":17728}',
              format == 'body' ? 200 : 429,
              headers: {
                if (header != null) 'retry-after': [header],
              },
            );
          }),
        );
        addTearDown(lookup.close);
        await lookup.search(png, CancelToken());
        final other = Uint8List.fromList(png)..last = 91;
        await expectLater(
          lookup.search(other, CancelToken()),
          failure('quota'),
        );
        expect(lookup.reportedWait, delay == 120);
        expect(lookup.retryAt!.isAtSameMomentAs(retry), isTrue);
        expect(
          (await lookup.search(png, CancelToken())).single.work,
          'Example',
        );
        now = retry.subtract(const Duration(seconds: 1));
        await expectLater(
          lookup.search(other, CancelToken()),
          failure('quota'),
        );
        expect(posts, 2);
        now = retry;
        expect(
          (await lookup.search(other, CancelToken())).single.work,
          'Example',
        );
        expect(posts, 3);
        expect(lookup.retryAt, isNull);
      },
    );
  }

  test(
    'an application quota at model discovery prevents all uploads; busy is distinct',
    () async {
      var calls = 0;
      final lookup = AnimeCharacterLookup(
        adapter: StubHttpAdapter((options, body, _) async {
          calls++;
          expect(options.method, 'GET');
          return jsonResponse({'code': 17728});
        }),
      );
      addTearDown(lookup.close);
      for (var i = 0; i < 2; i++) {
        await expectLater(lookup.search(png, CancelToken()), failure('quota'));
      }
      expect(calls, 1);
      expect(
        () => AnimeCharacterLookup.parse({'code': 17731}),
        failure('providerBusy'),
      );
    },
  );

  test(
    'overlapping taps cannot duplicate a request; cancelled results are not cached',
    () async {
      final cache = CharacterResultCache();
      final token = CancelToken();
      final pending = Completer<List<CharacterMatch>>();
      final done = expectLater(
        cache.lookup(png, token, () => pending.future),
        failure('cancelled'),
      );
      await expectLater(
        cache.lookup(png, CancelToken(), () async => fail('duplicate')),
        failure('busy'),
      );
      token.cancel();
      pending.complete([]);
      await done;
      final hits = await cache.lookup(
        png,
        CancelToken(),
        () async => AnimeCharacterLookup.parse(_result),
      );
      expect(hits.single.work, 'Example');
    },
  );

  test(
    'catalog suggestions keep season punctuation and require a single matching title',
    () async {
      const a = SceneMatch(
        anilistId: 1,
        title: 'Example',
        romaji: 'Romaji',
        nativeTitle: 'アニメ？',
        episode: '1',
        from: 0,
        to: 1,
        similarity: .93,
      );
      const b = SceneMatch(
        anilistId: 2,
        title: 'Another anime',
        romaji: 'Other',
        nativeTitle: 'アニメ？',
        episode: '2',
        from: 0,
        to: 1,
        similarity: .93,
      );
      expect(AnimeSceneTitles.fromScenes('アニメ？', [a, a]), 'Romaji');
      expect(AnimeSceneTitles.fromScenes('アニメ？？', [a]), isNull);
      expect(AnimeSceneTitles.fromScenes('アニメ？', [a, b]), isNull);
      final row = {
        'isAdult': false,
        'title': {'native': 'アニメ？', 'romaji': 'Romaji'},
      };
      expect(AnimeSceneTitles.fromMetadata('アニメ？', [row]), 'Romaji');
      expect(AnimeSceneTitles.fromMetadata('アニメ？', [row, row]), isNull);
      expect(
        AnimeSceneTitles.fromMetadata('アニメ？', [
          {...row, 'isAdult': true},
        ]),
        isNull,
      );
      expect(AnimeSceneTitles.fromMetadata('アニメ？？', [row]), isNull);
      expect(
        await AnimeSceneTitles.forCharacter('No match', [], CancelToken()),
        'No match',
      );
    },
  );
}
