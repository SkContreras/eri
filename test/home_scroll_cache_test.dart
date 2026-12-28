import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';
import 'package:jiruhub/views/widgets/home/home_scroll_cache.dart';

void main() {
  testWidgets('only sustained vertical scrolling holds Home poster strips', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1266, 713);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final vertical = ScrollController();
    final horizontal = ScrollController();
    addTearDown(vertical.dispose);
    addTearDown(horizontal.dispose);
    final progress = ValueNotifier(1);
    addTearDown(progress.dispose);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeScrollCache(
            child: SingleChildScrollView(
              controller: vertical,
              child: Column(
                children: [
                  const SizedBox(height: 80),
                  HomePosterRail(
                    itemCount: 20,
                    controller: horizontal,
                    itemBuilder: (context, i) => GestureDetector(
                      onTap: () => taps++,
                      child: Center(
                        child: ValueListenableBuilder<int>(
                          valueListenable: progress,
                          builder: (_, n, _) => Text('Poster $i · $n%'),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 1000),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final cache = tester
        .widget<SnapshotWidget>(
          find.descendant(
            of: find.byType(HomePosterRail),
            matching: find.byType(SnapshotWidget),
          ),
        )
        .controller;
    void wheel() => vertical.position.pointerScroll(10);
    wheel();
    await tester.pump(const Duration(milliseconds: 40));
    expect(cache.allowSnapshotting, isFalse);
    wheel();
    await tester.pump();
    expect(cache.allowSnapshotting, isTrue);
    progress.value = 2;
    await tester.pump(const Duration(milliseconds: 121));
    expect(cache.allowSnapshotting, isFalse);
    expect(find.text('Poster 0 · 2%'), findsOneWidget);
    wheel();
    wheel();
    await tester.pump();
    expect(cache.allowSnapshotting, isTrue);
    await tester.tap(find.text('Poster 0 · 2%'));
    await tester.pump();
    expect(cache.allowSnapshotting, isFalse);
    expect(taps, 1);
    wheel();
    wheel();
    horizontal.position.pointerScroll(80);
    await tester.pump();
    expect(cache.allowSnapshotting, isFalse);
    expect(horizontal.offset, 80);
    wheel();
    wheel();
    await tester.pump();
    expect(cache.allowSnapshotting, isTrue);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(3798, 2139);
    await tester.pump();
    final large = tester
        .widget<SnapshotWidget>(
          find.descendant(
            of: find.byType(HomePosterRail),
            matching: find.byType(SnapshotWidget),
          ),
        )
        .controller;
    expect(large.allowSnapshotting, isFalse);
    expect(horizontal.offset, 80);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isWindows);
}
