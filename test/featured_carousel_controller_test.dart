import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_carousel_controller.dart';
import 'package:jiruhub/models/featured.dart';

void main() {
  test('temporary focus transition pauses rotation without destroying the preview', () {
    final controller=FeaturedCarouselController(2,rotation:false);
    var suspended=0;
    controller.beforeSelectionChange=()=>suspended++;
    controller.setActive(false,suspendPreview:false);
    expect(controller.active,isFalse);
    expect(suspended,0);
    // Actual route/lifecycle loss must still suspend, even when already inactive.
    controller.setActive(false);
    expect(suspended,1);
    controller.setActive(true);
    expect(controller.active,isTrue);
    controller.dispose();
  });

  test('current is null for a position without an item', () {
    const item = Featured(title: 'Anime', overview: '', meta: [], backdrop: '',
        reason: '', match: null);
    final carousel = FeaturedCarouselController(2, items: [item],
        initialIndex: 1, rotation: false);
    addTearDown(carousel.dispose);
    expect(carousel.current, isNull);
    carousel.next();
    expect(carousel.current, same(item));
    carousel.next();
    expect(carousel.current, isNull);
  });

  testWidgets('wraps and rotates every twelve seconds', (tester) async {
    final c = FeaturedCarouselController(6);
    c.previous();
    expect(c.index, 5);
    c.next();
    expect(c.index, 0);
    await tester.pump(const Duration(seconds: 12));
    expect(c.index, 1);
    c.dispose();
  });
  testWidgets('hover and inactive state suspend rotation', (tester) async {
    final c = FeaturedCarouselController(3);
    c.hover(true);
    await tester.pump(const Duration(seconds: 24));
    expect(c.index, 0);
    c.hover(false);
    c.setActive(false);
    await tester.pump(const Duration(seconds: 24));
    expect(c.index, 0);
    c.setActive(true);
    await tester.pump(const Duration(seconds: 12));
    expect(c.index, 1);
    c.dispose();
  });
  testWidgets('rapid manual changes reset timer', (tester) async {
    final c = FeaturedCarouselController(6);
    for (var i = 0; i < 30; i++) {
      c.next();
    }
    expect(c.index, 0);
    expect(c.generation, 30);
    await tester.pump(const Duration(seconds: 11));
    expect(c.index, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(c.index, 1);
    c.dispose();
  });
  testWidgets('active trailer prevents premature rotation and restarts image interval', (tester) async {
    final c = FeaturedCarouselController(3);
    c.setMediaBusy(c.generation, true);
    await tester.pump(const Duration(seconds: 20));
    expect(c.index, 0);
    c.setMediaBusy(c.generation, false);
    await tester.pump(const Duration(seconds: 11));
    expect(c.index, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(c.index, 1);
    c.dispose();
  });
  testWidgets('stale media events cannot change current selection timer', (tester) async {
    final c = FeaturedCarouselController(3);
    final old = c.generation;
    c.next();
    c.setMediaBusy(old, true);
    expect(c.mediaBusy, isFalse);
    await tester.pump(const Duration(seconds: 12));
    expect(c.index, 2);
    c.dispose();
  });
  testWidgets('watchdog advances stalled previews and respects hover', (tester) async {
    final c = FeaturedCarouselController(3);
    c.setMediaBusy(c.generation, true);
    c.hover(true);
    await tester.pump(const Duration(seconds: 60));
    expect(c.index, 0);
    c.hover(false);
    await tester.pump(const Duration(seconds: 45));
    expect(c.index, 1);
    expect(c.mediaBusy, isFalse);
    c.dispose();
  });
  testWidgets('only manual navigation skips a title; new matches preserve the selection', (tester) async {
    Featured item(String title) => Featured(title: title, overview: '', meta: [],
        backdrop: '', reason: '', match: null);
    final a = item('A'), b = item('B'), c = item('C');
    final carousel = FeaturedCarouselController.forItems([a]);
    final skipped = <String>[];
    carousel.onManualSkip = (previous) => skipped.add(previous.title);
    carousel.updateItems([a, b]);
    await tester.pump(const Duration(seconds: 12));
    expect(carousel.current, same(b));
    carousel.setMediaBusy(carousel.generation, true);
    carousel.updateItems([b, a, c]);
    expect(carousel.current, same(b));
    expect(carousel.mediaBusy, isTrue);
    await tester.pump(carousel.mediaWatchdog!);
    expect(carousel.current, same(a));
    expect(skipped, isEmpty);
    carousel.select(carousel.index);
    carousel.next();
    carousel.previous();
    carousel.select(0);
    expect(skipped, ['A', 'C', 'A']);
    carousel.dispose();
  });
  testWidgets('full previews hold rotation until playback ends', (tester) async {
    final carousel = FeaturedCarouselController(3)..mediaWatchdog = null;
    carousel.setMediaBusy(carousel.generation, true);
    await tester.pump(const Duration(minutes: 4));
    expect(carousel.index, 0);
    carousel.setMediaBusy(carousel.generation, false);
    await tester.pump(const Duration(seconds: 12));
    expect(carousel.index, 1);
    carousel.dispose();
  });
  testWidgets('initial index, same selection and singleton are safe', (tester) async {
    final c = FeaturedCarouselController(3, initialIndex: 2);
    expect(c.index, 2);
    c.select(2);
    expect(c.generation, 0);
    c.next();
    expect(c.index, 0);
    c.dispose();
    final single = FeaturedCarouselController(1, initialIndex: 7);
    single.previous();
    expect(single.index, 0);
    expect(single.generation, 0);
    single.dispose();
  });
}
