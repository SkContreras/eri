import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/data/services/history_shelf.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:jiruhub/views/widgets/home/continue_watching.dart';
import 'package:jiruhub/views/widgets/home/history_tile.dart';
import 'package:jiruhub/views/widgets/home/watching_history.dart';

History row(int i, {ExtensionType type = ExtensionType.bangumi}) => History()
  ..package = 'source'
  ..url = '/$i'
  ..title = 'Title $i'
  ..type = type
  ..episodeTitle = '2'
  ..episodeId = 1
  ..episodeGroupId = 7
  ..progress = '300'
  ..totalProgress = '1200'
  ..date = DateTime(2026, 1, 1).subtract(Duration(seconds: i));

Widget app(List<History> rows, {ValueChanged<History>? resume,
    Future<void> Function(HistoryEntry, bool)? change, double scale = 1}) =>
    MaterialApp(home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale), disableAnimations: true),
      child: WatchingHistory(
        histories: rows,
        accent: Colors.tealAccent,
        onResume: resume ?? (_) {},
        onChange: change ?? (_, remove) async {},
      ),
    ));

void main() {
  test('keeps the newest verified source without merging readers or lookalikes', () {
    final video = row(0)..title = 'Example Season 3';
    final items = HistoryEntry.group([
      row(1), row(0, type: ExtensionType.manga), row(2)..title = video.title,
      video, row(1),
    ], rootFor: (h) => h.url == '/2' ? null : 10);
    expect(items, hasLength(3));
    final group = items.singleWhere((entry) => entry.sources.length == 2);
    expect(group.history, same(video));
    expect(group.episodeLabel(true), 'T3 · Episodio 2');
    expect(group.progressLabel(true), '25% · 15 min restantes');
    expect(HistoryEntry(row(1)).episodeLabel(true), 'Episodio 2');
  });

  test('a finished source cannot hide another source matching a filter or alias', () {
    final early = row(2)..title = 'Distinct name'..episodeTitle = 'Unfinished episode';
    final late = row(1)..progress = '1200';
    final grouped = HistoryEntry.group([early, late], rootFor: (_) => 42);
    expect(grouped.single.sources, hasLength(2));
    for (final filtered in [
      HistoryEntry.select(grouped, filter: HistoryFilter.pending),
      HistoryEntry.select(grouped, query: 'distinct'),
      HistoryEntry.select(grouped, query: 'unfinished', filter: HistoryFilter.pending),
    ]) {
      expect(filtered.single.history, same(early));
      expect(filtered.single.sources, {(package: early.package, url: early.url)});
    }
    expect(HistoryEntry.select(grouped, query: 'distinct', filter: HistoryFilter.finished), isEmpty);
    expect(grouped.single.history, same(late));
    expect(grouped.single.sources, hasLength(2));
  });

  test('unknown progress, legacy clocks, zero-based reading, combined filters and sort', () {
    final unknown = row(0)..progress = '???';
    final late = row(1)..progress = '16:00';
    final lastPage = row(2, type: ExtensionType.manga)
      ..progress = '9'..totalProgress = '10';
    final novel = row(3, type: ExtensionType.fikushon)
      ..progress = '0'..totalProgress = '10';
    final items = HistoryEntry.group([novel, unknown, late, lastPage], rootFor: (_) => null);
    expect(items.first.fraction, isNull);
    expect(items.last.fraction, .1);
    expect(HistoryEntry.select(items, filter: HistoryFilter.short).single.history, late);
    expect(HistoryEntry.select(items, filter: HistoryFilter.halfway), hasLength(2));
    expect(HistoryEntry.select(items, type: ExtensionType.manga,
        filter: HistoryFilter.finished, query: ' TITLE 2 ').single.history, lastPage);
    expect(HistoryEntry.select(items, filter: HistoryFilter.pending), hasLength(3));
    expect(HistoryEntry.select(items, byProgress: true).map((e) => e.history),
        [lastPage, late, novel, unknown]);
  });

  testWidgets('View all opens a full page and returns to the rail', (tester) async {
    Get.testMode = true;
    Get.put(PaletteController());
    addTearDown(() { Get.reset(); Get.testMode = false; });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ContinueWatching(
      histories: [row(1), row(2, type: ExtensionType.manga)],
    ))));
    await tester.tap(find.text('home.view-all'));
    await tester.pumpAndSettle();
    expect(find.byType(WatchingHistory), findsOneWidget);
    expect(find.byType(HistoryTile), findsNWidgets(2));
    await tester.tap(find.text('Title 1'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('common.close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('home.view-all'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(WatchingHistory), findsNothing);
    expect(find.byType(ContinueWatching), findsOneWidget);
  });

  testWidgets('12000 entries build only the viewport, release old tiles and search all batches',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 880);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final rows = List.generate(12000, (i) => row(i));
    await tester.pumpWidget(app(rows));
    await tester.pumpAndSettle();
    final first = tester.state(find.byType(HistoryTile).first);
    final view = tester.widget<CustomScrollView>(find.byType(CustomScrollView));
    final controller = view.controller!;
    int count() => find.byType(HistoryTile).evaluate().length;
    final initial = count();
    expect(initial, inInclusiveRange(1, 47));
    final end = controller.position.maxScrollExtent;
    controller.jumpTo(end);
    await tester.pumpAndSettle();
    expect(controller.position.maxScrollExtent, greaterThan(end));
    expect(first.mounted, isFalse);
    expect(count(), lessThan(48));
    final after = count();
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Title 95'), findsOneWidget);
    await tester.tap(find.byTooltip('Search history'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), 'title 11999');
    await tester.pumpAndSettle();
    expect(count(), 1);
    expect(find.text('Title 11999'), findsOneWidget);
    expect(controller.offset, 0);
    expect(tester.takeException(), isNull);
    debugPrint('ERI_HISTORY rows=12000 initial=$initial afterScroll=$after firstDisposed=${!first.mounted}');
  });

  testWidgets('sort reverses the visible cards by actual progress and resets to recent',
      (tester) async {
    await tester.pumpWidget(app([row(1), row(2)..progress = '900']));
    await tester.pumpAndSettle();
    String first() => tester.widget<HistoryTile>(find.byType(HistoryTile).first).entry.history.title;
    expect(first(), 'Title 1');
    await tester.tap(find.text('Most recent'));
    await tester.pumpAndSettle();
    expect(first(), 'Title 2');
    await tester.tap(find.text('Most progress'));
    await tester.pumpAndSettle();
    expect(first(), 'Title 1');
  });

  testWidgets('narrow screen, large text, combined filters and empty state',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(340, 920);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(app([
      row(1), row(2, type: ExtensionType.manga), row(3, type: ExtensionType.fikushon),
    ], scale: 1.55));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Novel'));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryTile), findsOneWidget);
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Title 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hover, long press, cancellation and resume are independent', (tester) async {
    final selected = <History>[];
    final updates = <bool>[];
    final h = row(1);
    await tester.pumpWidget(app([h], resume: selected.add,
        change: (entry, remove) async { updates.add(remove); }));
    await tester.pumpAndSettle();
    final card = find.byType(HistoryTile);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(card));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Mark as watched'));
    await tester.pumpAndSettle();
    expect(updates, [false]);
    await mouse.moveTo(Offset.zero);
    await tester.longPress(card);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(updates, [false]);
    await tester.longPress(card);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from history'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(updates, [false, true]);
    expect(selected, isEmpty);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(selected, [h]);
    expect(tester.takeException(), isNull);
  });
}
