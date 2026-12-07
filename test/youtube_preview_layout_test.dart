import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/home/youtube_preview_layout.dart';

void main() {
  test('wide layout reserves an independent recommended-size viewport', () {
    final layout = YouTubePreviewGeometry.calculate(1100, 720);
    expect(layout.sideBySide, isTrue);
    expect(layout.recommended, isTrue);
    expect(layout.size.width / layout.size.height, closeTo(16 / 9, .001));
    expect(layout.size.width + YouTubePreviewGeometry.minInfoWidth +
      YouTubePreviewGeometry.gap + 2 * YouTubePreviewGeometry.padding, lessThanOrEqualTo(1100));
  });
  test('compact layout keeps the complete panoramic minimum or falls back', () {
    final compact = YouTubePreviewGeometry.calculate(420, 500);
    expect(compact.sideBySide, isFalse);
    expect(compact.fits, isTrue);
    expect(compact.recommended, isFalse);
    expect(YouTubePreviewGeometry.calculate(350, 500).fits, isFalse);
    expect(YouTubePreviewGeometry.calculate(1000, 220).fits, isFalse);
    expect(YouTubePreviewGeometry.calculate(double.infinity, 500).fits, isFalse);
  });

  for (final width in [1100.0, 420.0, 350.0]) {
    testWidgets('player and information never overlap at width $width', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const surfaceKey = ValueKey('fake-native');
      const infoKey = ValueKey('info');
      const fallbackKey = ValueKey('artwork');
      var closed = false;
      final geometry = YouTubePreviewGeometry.calculate(width, 720);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, child: YouTubePreviewLayout(
          geometry: geometry,
          surface: const ColoredBox(key: surfaceKey, color: Colors.black),
          information: const SizedBox(key: infoKey, width: 250, height: 100),
          fallback: const SizedBox(key: fallbackKey),
          background: Colors.blueGrey,
          onClose: () => closed = true,
        )),
      ))));
      if (!geometry.fits) {
        expect(find.byKey(surfaceKey), findsNothing);
        expect(find.byKey(fallbackKey), findsOneWidget);
        return;
      }
      final rect = tester.getRect(find.byKey(surfaceKey));
      expect(rect.width, greaterThanOrEqualTo(200));
      expect(rect.height, greaterThanOrEqualTo(200));
      expect(rect.overlaps(tester.getRect(find.byKey(infoKey))), isFalse);
      final close = find.byKey(const ValueKey('youtube-close-preview'));
      expect(rect.overlaps(tester.getRect(close)), isFalse);
      expect(find.descendant(of: find.byType(YouTubePreviewLayout), matching: find.byType(Stack)), findsNothing);
      expect(find.descendant(of: find.byType(YouTubePreviewLayout), matching: find.byType(AnimatedOpacity)), findsNothing);
      await tester.tap(close);
      expect(closed, isTrue);
    });
  }
}
