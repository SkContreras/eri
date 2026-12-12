import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/kitsu_episode_artwork.dart';

const _malId = 48926;
const _kitsuId = '999';

class _Call {
  _Call(this.options);
  final RequestOptions options;
  bool active = true;
  bool cancelled = false;
  bool get mapping => options.uri.path.endsWith('/mappings');
  int get firstNumber => _requestedNumbers(options).first;
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  final calls = <_Call>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final call = _Call(options);
    calls.add(call);
    final cancellation = Completer<ResponseBody>();
    cancelFuture?.then((_) {
      if (!call.active) return;
      call.cancelled = true;
      cancellation.completeError(
        DioException(requestOptions: options, type: DioExceptionType.cancel),
      );
    });
    try {
      return await Future.any([
        Future<ResponseBody>.sync(() => respond(options)),
        cancellation.future,
      ]);
    } finally {
      call.active = false;
    }
  }

  @override
  void close({bool force = false}) {}
}

String _image(
  int number, {
  String release = _kitsuId,
  String size = 'original',
}) => 'https://media.kitsu.app/episode/$number/thumbnail/$release-$size.jpg';

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

Map<String, Object?> _mapping({int malId = _malId, String id = _kitsuId}) => {
  'type': 'mappings',
  'id': '123',
  'attributes': {'externalSite': 'myanimelist/anime', 'externalId': '$malId'},
  'relationships': {
    'item': {
      'data': {'type': 'anime', 'id': id},
    },
  },
};

ResponseBody _mappingResponse({int malId = _malId, String id = _kitsuId}) =>
    _json({
      'data': [_mapping(malId: malId, id: id)],
      'links': {'next': null},
    });

Map<String, Object?> _episode(
  int n, {
  Map<String, Object?>? thumbnail,
  String release = _kitsuId,
}) => {
  'type': 'episodes',
  'id': '$n',
  'attributes': {
    'number': n,
    'thumbnail': thumbnail ?? {'original': _image(n, release: release)},
  },
};

ResponseBody _page(
  RequestOptions options,
  int count, {
  String release = _kitsuId,
  List<int>? numbers,
}) {
  expect(options.uri.path, '/api/edge/episodes');
  expect(options.queryParameters['filter[mediaType]'], 'Anime');
  expect(options.queryParameters['filter[mediaId]'], release);
  final requested = _requestedNumbers(options).toSet();
  final matching =
      (numbers ?? List.generate(count, (index) => index + 1))
          .where(requested.contains)
          .toList()
        ..sort();
  final offset = options.queryParameters['page[offset]'] as int;
  final limit = options.queryParameters['page[limit]'] as int;
  final selected = matching.skip(offset).take(limit).toList();
  return _json({
    'data': [for (final n in selected) _episode(n, release: release)],
    'links': {
      'next': offset + selected.length < matching.length
          ? 'https://kitsu.app/api/edge/episodes?page[offset]=${offset + limit}'
          : null,
    },
  });
}

List<int> _requestedNumbers(RequestOptions options) =>
    (options.queryParameters['filter[number]'] as String)
        .split(',')
        .map(int.parse)
        .toList();

KitsuEpisodeArtwork _provider(
  _Adapter adapter, {
  DateTime Function()? clock,
  Duration requestTimeout = const Duration(seconds: 8),
  Duration pageTtl = const Duration(minutes: 10),
  Duration mappingTtl = const Duration(minutes: 30),
  int maxCachedPages = 64,
  int maxCachedMappings = 64,
}) => KitsuEpisodeArtwork(
  client: Dio()..httpClientAdapter = adapter,
  clock: clock,
  requestTimeout: requestTimeout,
  pageTtl: pageTtl,
  mappingTtl: mappingTtl,
  maxCachedPages: maxCachedPages,
  maxCachedMappings: maxCachedMappings,
);

List<int> _firstNumbers(_Adapter adapter) => [
  for (final call in adapter.calls)
    if (!call.mapping) call.firstNumber,
];

void main() {
  test('links without an item ID do not poison a subsequent lookup', () async {
    var incomplete = true;
    final adapter = _Adapter((options) {
      if (!options.uri.path.endsWith('/mappings')) return _page(options, 2);
      if (!incomplete) return _mappingResponse();
      final row = _mapping();
      row['relationships'] = {
        'item': {'links': {'related': '/mappings/123/item'}},
      };
      return _json({'data': [row]});
    });
    final provider = _provider(adapter);
    final first = provider.request(_malId, 2, 1, 2);
    expect(await first.images, isEmpty);
    expect(first.retryable, isTrue);
    incomplete = false;
    expect((await provider.request(_malId, 2, 1, 2).images)[1], _image(1));
  });

  test('a mapped 24-episode release returns both valid pages', () async {
    final adapter = _Adapter(
      (options) => options.uri.path.endsWith('/mappings')
          ? _mappingResponse()
          : _page(options, 24),
    );
    final images = await _provider(adapter).load(_malId, 24);

    expect(adapter.calls.where((call) => call.mapping).length, 1);
    expect(_firstNumbers(adapter), [1, 21]);
    expect(images.length, 24);
    expect(images[1], _image(1));
    expect(images[24], _image(24));
    expect(() => images[1] = 'changed', throwsUnsupportedError);
    final mapping = adapter.calls.first.options;
    expect(
      mapping.queryParameters['filter[externalSite]'],
      'myanimelist/anime',
    );
    expect(mapping.queryParameters['filter[externalId]'], '$_malId');
    expect(mapping.queryParameters['include'], 'item');
  });

  test(
    'a failed later page retains earlier images and is retried independently',
    () async {
      var fail = true;
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        if (_requestedNumbers(options).first == 21 && fail) {
          fail = false;
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
          );
        }
        return _page(options, 24);
      });
      final provider = _provider(adapter);
      final first = provider.request(_malId, 24, 1, 24);

      final partial = await first.images;
      expect(partial.length, 20);
      expect(partial[1], _image(1));
      expect(partial[20], _image(20));
      expect(first.retryable, isTrue);

      final retry = provider.request(_malId, 24, 1, 24);
      expect((await retry.images).length, 24);
      expect(retry.retryable, isFalse);
      expect(_firstNumbers(adapter), [1, 21, 21]);
      expect(adapter.calls.where((call) => call.mapping).length, 1);
    },
  );

  test(
    'compatibility load includes the existing image for episode 201',
    () async {
      final adapter = _Adapter(
        (options) => options.uri.path.endsWith('/mappings')
            ? _mappingResponse()
            : _page(options, 201),
      );
      final images = await _provider(adapter).load(_malId, 201);
      expect(images.length, 201);
      expect(images[201], _image(201));
      expect(_firstNumbers(adapter).last, 201);
    },
  );

  test(
    'late visible windows request their page without downloading earlier pages',
    () async {
      final adapter = _Adapter(
        (options) => options.uri.path.endsWith('/mappings')
            ? _mappingResponse()
            : _page(options, 600),
      );
      final images = await _provider(
        adapter,
      ).request(_malId, 600, 201, 205).images;

      expect(_firstNumbers(adapter), [201]);
      expect(images.keys, [201, 202, 203, 204, 205]);
      expect(images[201], _image(201));
    },
  );

  test(
    'each demand has a bounded window and returns only requested ordinals',
    () async {
      final adapter = _Adapter(
        (options) => options.uri.path.endsWith('/mappings')
            ? _mappingResponse()
            : _page(options, 600),
      );
      final provider = _provider(adapter);
      final first = await provider.request(_malId, 600, 1, 600).images;
      expect(first.keys, List.generate(40, (index) => index + 1));
      expect(_firstNumbers(adapter), [1, 21]);
      final narrow = await provider.request(_malId, 600, 25, 27).images;
      expect(narrow.keys, [25, 26, 27]);
      expect(_firstNumbers(adapter), [1, 21]);
    },
  );

  test('invalid release and window inputs do not issue requests', () async {
    final adapter = _Adapter(
      (_) => throw StateError('Unexpected network request'),
    );
    final provider = _provider(adapter);
    for (final input in [
      (0, 20, 1, 20),
      (_malId, 0, 1, 20),
      (_malId, 20, 21, 40),
      (_malId, 20, 10, 5),
    ]) {
      expect(
        await provider.request(input.$1, input.$2, input.$3, input.$4).images,
        isEmpty,
      );
    }
    expect(adapter.calls, isEmpty);
  });

  test(
    'concurrent consumers share work and cancelling one preserves the other',
    () async {
      final gate = Completer<ResponseBody>();
      final started = Completer<void>();
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        if (!started.isCompleted) started.complete();
        return gate.future;
      });
      final provider = _provider(adapter);
      final first = provider.request(_malId, 20, 1, 20);
      final second = provider.request(_malId, 20, 1, 20);
      await started.future;

      expect(adapter.calls.length, 2);
      first.cancel();
      first.cancel();
      expect(await first.images, isEmpty);
      expect(first.cancelled, isTrue);
      expect(adapter.calls.last.cancelled, isFalse);

      gate.complete(_page(adapter.calls.last.options, 20));
      expect((await second.images).length, 20);
      expect(second.retryable, isFalse);
      expect(adapter.calls.last.cancelled, isFalse);
      expect(adapter.calls.length, 2);
    },
  );

  test(
    'cancelling the last consumer aborts Dio and allows a fresh retry',
    () async {
      final gate = Completer<ResponseBody>();
      final started = Completer<void>();
      var attempts = 0;
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        attempts++;
        if (attempts > 1) return _page(options, 20);
        started.complete();
        return gate.future;
      });
      final provider = _provider(adapter);
      final first = provider.request(_malId, 20, 1, 20);
      await started.future;
      first.cancel();
      expect(await first.images, isEmpty);
      await Future<void>.delayed(Duration.zero);

      expect(adapter.calls.last.cancelled, isTrue);
      final retry = provider.request(_malId, 20, 1, 20);
      expect((await retry.images).length, 20);
      expect(_firstNumbers(adapter), [1, 1]);
      // A late completion of the abandoned operation cannot poison the cache.
      gate.complete(
        _json({
          'data': <Object?>[],
          'links': {'next': null},
        }),
      );
      expect((await provider.request(_malId, 20, 1, 20).images).length, 20);
      expect(_firstNumbers(adapter), [1, 1]);
    },
  );

  test(
    'deadline cancels the active page and preserves completed earlier pages',
    () async {
      final gate = Completer<ResponseBody>();
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        if (_requestedNumbers(options).first == 1) {
          return _page(options, 24);
        }
        return gate.future;
      });
      final request = _provider(
        adapter,
        requestTimeout: const Duration(milliseconds: 100),
      ).request(_malId, 24, 1, 24);
      final images = await request.images;
      await Future<void>.delayed(Duration.zero);

      expect(images.length, 20);
      expect(request.retryable, isTrue);
      expect(adapter.calls.last.cancelled, isTrue);
      expect(_firstNumbers(adapter), [1, 21]);
      gate.complete(_page(adapter.calls.last.options, 24));
    },
  );

  test(
    'expired pages refresh while an unexpired identity mapping is reused',
    () async {
      var now = DateTime.utc(2026, 1, 1);
      final adapter = _Adapter(
        (options) => options.uri.path.endsWith('/mappings')
            ? _mappingResponse()
            : _page(options, 20),
      );
      final provider = _provider(
        adapter,
        clock: () => now,
        pageTtl: const Duration(seconds: 5),
        mappingTtl: const Duration(seconds: 30),
      );
      await provider.request(_malId, 20, 1, 20).images;
      await provider.request(_malId, 20, 1, 20).images;
      expect(adapter.calls.length, 2);
      now = now.add(const Duration(seconds: 6));
      await provider.request(_malId, 20, 1, 20).images;
      expect(adapter.calls.where((call) => call.mapping).length, 1);
      expect(_firstNumbers(adapter), [1, 1]);
      now = now.add(const Duration(seconds: 25));
      await provider.request(_malId, 20, 1, 20).images;
      expect(adapter.calls.where((call) => call.mapping).length, 2);
      expect(_firstNumbers(adapter), [1, 1, 1]);
    },
  );

  test('LRU budgets bound cached release mappings and episode pages', () async {
    final adapter = _Adapter((options) {
      if (options.uri.path.endsWith('/mappings')) {
        final mal = int.parse(
          options.queryParameters['filter[externalId]'] as String,
        );
        return _mappingResponse(malId: mal, id: '$mal');
      }
      return _page(
        options,
        20,
        release: options.queryParameters['filter[mediaId]'] as String,
      );
    });
    final provider = _provider(
      adapter,
      maxCachedPages: 1,
      maxCachedMappings: 1,
    );
    for (final id in [1, 2, 1]) {
      final images = await provider.request(id, 20, 1, 20).images;
      expect(images[1], _image(1, release: '$id'));
    }
    expect(adapter.calls.where((call) => call.mapping).length, 3);
    expect(_firstNumbers(adapter), [1, 1, 1]);
  });

  test(
    'distinct releases never share episode responses or cached images',
    () async {
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) {
          final mal = int.parse(
            options.queryParameters['filter[externalId]'] as String,
          );
          return _mappingResponse(malId: mal, id: '$mal');
        }
        return _page(
          options,
          20,
          release: options.queryParameters['filter[mediaId]'] as String,
        );
      });
      final provider = _provider(adapter);
      final requests = [
        provider.request(1, 20, 1, 20),
        provider.request(2, 20, 1, 20),
      ];
      final images = await Future.wait(
        requests.map((request) => request.images),
      );
      expect(images[0][1], _image(1, release: '1'));
      expect(images[1][1], _image(1, release: '2'));
      expect(adapter.calls.where((call) => call.mapping).length, 2);
      expect(_firstNumbers(adapter), [1, 1]);
    },
  );

  test(
    'wrong or ambiguous MAL mappings never initiate an episode request',
    () async {
      for (final rows in [
        [_mapping(malId: _malId + 1)],
        [_mapping(), _mapping(id: '1000')],
      ]) {
        final adapter = _Adapter(
          (options) => _json({
            'data': rows,
            'links': {'next': null},
          }),
        );
        final images = await _provider(
          adapter,
        ).request(_malId, 20, 1, 20).images;
        expect(images, isEmpty);
        expect(adapter.calls.length, 1);
        expect(adapter.calls.single.mapping, isTrue);
      }
    },
  );

  test(
    'malformed pages are retryable and never cached as confirmed absence',
    () async {
      var malformed = true;
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        return malformed ? _json({'data': 'not a page'}) : _page(options, 20);
      });
      final provider = _provider(adapter);
      final failed = provider.request(_malId, 20, 1, 20);
      expect(await failed.images, isEmpty);
      expect(failed.retryable, isTrue);
      malformed = false;
      expect((await provider.request(_malId, 20, 1, 20).images).length, 20);
      expect(_firstNumbers(adapter), [1, 1]);
    },
  );

  test(
    'duplicate ordinals across filtered pages never choose an arbitrary image',
    () async {
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        return _page(
          options,
          20,
          numbers: [for (var n = 1; n <= 20; n++) n, 20],
        );
      });
      final images = await _provider(adapter).request(_malId, 20, 1, 20).images;
      expect(images[19], _image(19));
      expect(images.containsKey(20), isFalse);
      expect(images.length, 19);
      expect(
        adapter.calls
            .where((call) => !call.mapping)
            .map((call) => call.options.queryParameters['page[offset]']),
        [0, 20],
      );
    },
  );

  test('episode zero cannot shift a later visible ordinal window', () async {
    final adapter = _Adapter((options) {
      if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
      return _page(options, 240, numbers: [for (var n = 0; n <= 240; n++) n]);
    });
    final images = await _provider(
      adapter,
    ).request(_malId, 240, 201, 220).images;
    expect(images.keys, List.generate(20, (index) => 201 + index));
    expect(images[220], _image(220));
    expect(_firstNumbers(adapter), [201]);
    final query = adapter.calls.last.options.queryParameters;
    expect(query['page[offset]'], 0);
    expect(
      query['filter[number]'],
      List.generate(20, (index) => 201 + index).join(','),
    );
  });

  test(
    'missing rows cannot shift or omit the requested later thumbnails',
    () async {
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        return _page(
          options,
          240,
          numbers: [
            0,
            for (var n = 3; n <= 240; n++)
              if (n != 200) n,
          ],
        );
      });
      final images = await _provider(
        adapter,
      ).request(_malId, 240, 201, 220).images;
      expect(images.keys, List.generate(20, (index) => 201 + index));
      expect(images[201], _image(201));
      expect(images[220], _image(220));
      expect(_firstNumbers(adapter), [201]);
    },
  );

  test(
    'a sparse earlier bucket does not suppress a later requested bucket',
    () async {
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        return _page(options, 40, numbers: [0, 1, 25]);
      });
      final images = await _provider(adapter).request(_malId, 40, 1, 40).images;
      expect(images, {1: _image(1), 25: _image(25)});
      expect(_firstNumbers(adapter), [1, 21]);
    },
  );

  test(
    'unexpected repeated records have a bounded filtered paging budget',
    () async {
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        return _json({
          'data': [for (var n = 0; n < 20; n++) _episode(1)],
          'links': {
            'next': 'https://kitsu.app/api/edge/episodes?page[offset]=more',
          },
        });
      });
      final request = _provider(adapter).request(_malId, 20, 1, 20);
      expect(await request.images, isEmpty);
      expect(request.retryable, isTrue);
      expect(
        adapter.calls
            .where((call) => !call.mapping)
            .map((call) => call.options.queryParameters['page[offset]']),
        [0, 20, 40],
      );
    },
  );

  test(
    'a malformed mapping row is retried rather than negative-cached',
    () async {
      var malformed = true;
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) {
          return malformed
              ? _json({
                  'data': [
                    {'error': 'temporary'},
                  ],
                })
              : _mappingResponse();
        }
        return _page(options, 20);
      });
      final provider = _provider(adapter);
      final failed = provider.request(_malId, 20, 1, 20);
      expect(await failed.images, isEmpty);
      expect(failed.retryable, isTrue);
      malformed = false;
      expect((await provider.request(_malId, 20, 1, 20).images).length, 20);
      expect(adapter.calls.where((call) => call.mapping).length, 2);
    },
  );

  test(
    'small valid thumbnails are preferred and unsafe alternatives are rejected',
    () async {
      final unsafe = [
        'http://media.kitsu.app/episode/1/thumbnail/a.jpg',
        'https://media.kitsu.app.evil.example/episode/1/thumbnail/a.jpg',
        'https://user:password@media.kitsu.app/episode/1/thumbnail/a.jpg',
        'https://media.kitsu.app:444/episode/1/thumbnail/a.jpg',
        'https://media.kitsu.app/episode/1/thumbnail/a.jpg#secret',
        'https://media.kitsu.app/unrelated/a.jpg',
      ];
      final adapter = _Adapter((options) {
        if (options.uri.path.endsWith('/mappings')) return _mappingResponse();
        return _json({
          'data': [
            _episode(
              1,
              thumbnail: {
                'small': _image(1, size: 'small'),
                'original': _image(1),
              },
            ),
            _episode(
              2,
              thumbnail: {'small': unsafe.first, 'original': _image(2)},
            ),
            for (var i = 0; i < unsafe.length; i++)
              _episode(i + 3, thumbnail: {'original': unsafe[i]}),
            _episode(9),
            _episode(9),
            _episode(9),
          ],
          'links': {'next': null},
        });
      });
      final images = await _provider(adapter).request(_malId, 20, 1, 20).images;
      expect(images, {1: _image(1, size: 'small'), 2: _image(2)});
    },
  );
}
