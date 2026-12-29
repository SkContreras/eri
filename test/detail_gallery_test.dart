import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/data/providers/tmdb_provider.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/tmdb.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/detail/detail_artwork.dart';
import 'package:jiruhub/views/widgets/detail/detail_overview.dart';

class _GalleryController extends GetxController
    implements DetailPageController {
  final metadata = Rxn<TMDBDetail>();

  @override
  TMDBDetail? get tmdbDetail => metadata.value;
  @override
  ExtensionDetail? get detail => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TMDBDetail _metadata(List<String> images, {String? primary}) =>
    TmdbApi.detailFromResponse(1, 'tv', {
      'id': 1,
      'backdrop_path': primary,
      'images': {
        'backdrops': [
          for (final path in images) {'file_path': path},
        ],
      },
    });

void main() {
  tearDown(() => Get.reset());

  test('background headers follow the source and never TMDB', () {
    final source = ExtensionDetail(
      title: 'Sample',
      cover: 'https://source.invalid/poster.jpg',
      headers: {'Referer': 'https://source.invalid/'},
    );
    final supplied = DetailArtwork.background(source, '/background.jpg');
    expect(supplied.url, endsWith('/w1280/background.jpg'));
    expect(supplied.headers, isNull);
    final fallback = DetailArtwork.background(source, '');
    expect(fallback.url, source.cover);
    expect(fallback.headers, source.headers);
  });

  testWidgets('cast avatars skip missing paths and use small images', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            DetailArtwork.portrait(null, 50),
            DetailArtwork.portrait('', 100),
            DetailArtwork.portrait('/actor.jpg', 100),
          ],
        ),
      ),
    );
    final avatar = tester.widget<CacheNetWorkImagePic>(
      find.byType(CacheNetWorkImagePic),
    );
    expect(avatar.url, endsWith('/w185/actor.jpg'));
    expect(avatar.headers, isNull);
    expect(find.byIcon(Icons.person_outline), findsNWidgets(2));
  });

  testWidgets(
    'a cold detail gallery only builds a handful of visible thumbnails',
    (tester) async {
      final controller = _GalleryController()
        ..metadata.value = _metadata(
          List.generate(200, (i) => '/picture-$i.jpg'),
          primary: '/picture-0.jpg',
        );
      Get.put<DetailPageController>(controller);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SizedBox(width: 390, child: DetailOverView())),
        ),
      );
      final pictures = find.byType(CacheNetWorkImagePic, skipOffstage: false);
      expect(pictures.evaluate().length, inInclusiveRange(1, 5));
      final preview = tester.widget<CacheNetWorkImagePic>(pictures.first);
      expect(preview.url, matches(r'/w(300|780|1280)/picture-0.jpg$'));
      expect(preview.fullScreenUrl, endsWith('/original/picture-0.jpg'));
      final list = tester.widget<ListView>(find.byType(ListView));
      expect(list.childrenDelegate.estimatedChildCount, 200);
    },
  );

  testWidgets(
    'extras remain visible without a primary backdrop and clear on update',
    (tester) async {
      final controller = _GalleryController()
        ..metadata.value = _metadata(['  ', '/extra.jpg', ' /extra.jpg ']);
      Get.put<DetailPageController>(controller);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: DetailOverView())),
      );
      expect(find.byType(CacheNetWorkImagePic), findsOneWidget);
      controller.metadata.value = _metadata([]);
      await tester.pump();
      expect(find.byType(ListView), findsNothing);
      expect(find.text('tmdb.backdrops'), findsNothing);
    },
  );
}
