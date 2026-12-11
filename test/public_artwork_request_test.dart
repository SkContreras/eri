import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/image_request_identity.dart';
import 'package:jiruhub/utils/public_cover_request.dart';
import 'package:jiruhub/views/pages/search/discover_lighting.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/cover.dart';
import 'package:jiruhub/views/widgets/detail/detail_media_gallery.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

void main() {
  const image = 'https://images.example.org/episode.jpg';

  test(
    'public request identity is stable across header spelling and order',
    () {
      final first = PublicCoverRequest.cacheKey(image, {
        'Referer': 'https://source.example.org/title?private=value',
        'Accept': 'image/webp',
        'Cookie': 'secret',
      });
      final second = PublicCoverRequest.cacheKey(' $image ', {
        ' accept ': ' image/webp ',
        'referer': 'https://source.example.org/',
      });
      expect(first, second);
      expect(
        first,
        DiscoverArtworkColors.key(image, {
          'Referer': 'https://source.example.org/another-page',
          'Accept': 'image/webp',
        }),
      );
      expect(first, isNot(contains('private')));
      expect(first, isNot(contains('secret')));
      expect(PublicCoverRequest.cacheKey('file:///private', {}), isNull);
    },
  );

  test('a changed public request is a different decoded and disk image', () {
    ImageProvider<Object> provider(Map<String, String> headers) =>
        DiscoverThumbnail.provider(image, headers, const Size(180, 120), 1);
    final first = provider({'Referer': 'https://source-a.example.org'});
    final second = provider({'Referer': 'https://source-b.example.org'});
    expect(first, isNot(second));
    final a =
        (first as ResizeImage).imageProvider as ExtendedNetworkImageProvider;
    final b =
        (second as ResizeImage).imageProvider as ExtendedNetworkImageProvider;
    expect(a.cacheKey, isNot(b.cacheKey));
    expect(first, provider({'referer': 'https://source-a.example.org/page'}));
    final public = provider({'Cookie': 'private', 'Authorization': 'secret'});
    final clean =
        (public as ResizeImage).imageProvider as ExtendedNetworkImageProvider;
    expect(clean.headers, isNull);
    expect(public, provider({}));
  });

  test(
    'the separate reader cache keeps actual credential contexts isolated',
    () {
      final first = imageRequestCacheKey(image, {'Authorization': 'Bearer A'});
      final second = imageRequestCacheKey(image, {'Authorization': 'Bearer B'});
      expect(first, isNot(second));
      expect(first, isNot(contains('Bearer')));
      expect(
        imageRequestCacheKey(image, {
          'Authorization': 'Bearer A',
          'authorization': 'Bearer B',
        }),
        isNot(imageRequestCacheKey(image, {'authorization': 'Bearer B'})),
      );
    },
  );

  testWidgets(
    'full size artwork also changes image provider with its headers',
    (tester) async {
      Widget fixture(String source) => MaterialApp(
        home: SizedBox(
          width: 200,
          height: 100,
          child: CacheNetWorkImagePic(image, headers: {'Referer': source}),
        ),
      );
      await tester.pumpWidget(fixture('https://source-a.example.org'));
      final first = tester
          .widget<ExtendedImage>(find.byType(ExtendedImage))
          .image;
      await tester.pumpWidget(fixture('https://source-b.example.org'));
      final second = tester
          .widget<ExtendedImage>(find.byType(ExtendedImage))
          .image;
      expect(first, isNot(second));
    },
  );

  testWidgets(
    'home posters pass explicit source headers to the shared renderer',
    (tester) async {
      const headers = {'Referer': 'https://source.example.org'};
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 200,
            height: 300,
            child: HomeMediaPoster(
              title: 'Anime',
              cover: image,
              headers: headers,
              onTap: () {},
            ),
          ),
        ),
      );
      expect(
        tester.widget<MediaPoster>(find.byType(MediaPoster)).headers,
        headers,
      );
    },
  );

  testWidgets(
    'gallery retains source headers in rail and fullscreen only for its URL',
    (tester) async {
      const other = 'https://image.tmdb.org/t/p/w500/independent.jpg';
      const headers = {'Referer': 'https://source.example.org'};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DetailMediaGallery(
              title: 'Anime',
              backdrops: const [],
              posters: const [image, other],
              onTrailer: null,
              imageHeaders: const {image: headers},
            ),
          ),
        ),
      );
      final covers = tester.widgetList<Cover>(find.byType(Cover)).toList();
      expect(covers.first.headers, headers);
      expect(covers.last.headers, isNull);
      await tester.tap(find.byType(InkWell).first);
      await tester.pumpAndSettle();
      final fullscreen = tester.widget<Cover>(
        find.descendant(
          of: find.byType(InteractiveViewer),
          matching: find.byType(Cover),
        ),
      );
      expect(fullscreen.url, image);
      expect(fullscreen.headers, headers);
    },
  );
}
