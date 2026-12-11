import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/detail/detail_music_tab.dart';

Widget prebuilt({
  required ValueChanged<TabController> capture,
  required VoidCallback onSelected,
  String label = 'Music data',
  int length = 2,
  int initialIndex = 0,
  int musicIndex = 1,
}) => MaterialApp(
  home: DefaultTabController(
    length: length,
    initialIndex: initialIndex,
    child: Builder(
      builder: (context) {
        capture(DefaultTabController.of(context));
        return Scaffold(
          body: Column(
            children: [
              const Text('Prebuilt adjacent pages'),
              DetailMusicTab(
                index: musicIndex,
                onSelected: onSelected,
                builder: (_, _) => Text(label),
              ),
            ],
          ),
        );
      },
    ),
  ),
);

void main() {
  testWidgets(
    'prebuilt music waits for selection and data rebuilds stay lazy',
    (tester) async {
      late TabController tabs;
      var calls = 0;
      Widget build(String label) => prebuilt(
        capture: (value) => tabs = value,
        onSelected: () => calls++,
        label: label,
      );
      await tester.pumpWidget(build('Initial data'));
      expect(find.text('Initial data'), findsOneWidget);
      expect(calls, 0);
      await tester.pumpWidget(build('New data'));
      expect(calls, 0);
      tabs.animateTo(1);
      await tester.pumpAndSettle();
      expect(calls, 1);
      await tester.pumpWidget(build('Loaded songs'));
      await tester.pumpAndSettle();
      tabs.animateTo(1);
      await tester.pumpAndSettle();
      expect(calls, 1);
      tabs.animateTo(0);
      await tester.pumpAndSettle();
      tabs.animateTo(1);
      await tester.pumpAndSettle();
      expect(calls, 2);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('real tab swipe and tap load music; defer returns to episodes', (
    tester,
  ) async {
    late TabController tabs;
    var selected = 0;
    var deferred = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultTabController(
          length: 2,
          child: Builder(
            builder: (context) {
              tabs = DefaultTabController.of(context);
              return Scaffold(
                appBar: AppBar(
                  bottom: const TabBar(
                    tabs: [
                      Tab(text: 'Episodes'),
                      Tab(text: 'Music'),
                    ],
                  ),
                ),
                body: TabBarView(
                  children: [
                    const Center(child: Text('Episode list')),
                    DetailMusicTab(
                      index: 1,
                      onSelected: () => selected++,
                      onDeferred: () => deferred++,
                      builder: (_, defer) => Center(
                        child: TextButton(
                          onPressed: defer,
                          child: const Text('Not now'),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    expect(selected, 0);
    await tester.drag(find.byType(TabBarView), const Offset(-700, 0));
    await tester.pumpAndSettle();
    expect(tabs.index, 1);
    expect(selected, 1);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(tabs.index, 0);
    expect(deferred, 1);
    expect(selected, 1);
    await tester.tap(find.text('Music'));
    await tester.pumpAndSettle();
    expect(tabs.index, 1);
    expect(selected, 2);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale selection callbacks do not survive leaving or disposal', (
    tester,
  ) async {
    late TabController tabs;
    var selected = 0;
    await tester.pumpWidget(
      prebuilt(capture: (value) => tabs = value, onSelected: () => selected++),
    );
    tabs.index = 1;
    tabs.index = 0;
    await tester.pump();
    expect(selected, 0);
    tabs.index = 1;
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(selected, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'replacement controller keeps active entry and detaches old listener',
    (tester) async {
      late TabController tabs;
      var selected = 0;
      Widget build(int length) => prebuilt(
        length: length,
        capture: (value) => tabs = value,
        onSelected: () => selected++,
      );
      await tester.pumpWidget(build(2));
      tabs.index = 1;
      await tester.pump();
      expect(selected, 1);
      final previous = tabs;
      await tester.pumpWidget(build(3));
      await tester.pumpAndSettle();
      expect(identical(previous, tabs), isFalse);
      expect(tabs.index, 1);
      expect(selected, 1);
      tabs.index = 0;
      await tester.pump();
      tabs.index = 1;
      await tester.pump();
      expect(selected, 2);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('initially selected music signals once after the first frame', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      prebuilt(initialIndex: 1, capture: (_) {}, onSelected: () => selected++),
    );
    expect(selected, 1);
    await tester.pump();
    expect(selected, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
