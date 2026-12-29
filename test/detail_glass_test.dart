import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart';
import 'package:jiruhub/views/widgets/shell/neon_background.dart';

void main() {
  testWidgets('the selected shell pattern shows through the episode sheet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final boundary = GlobalKey();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final detail = AnimeDetailView(
      detail: ExtensionDetail(
        title: 'Serie',
        backdrop: 'https://example.org/banner.jpg',
        episodes: [
          ExtensionEpisodeGroup(
            title: 'Temporada 1',
            urls: List.generate(
              30,
              (i) => ExtensionEpisode(name: 'Ep. $i', url: '/$i'),
            ),
          ),
        ],
      ),
      sourceName: 'Fuente',
      scrollController: scroll,
      group: 0,
      onGroup: (_) {},
      onPlay: (_, _) {},
      favorite: false,
      onFavorite: () {},
    );

    Future<List<int>> sample(
      BackgroundPattern pattern, {
      bool banner = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: boundary,
            child: GlassBackground(
              palette: SameeriPalette.fallback,
              pattern: pattern,
              child: detail,
            ),
          ),
        ),
      );
      scroll.jumpTo(banner ? 0 : scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final pixels = await tester.runAsync(() async {
        final image = await box.toImage();
        try {
          final bytes = (await image.toByteData())!;
          if (banner) {
            // A switch of pattern must not alter the artwork, including
            // the solid backing while the image is still downloading.
            return [
              for (int x = 0; x < image.width; x++)
                bytes.getUint32((200 * image.width + x) * 4),
            ];
          }
          // Sample only the empty left margin alongside the episode rows.
          return [
            for (int y = 0; y < image.height; y++)
              bytes.getUint32((y * image.width + 12) * 4),
          ];
        } finally {
          image.dispose();
        }
      });
      return pixels!;
    }

    final banner = await sample(BackgroundPattern.plain, banner: true);
    expect(await sample(BackgroundPattern.prism, banner: true), equals(banner));
    final plain = await sample(BackgroundPattern.plain);
    final prism = await sample(BackgroundPattern.prism);
    expect(prism, isNot(equals(plain)));
    expect(await sample(BackgroundPattern.plain), equals(plain));
  });
}
