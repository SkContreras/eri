import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/stored_artwork_headers.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/jiruhub_detail.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

const _image = 'https://images.example.org/cover.jpg';
const _source = 'https://source.example.org';

JiruHubDetail saved(
  String package,
  String page, {
  String referer = _source,
  DateTime? at,
}) => JiruHubDetail()
  ..package = package
  ..url = page
  ..updateTime = at ?? DateTime(2026)
  ..data = jsonEncode(
    ExtensionDetail(
      title: 'Anime',
      cover: _image,
      headers: {'Referer': '$referer/title?token=private', 'Cookie': 'secret'},
      episodes: [
        ExtensionEpisodeGroup(
          title: 'Episodes',
          urls: [
            ExtensionEpisode(
              name: '1',
              url: '/play/1',
              thumbnail: 'https://images.example.org/still.jpg',
            ),
          ],
        ),
      ],
    ).toJson(),
  );

void main() {
  testWidgets('home starts HTTP only after the local context is ready', (
    tester,
  ) async {
    final pending = Completer<List<JiruHubDetail>>();
    final service = StoredArtworkHeaders(read: (_) => pending.future);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 180,
          height: 280,
          child: HomeMediaPoster(
            title: 'Anime',
            cover: _image,
            sourcePackage: 'a',
            sourceUrl: '/anime',
            headerStore: service,
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.byType(DiscoverThumbnail), findsNothing);
    expect(tester.widget<MediaPoster>(find.byType(MediaPoster)).title, 'Anime');
    pending.complete([saved('a', '/anime')]);
    await tester.pump();
    expect(find.byType(DiscoverThumbnail), findsOneWidget);
    expect(tester.widget<MediaPoster>(find.byType(MediaPoster)).headers, {
      'Referer': _source,
    });
  });

  testWidgets('home ignores old page headers and releases an empty lookup', (
    tester,
  ) async {
    final pending = Completer<List<JiruHubDetail>>();
    final service = StoredArtworkHeaders(
      read: (sources) =>
          sources.first.url == '/old' ? pending.future : Future.value([]),
    );
    Widget fixture(String page) => MaterialApp(
      home: SizedBox(
        width: 180,
        height: 280,
        child: HomeMediaPoster(
          title: 'Anime',
          cover: _image,
          sourcePackage: 'a',
          sourceUrl: page,
          headerStore: service,
          onTap: () {},
        ),
      ),
    );
    await tester.pumpWidget(fixture('/old'));
    await tester.pumpWidget(fixture('/new'));
    pending.complete([saved('a', '/old')]);
    await tester.pumpAndSettle();
    final poster = tester.widget<MediaPoster>(find.byType(MediaPoster));
    expect(poster.cover, _image);
    expect(poster.headers, isNull);
    expect(find.byType(DiscoverThumbnail), findsOneWidget);
  });

  test(
    'visible posters share one indexed batch and repeated requests',
    () async {
      final reads = <List<StoredArtworkSource>>[];
      final service = StoredArtworkHeaders(
        read: (sources) async {
          reads.add(sources);
          return [saved('a', '/anime'), saved('b', '/anime')];
        },
      );
      Future<Map<String, String>?> read(String package) =>
          service.headersFor(package: package, url: '/anime', image: _image);
      final first = read('a');
      expect(read('a'), same(first));
      final second = read('b');
      expect(await first, {'Referer': _source});
      expect(await second, {'Referer': _source});
      expect(reads, [
        [(package: 'a', url: '/anime'), (package: 'b', url: '/anime')],
      ]);
      expect(await read('a'), {'Referer': _source});
      expect(reads, hasLength(1));
    },
  );

  test('headers stay scoped to the source, page and known image', () async {
    final service = StoredArtworkHeaders(
      read: (_) async => [
        saved('a', '/anime'),
        saved('b', '/anime', referer: 'https://other.example.org'),
      ],
    );
    Future<Map<String, String>?> read(
      String package,
      String page,
      String image,
    ) => service.headersFor(package: package, url: page, image: image);
    final values = await Future.wait([
      read('a', '/anime', _image),
      read('b', '/anime', _image),
      read('a', '/wrong-page', _image),
      read('a', '/anime', 'https://image.tmdb.org/t/p/w500/cover.jpg'),
      read('a', '/anime', 'https://images.example.org/still.jpg'),
    ]);
    expect(values, [
      {'Referer': _source},
      {'Referer': 'https://other.example.org'},
      null,
      null,
      {'Referer': _source},
    ]);
  });

  test(
    'closed storage is retryable and local screenshots do not read storage',
    () async {
      var calls = 0;
      final service = StoredArtworkHeaders(
        read: (_) async {
          if (++calls == 1) throw StateError('storage closed');
          return [saved('a', '/anime')];
        },
      );
      expect(
        await service.headersFor(
          package: 'a',
          url: '/anime',
          image: '/tmp/screenshot.jpg',
        ),
        isNull,
      );
      expect(calls, 0);
      Future<Map<String, String>?> read() =>
          service.headersFor(package: 'a', url: '/anime', image: _image);
      expect(await read(), isNull);
      expect(await read(), {'Referer': _source});
      expect(calls, 2);
    },
  );

  test(
    'TTL refreshes changed saved headers and capacity evicts old entries',
    () async {
      var now = DateTime(2026);
      var referer = _source;
      var calls = 0;
      final service = StoredArtworkHeaders(
        capacity: 1,
        clock: () => now,
        read: (sources) async {
          calls++;
          return [
            for (final source in sources)
              saved(source.package, source.url, referer: referer),
          ];
        },
      );
      Future<Map<String, String>?> read(String page) =>
          service.headersFor(package: 'a', url: page, image: _image);
      expect(await read('/first'), {'Referer': _source});
      referer = 'https://changed.example.org';
      now = now.add(const Duration(minutes: 1));
      expect(await read('/first'), {'Referer': referer});
      await read('/second');
      await read('/first');
      expect(calls, 4);
    },
  );

  test('legacy duplicate pages use the most recently saved detail', () async {
    final service = StoredArtworkHeaders(
      read: (_) async => [
        saved(
          'a',
          '/anime',
          referer: 'https://new.example.org',
          at: DateTime(2026),
        ),
        saved(
          'a',
          '/anime',
          referer: 'https://old.example.org',
          at: DateTime(2025),
        ),
      ],
    );
    expect(
      await service.headersFor(package: 'a', url: '/anime', image: _image),
      {'Referer': 'https://new.example.org'},
    );
  });

  test('cards added during a read form a subsequent bounded batch', () async {
    final pending = Completer<List<JiruHubDetail>>();
    var calls = 0;
    final service = StoredArtworkHeaders(
      read: (_) {
        calls++;
        return calls == 1
            ? pending.future
            : Future.value([saved('b', '/anime')]);
      },
    );
    final first = service.headersFor(
      package: 'a',
      url: '/anime',
      image: _image,
    );
    await Future<void>.delayed(Duration.zero);
    final second = service.headersFor(
      package: 'b',
      url: '/anime',
      image: _image,
    );
    pending.complete([saved('a', '/anime')]);
    expect(await first, {'Referer': _source});
    expect(await second, {'Referer': _source});
    expect(calls, 2);
  });
}
