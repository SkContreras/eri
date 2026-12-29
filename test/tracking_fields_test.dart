import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/dialogs/date_tile_dialog.dart';
import 'package:jiruhub/views/dialogs/number_tile_dialog.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(child: SizedBox(width: 180, height: 60, child: child)),
  ),
);

void main() {
  testWidgets('a blank or invalid score never crashes or overwrites progress', (
    tester,
  ) async {
    double? saved;
    var clears = 0;
    await tester.pumpWidget(
      _host(
        NumberTileDialog(
          title: 'Score',
          value: 7.5,
          min: 0,
          max: 10,
          onChange: (value) => saved = value,
          onClear: () => clears++,
        ),
      ),
    );
    await tester.tap(find.byType(NumberTileDialog));
    await tester.pumpAndSettle();
    for (final text in ['', '-', 'bad', 'NaN', 'Infinity', '1e999']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    }
    expect(saved, isNull);
    expect(clears, 0);
    await tester.enterText(find.byType(TextField), '8,5');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(saved, 8.5);
    expect(clears, 0);
  });

  testWidgets('an unknown value starts empty and valid input respects bounds', (
    tester,
  ) async {
    double? saved;
    await tester.pumpWidget(
      _host(
        NumberTileDialog(
          title: 'Episodes',
          value: null,
          min: 0,
          max: 12,
          onChange: (value) => saved = value,
          onClear: () => saved = null,
        ),
      ),
    );
    for (final (input, expected) in [('45', 12.0), ('-1', 0.0)]) {
      await tester.tap(find.byType(NumberTileDialog));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await tester.enterText(find.byType(TextField), input);
      await tester.pump();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(saved, expected);
    }
  });

  testWidgets(
    'dismissing the date picker keeps the date until explicitly cleared',
    (tester) async {
      final selected = DateTime(2026, 12, 20);
      DateTime? saved = selected;
      await tester.pumpWidget(
        _host(
          DateTileDialog(
            title: 'Started',
            value: selected,
            onChange: (value) => saved = value,
            onClear: () => saved = null,
          ),
        ),
      );
      await tester.tap(find.text('2026-12-20'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(saved, selected);
      await tester.tap(find.byTooltip('common.clear'));
      await tester.pumpAndSettle();
      expect(saved, isNull);
    },
  );
}
