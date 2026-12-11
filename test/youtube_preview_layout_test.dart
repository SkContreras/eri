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

  testWidgets('responsive layout keeps the same native viewport element', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const key=ValueKey('native-surface');
    Future<void> show(double width) => tester.pumpWidget(MaterialApp(home:
      Scaffold(body: Align(alignment:Alignment.topLeft,child:SizedBox(width:width,
        child: YouTubePreviewLayout(height:500,
          geometry:YouTubePreviewGeometry.calculate(width,500),
          backdrop:const ColoredBox(color:Colors.amber),
          surface:const ColoredBox(key:key,color:Colors.black),
          information:const SizedBox(height:50,width:200),
          fallback:const SizedBox(),onClose:(){}))))));
    await show(1100);
    final element=tester.element(find.byKey(key));
    await show(420);
    expect(tester.element(find.byKey(key)),same(element));
    expect(tester.getSize(find.byKey(key)).height,greaterThanOrEqualTo(200));
    await show(1100);
    expect(tester.element(find.byKey(key)),same(element));
    expect(tester.takeException(),isNull);
  });

  for (final width in [1100.0, 420.0, 350.0]) {
    testWidgets('artwork and Hero bounds survive a preview attempt at width $width', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const height = 360.0;
      const surfaceKey = ValueKey('fake-native');
      const artworkKey = ValueKey('artwork');
      const infoKey = ValueKey('info');
      const fallbackKey = ValueKey('normal-info');
      var closed = false;
      final geometry = YouTubePreviewGeometry.calculate(width, height);

      Future<void> pumpHero(Widget? surface) => tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: YouTubePreviewLayout(
            height: height,
            geometry: geometry,
            backdrop: const ColoredBox(key: artworkKey, color: Colors.amber),
            surface: surface,
            information: const SizedBox(key: infoKey, width: 250, height: 100),
            fallback: const SizedBox(key: fallbackKey),
            onClose: () => closed = true,
          )),
        )),
      ));

      await pumpHero(null);
      final artwork = find.byKey(artworkKey);
      final element = tester.element(artwork);
      final hero = find.byType(YouTubePreviewLayout);
      final bounds = tester.getRect(hero);
      expect(bounds.size, Size(width, height));

      // The WebView attaches before the first playback event.
      await pumpHero(const ColoredBox(key: surfaceKey, color: Colors.black));
      expect(tester.element(artwork), same(element));
      expect(tester.getRect(artwork), bounds);
      expect(tester.getRect(hero), bounds);
      expect(artwork.hitTestable(at: const Alignment(-.99, -.99)), findsOneWidget);
      final surface = find.byKey(surfaceKey);
      expect(geometry.fits, width != 350);
      if (!geometry.fits) {
        expect(surface, findsNothing);
        expect(find.byKey(fallbackKey), findsOneWidget);
        return;
      }
      final rect = tester.getRect(surface);
      expect(rect.width, closeTo(geometry.size.width, .001));
      expect(rect.height, closeTo(geometry.size.height, .001));
      expect(rect.width / rect.height, closeTo(16 / 9, .001));
      expect(rect.height, greaterThanOrEqualTo(200));
      expect(bounds.intersect(rect), rect);
      expect(surface.hitTestable(), findsOneWidget);
      expect(rect.overlaps(tester.getRect(find.byKey(infoKey))), isFalse);
      final close = find.byKey(const ValueKey('youtube-close-preview'));
      expect(rect.overlaps(tester.getRect(close)), isFalse);
      expect(find.descendant(of: hero, matching: find.byType(AnimatedOpacity)), findsNothing);
      await tester.tap(close);
      expect(closed, isTrue);

      // Closing or failing before playback removes only the native surface.
      await pumpHero(null);
      expect(surface, findsNothing);
      expect(find.byKey(fallbackKey), findsOneWidget);
      expect(tester.element(artwork), same(element));
      expect(tester.getRect(hero), bounds);
      expect(tester.takeException(), isNull);
    });
  }
}
