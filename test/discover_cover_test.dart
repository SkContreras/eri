import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_cover.dart';
import 'package:jiruhub/data/services/discover_identity.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

import 'discover_catalog_test.dart' show result;

const medium =
    'https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx42-AbCdEf123.jpg';
final large = medium.replaceFirst('/medium/', '/large/');
const manga =
    'https://uploads.mangadex.org/covers/'
    '2164c67f-75ec-42aa-b7a8-3e48d280366f/'
    '92fae668-9e23-4c7c-97aa-a41aec54ffe4.jpg.256.jpg';

ExtensionListItem item(
  String? url, {
  int? id,
  String? year,
  Map<String, String>? headers,
}) => ExtensionListItem(
  title: 'Star',
  url: '/star',
  cover: url,
  releaseDate: year,
  anilistId: id,
  headers: headers,
);

DiscoverCover? plan(
  String? url,
  int width, {
  bool economy = false,
  String? verified,
}) => DiscoverCover.select(
  [item(url)],
  pixelWidth: width,
  economy: economy,
  verifiedCover: verified,
);

void main() {
  test(
    'use the smallest fitting public image and keep the unmodified URL on failure',
    () {
      expect(plan(medium, 100)!.primary.url, contains('/small/'));
      expect(plan(medium, 101)!.primary.url, medium);
      expect(plan(medium, 230)!.fallback, isNull);
      expect(plan(medium, 231)!.primary.url, large);
      expect(plan(medium, 320)!.fallback?.url, medium);
      expect(plan(large, 384)!.fallback, isNull);
      expect(plan(large, 160)!.primary.url, medium);
      expect(plan(large, 256, economy: true)!.primary.url, medium);
      expect(plan(manga, 256)!.primary.url, manga);
      final high = plan(manga, 257)!;
      expect(
        high.primary.url,
        isStoreEdition ? manga : endsWith('.jpg.512.jpg'),
      );
      expect(high.fallback?.url, isStoreEdition ? isNull : manga);
      expect(plan(high.primary.url, 150)!.primary.url, manga);
      expect(plan(high.primary.url, 320, economy: true)!.primary.url, manga);
    },
  );

  test('do not probe unadvertised large covers for standard AniList files', () {
    for (final prefix in ['b', 'n']) {
      final standard = medium.replaceFirst('bx42', '${prefix}42');
      final small = standard.replaceFirst('/medium/', '/small/');
      final explicit = standard.replaceFirst('/medium/', '/large/');
      final card = plan(standard, 320)!;
      expect(card.primary.url, standard);
      expect(card.fallback, isNull);
      expect(plan(small, 320)!.primary.url, standard);
      expect(plan(standard, 100)!.primary.url, small);
      expect(plan(explicit, 320)!.primary.url, explicit);
      expect(plan(null, 320, verified: standard)!.primary.url, standard);
      expect(
        plan(medium.replaceFirst('bx42', '${prefix}x42'), 320)!.primary.url,
        large.replaceFirst('bx42', '${prefix}x42'),
      );
    }
  });

  test('unknown, signed and non-canonical addresses are not rewritten', () {
    for (final url in [
      '$medium?token=abc',
      '$medium#v1',
      '$manga?keep=1',
      medium.replaceFirst('anilist.co', 'anilist.co.invalid'),
      medium.replaceFirst('https:', 'http:'),
      medium.replaceFirst('anilist.co', 'anilist.co:8443'),
      medium.replaceFirst('bx42-', 'placeholder-'),
      manga.replaceFirst('uploads.', 'other.'),
      manga.replaceFirst('.256.jpg', '.jpg'),
      manga.replaceFirst('2164c67f', 'notauuid'),
    ]) {
      final cover = plan(url, 320)!;
      expect(cover.primary.url, url);
      expect(cover.fallback, isNull);
    }
    for (final url in [
      null,
      '',
      'file:///private',
      'https://name:pass@host/image.jpg',
    ]) {
      expect(plan(url, 300), isNull);
    }
  });

  test(
    'metadata must corroborate the non-adult release and never inherits source headers',
    () {
      final index = DiscoverIdentityIndex([
        {
          'id': 42,
          'isAdult': false,
          'coverImage': {'extraLarge': large},
        },
        {
          'id': 43,
          'isAdult': false,
          'coverImage': {'large': large},
        },
        {
          'id': 44,
          'isAdult': true,
          'coverImage': {'large': large.replaceFirst('bx42', 'bx44')},
        },
        {
          'id': 45,
          'coverImage': {'large': large.replaceFirst('bx42', 'bx45')},
        },
      ]);
      expect(index.coverFor(42), large);
      for (final id in [43, 44, 45, 46]) {
        expect(index.coverFor(id), isNull);
      }
      final original = item(
        'https://example.org/poster-100x160.jpg',
        headers: {
          'Cookie': 'ignored',
          'Authorization': 'ignored',
          'Referer': 'https://example.org/a?b=c',
        },
      );
      final better = DiscoverCover.select(
        [original],
        pixelWidth: 300,
        economy: false,
        verifiedCover: index.coverFor(42),
      )!;
      expect(better.primary.url, large);
      expect(better.primary.headers, isNull);
      expect(better.fallback?.url, original.cover);
      expect(better.fallback?.headers, {'Referer': 'https://example.org'});
      expect(plan(null, 170, verified: large)!.primary.url, medium);
      expect(plan(null, 200, verified: 'https://example.org/bad.jpg'), isNull);
      // Already painted artwork must not trigger another download when delayed
      // metadata comes in. Keep the other cover available for failures only.
      const full = 'https://example.org/poster.jpg';
      final stable = plan(full, 300, verified: large)!;
      expect(stable.primary.url, full);
      expect(stable.fallback?.url, large);
    },
  );

  testWidgets(
    'grid uses physical pixels, performance budget and explicit metadata consent',
    (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<MediaPoster> poster({
        double ratio = 1,
        String? url = medium,
        String? year = '2024',
        bool metadata = false,
        bool economy = false,
      }) async {
        tester.view.devicePixelRatio = ratio;
        tester.view.physicalSize = Size(1100 * ratio, 720 * ratio);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TickerMode(
                enabled: false,
                child: UnifiedCatalog(
                  controller: controller,
                  type: null,
                  query: '',
                  sources: [
                    result('A', [item(url, id: 42, year: year)]),
                  ],
                  cachedMedia: [
                    {
                      'id': 42,
                      'isAdult': false,
                      'seasonYear': 2024,
                      'title': const {'romaji': 'Star'},
                      'coverImage': {'extraLarge': large},
                    },
                  ],
                  metadataEnabled: metadata,
                  performanceProfile: economy
                      ? HomePerformanceProfile.economy
                      : HomePerformanceProfile.balanced,
                  onType: (_) {},
                  onSearch: (_) {},
                  onSource: (_) {},
                  onMore: () {},
                ),
              ),
            ),
          ),
        );
        return tester.widget<MediaPoster>(find.byType(MediaPoster).first);
      }

      expect((await poster()).cover, medium);
      expect((await poster(ratio: 2)).cover, large);
      expect((await poster(ratio: 2, economy: true)).cover, medium);
      expect((await poster(url: null)).cover, isNull);
      expect(
        (await poster(url: null, metadata: true, year: null)).cover,
        isNull,
      );
      expect(
        (await poster(url: null, metadata: true, year: '2025')).cover,
        isNull,
      );
      expect((await poster(url: null, metadata: true)).cover, medium);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the second thumbnail mounts only after a failed primary, with no fallback loop',
    (tester) async {
      const size = Size(200, 300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      final cache = PaintingBinding.instance.imageCache;
      Future<Completer<ImageInfo>> pending(String url) async {
        final key = await DiscoverThumbnail.provider(
          url,
          null,
          size,
          1,
        ).obtainKey(ImageConfiguration.empty);
        final response = Completer<ImageInfo>();
        cache.putIfAbsent(
          key,
          () => OneFrameImageStreamCompleter(response.future),
        );
        addTearDown(() => cache.evict(key));
        return response;
      }

      final primary = await pending(large);
      final backup = await pending(medium);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox.fromSize(
              size: size,
              child: DiscoverThumbnail(
                url: large,
                errorFallback: const DiscoverThumbnail(url: medium),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(DiscoverThumbnail), findsOneWidget);
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
      primary.completeError(StateError('unavailable'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(DiscoverThumbnail), findsNWidgets(2));
      expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
      backup.completeError(StateError('unavailable'));
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
