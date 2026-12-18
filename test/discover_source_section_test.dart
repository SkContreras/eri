import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';

import 'discover_catalog_test.dart' show result;

void main() {
  Finder toggle(String package) =>
      find.byKey(ValueKey('source-toggle-$package'));
  final all = find.text('search.collapse-all');
  final posters = find.byType(DiscoverPoster);
  final bySource = find.text('search.by-source');

  Future<void> show(
    WidgetTester tester, {
    bool reduced = false,
    int size = 3,
    ValueChanged<String>? open,
    double width = 1220,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 940);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final search = TextEditingController();
    addTearDown(search.dispose);
    final sources = [
      for (final name in ['A', 'B', 'C'])
        result(name, [
          for (var i = 0; i < size; i++)
            ExtensionListItem(title: '$name $i', url: '/$name/$i'),
        ]),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              disableAnimations: reduced,
              textScaler: TextScaler.linear(width < 400 ? 1.4 : 1),
            ),
            child: UnifiedCatalog(
              sources: sources,
              query: '',
              type: null,
              controller: search,
              onSearch: (_) {},
              onType: (_) {},
              onMore: () {},
              onSource: open ?? (_) {},
            ),
          ),
        ),
      ),
    );
    expect(all, findsNothing);
    await tester.tap(bySource);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'fold smoothly and reopen a single source, preserving its navigation',
    (tester) async {
      final opened = <String>[];
      await show(tester, open: opened.add);
      double nextY() => tester.getTopLeft(toggle('B')).dy;
      final start = nextY();
      await tester.tap(toggle('A'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125));
      final middle = nextY();
      expect(middle, lessThan(start));
      await tester.pumpAndSettle();
      expect(nextY(), lessThan(middle));
      expect(
        tester
            .widgetList<DiscoverPoster>(posters)
            .any((p) => p.subtitle == 'A'),
        isFalse,
      );
      await tester.tap(find.widgetWithText(TextButton, 'A'));
      expect(opened, ['A']);
      await tester.tap(bySource);
      await tester.pumpAndSettle();
      expect(all, findsNothing);
      await tester.tap(bySource);
      await tester.pumpAndSettle();
      expect(nextY(), lessThan(middle));
      await tester.tap(toggle('A'));
      await tester.pumpAndSettle();
      expect(nextY(), closeTo(start, 1));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'fold all, reopen selectively and reverse an animation on large lazy grids',
    (tester) async {
      await show(tester, size: 300);
      expect(posters.evaluate().length, lessThan(80));
      await tester.tap(all);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      await tester.pumpAndSettle();
      expect(posters, findsNothing);
      expect(find.byType(SliverGrid, skipOffstage: false), findsNothing);
      expect(toggle('C').hitTestable(), findsOneWidget);
      await tester.tap(toggle('B'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(toggle('B'));
      await tester.pumpAndSettle();
      expect(posters, findsNothing);
      await tester.tap(find.text('search.expand-all'));
      await tester.pumpAndSettle();
      expect(find.byType(SliverGrid, skipOffstage: false), findsNWidgets(3));
      expect(posters.evaluate().length, lessThan(80));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('the rest of the header folds too, even after scrolling', (
    tester,
  ) async {
    await show(tester, size: 11);
    final second = toggle('B');
    await tester.ensureVisible(second);
    await tester.pumpAndSettle();
    final center = tester.getCenter(second);
    await tester.tapAt(Offset(1050, center.dy));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(find.byType(SliverGrid, skipOffstage: false), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('respects reduced motion and a narrow viewport', (tester) async {
    await show(tester, width: 355, reduced: true);
    await tester.ensureVisible(toggle('A'));
    await tester.tap(toggle('A'));
    await tester.pump();
    expect(find.byType(SliverGrid, skipOffstage: false), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
}
