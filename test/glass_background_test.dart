import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/shell/neon_background.dart';

void main() {
  late PaletteController controller;
  final appearance = Appearance.shared;
  final warm = SameeriPalette.fromArtwork(Colors.red, Colors.cyan);
  final cool = SameeriPalette.fromArtwork(Colors.blue, Colors.orange);
  setUp(() {
    controller = Get.put(PaletteController());
    controller.palette.value = warm;
  });
  tearDown(() {
    Get.reset();
    appearance.values.value = {...Appearance.defaults};
    appearance.pattern.value = BackgroundPattern.prism;
  });

  Widget shell({bool reduceMotion = false}) => MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: const Directionality(
      textDirection: TextDirection.ltr,
      child: NeonBackground(child: SizedBox.expand()),
    ),
  );

  Color corner(WidgetTester tester) {
    final box = tester.widget<DecoratedBox>(
      find.descendant(
        of: find.byType(GlassBackground),
        matching: find.byType(DecoratedBox),
      ),
    );
    return (box.decoration as BoxDecoration).gradient!.colors.first;
  }

  testWidgets('banner tint changes the background, then the transition stops', (
    tester,
  ) async {
    await tester.pumpWidget(shell());
    final red = corner(tester);
    expect(red.r - red.b, greaterThan(.24));
    controller.palette.value = cool;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(corner(tester), isNot(red));
    await tester.pumpAndSettle();
    final blue = corner(tester);
    expect(blue.b - blue.r, greaterThan(.24));
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets(
    'fixed palettes override artwork and reduce motion is immediate',
    (tester) async {
      await tester.pumpWidget(shell(reduceMotion: true));
      final warmCorner = corner(tester);
      final owner = Object();
      controller.showArtwork(owner, cool);
      await tester.pump();
      expect(corner(tester).b, greaterThan(corner(tester).r));
      appearance.values.value = {...Appearance.defaults, 'palette': 'amber'};
      await tester.pump();
      final fixed = corner(tester);
      controller.showArtwork(owner, null);
      await tester.pump();
      expect(corner(tester), fixed);
      appearance.values.value = {...Appearance.defaults};
      await tester.pump();
      expect(corner(tester), warmCorner);
      expect(find.byType(AnimatedContainer), findsNothing);
    },
  );

  testWidgets('patterns change without replacing content or losing tint', (
    tester,
  ) async {
    await tester.pumpWidget(shell());
    final start = corner(tester);
    final content = tester.element(find.byType(SizedBox));
    for (final pattern in BackgroundPattern.values) {
      appearance.pattern.value = pattern;
      await tester.pumpAndSettle();
      expect(corner(tester), start);
      expect(tester.element(find.byType(SizedBox)), same(content));
      expect(
        find.byType(CustomPaint),
        pattern == BackgroundPattern.plain ? findsNothing : findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
