import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/discover_grid_layout.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';

import 'discover_catalog_test.dart' show result;

DiscoverGridLayout forWindow(double width, {double scale = 1}) =>
    DiscoverGridLayout.resolve(width - DiscoverGridLayout.panelPadding.horizontal,
      textScaler: TextScaler.linear(scale));

void main() {
  test('desktop reference widths retain nine immersive columns', () {
    for (final width in [1480.0, 1648.0, 1860.0, 1920.0]) {
      final layout = forWindow(width);
      expect(layout.columns, 9, reason: 'width $width');
      expect(layout.horizontalGap, 18);
      expect(layout.verticalGap, 18);
      expect(layout.cardHeight / layout.cardWidth, closeTo(1.54, .001));
    }
    final reference = forWindow(1648);
    expect(reference.cardWidth, inInclusiveRange(155, 165));
    expect(reference.cardHeight, inInclusiveRange(238, 255));
  });

  test('responsive compact, tablet and ultrawide layouts fit the available width', () {
    final expected = {280.0: 1, 320.0: 2, 390.0: 2, 768.0: 4,
      1024.0: 6, 1280.0: 7, 1480.0: 9, 2560.0: 11, 3840.0: 17};
    for (final entry in expected.entries) {
      final layout = forWindow(entry.key);
      expect(layout.columns, entry.value, reason: 'width ${entry.key}');
      expect(layout.cardWidth, greaterThan(0));
      expect(layout.cardWidth * layout.columns +
        layout.horizontalGap * (layout.columns - 1),
        closeTo(layout.contentWidth, .001));
    }
    for (final width in [0.0, 1.0, 12.0, 32.0, 100.0]) {
      final layout = DiscoverGridLayout.resolve(width);
      expect(layout.columns, 1);
      expect(layout.cardWidth, greaterThan(0));
    }
  });

  test('large text selects fewer columns and preserves extra label height', () {
    final normal = forWindow(1480);
    final large = forWindow(1480, scale: 2);
    expect(large.columns, lessThan(normal.columns));
    expect(large.cardHeight, greaterThan(large.cardWidth * DiscoverGridLayout.posterRatio));
    expect(forWindow(390, scale: 2).columns, 1);
  });

  test('larger cards retain the F thumbnail decode budget', () {
    final layout = forWindow(1860);
    final pixels = DiscoverThumbnail.decodeSize(Size(layout.cardWidth, layout.cardHeight), 3);
    expect(pixels.width, lessThanOrEqualTo(384));
    expect(pixels.height, lessThanOrEqualTo(576));
    expect(DiscoverGridLayout.cacheExtent, 220);
  });

  testWidgets('grid reflows from desktop to narrow and back without changing catalog data', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1648, 928);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final rows = List.generate(80, (i) => ExtensionListItem(
      title: 'Title $i', url: '/$i'));
    final sources = [result('Fixture', rows)];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources: sources, query: '', type: null, controller: controller,
      onSearch: (_) {}, onType: (_) {}, onMore: () {}, onSource: (_) {},
    ))));
    void check(double width, int columns) {
      final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
      expect((grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount).crossAxisCount, columns);
      final first = find.byType(DiscoverPoster).first;
      final size = tester.getSize(first);
      final layout = forWindow(width);
      expect(size.width, closeTo(layout.cardWidth, .01));
      expect(size.height, closeTo(layout.cardHeight, .01));
      expect(find.text('Title 0'), findsOneWidget);
      expect(sources.single.result, same(rows));
      expect(tester.takeException(), isNull);
    }
    check(1648, 9);
    tester.view.physicalSize = const Size(390, 850);
    await tester.pumpAndSettle();
    check(390, 2);
    tester.view.physicalSize = const Size(1648, 928);
    await tester.pumpAndSettle();
    check(1648, 9);
    expect(find.byType(DiscoverPoster).evaluate().length, lessThan(80));
  });

  testWidgets('source-grouped view uses the same grid geometry', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1648, 928);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final sources = [for (final name in ['A', 'B']) result(name, [
      for (var i = 0; i < 3; i++) ExtensionListItem(title: '$name $i', url: '/$i'),
    ])];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources: sources, query: '', type: null, controller: controller,
      onSearch: (_) {}, onType: (_) {}, onMore: () {}, onSource: (_) {},
    ))));
    await tester.tap(find.text('search.by-source'));
    await tester.pumpAndSettle();
    final grids = tester.widgetList<SliverGrid>(find.byType(SliverGrid)).toList();
    expect(grids, hasLength(2));
    for (final grid in grids) {
      final delegate = grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.crossAxisCount, 9);
      expect(delegate.crossAxisSpacing, 18);
    }
    expect(tester.takeException(), isNull);
  });
}
