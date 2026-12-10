import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/detail/detail_appbar_title.dart';
import 'package:jiruhub/views/widgets/detail/detail_background_color.dart';

class _Scroll extends ScrollController {
  double positionValue = 0;
  int listeners = 0;

  @override
  bool get hasClients => true;

  @override
  double get offset => positionValue;

  @override
  void addListener(VoidCallback listener) {
    listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners--;
    super.removeListener(listener);
  }

  void scroll(double offset) {
    positionValue = offset;
    notifyListeners();
  }
}

void main() {
  testWidgets(
    'title rebuilds only across its visibility threshold and detaches',
    (tester) async {
      final first = _Scroll();
      final second = _Scroll();
      Widget page(_Scroll controller) =>
          MaterialApp(home: DetailAppbarTitle('Title', controller: controller));
      await tester.pumpWidget(page(first));
      final element = tester.element(find.byType(DetailAppbarTitle));
      first.scroll(200);
      expect(element.dirty, isFalse);
      first.scroll(300);
      expect(element.dirty, isFalse);
      first.scroll(301);
      expect(element.dirty, isTrue);
      await tester.pump();
      expect(tester.widget<Text>(find.text('Title')).style!.color!.a, 1);
      first.scroll(400);
      expect(element.dirty, isFalse);
      await tester.pumpWidget(page(second));
      expect(first.listeners, 0);
      expect(second.listeners, 1);
      expect(tester.widget<Text>(find.text('Title')).style!.color!.a, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(second.listeners, 0);
      first.scroll(0);
      second.scroll(500);
      expect(tester.takeException(), isNull);
      first.dispose();
      second.dispose();
    },
  );

  testWidgets(
    'background preserves opacity but stops rebuilding beyond its clamp',
    (tester) async {
      final controller = _Scroll();
      await tester.pumpWidget(
        fluent.FluentApp(home: DetailBackgroundColor(controller: controller)),
      );
      final element = tester.element(find.byType(DetailBackgroundColor));
      controller.scroll(128);
      await tester.pump();
      final box = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(DetailBackgroundColor),
          matching: find.byType(DecoratedBox),
        ),
      );
      final gradient =
          (box.decoration as BoxDecoration).gradient! as LinearGradient;
      expect(gradient.colors.first.a, closeTo(128 / 255, .005));
      controller.scroll(255);
      await tester.pump();
      controller.scroll(400);
      expect(element.dirty, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(controller.listeners, 0);
      controller.scroll(50);
      expect(tester.takeException(), isNull);
      controller.dispose();
    },
  );
}
