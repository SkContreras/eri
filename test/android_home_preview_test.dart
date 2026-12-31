import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/home/youtube_preview_layout.dart';
import 'package:jiruhub/services/media/android_home_preview.dart';
import 'package:jiruhub/models/trailer_error.dart';

void main() {
  test('rejects invalid IDs before constructing an Android WebView', () async {
    final host = AndroidHomePreview('com.skcontreras.eri');
    await expectLater(host.loadVideo('bad?id'), throwsA(isA<TrailerError>()));
    await host.dispose();
    await host.dispose();
  });

  test('insufficient space leaves artwork in place', () {
    expect(mobilePreviewBounds(const Size(199, 360), 800), isNull);
    expect(mobilePreviewBounds(const Size(320, 259), 800), isNull);
    expect(mobilePreviewBounds(const Size(320, 360), 199), isNull);
  });

  testWidgets('the video and actions share a fixed card without overlapping', (
    t,
  ) async {
    var opened = 0;
    var closed = 0;
    for (final width in [200.0, 260.0, 320.0, 458.0, 760.0]) {
      final rect = mobilePreviewBounds(Size(width, 360), 800)!;
      const key = ValueKey('surface');
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: MobileTrailerCard(
                height: 360,
                bounds: rect,
                player: const ColoredBox(key: key, color: Colors.black),
                title: 'Tensei Shitara Slime Datta Ken Season 3',
                accent: Colors.blue,
                onView: () => opened++,
                onClose: () => closed++,
              ),
            ),
          ),
        ),
      );
      final video = t.getRect(find.byKey(key));
      expect(video.size, Size(width, 300));
      expect(t.getSize(find.byType(MobileTrailerCard)).height, 360);
      expect(
        t.getRect(find.byType(TextButton)).top,
        greaterThanOrEqualTo(video.bottom),
      );
      await t.tap(find.byType(TextButton));
      await t.tap(find.byTooltip('Volver a la portada'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }
    expect(opened, 5);
    expect(closed, 5);
  });
}
