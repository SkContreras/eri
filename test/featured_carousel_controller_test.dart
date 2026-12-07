import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_carousel_controller.dart';

void main() {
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
}
