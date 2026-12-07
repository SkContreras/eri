import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/featured_carousel_controller.dart';

void main() {
  testWidgets('rotation can be disabled and manual controls still work', (tester) async {
    final controller = FeaturedCarouselController(3, rotation: false);
    await tester.pump(const Duration(seconds: 20));
    expect(controller.index, 0);
    controller.next();
    expect(controller.index, 1);
    controller.configure(rotation: true, interval: const Duration(seconds: 8));
    await tester.pump(const Duration(seconds: 7));
    expect(controller.index, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(controller.index, 2);
    controller.dispose();
  });
}
