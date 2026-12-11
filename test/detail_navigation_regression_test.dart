import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/widgets/detail/anime_detail_view.dart';
import 'package:jiruhub/views/widgets/media_poster.dart';

import 'anime_detail_test.dart' show fixture, ep;

void main() {
  testWidgets('popping a nested detail restores the previous toolbar', (tester) async {
    final shell = MainController();
    final first = Object(), second = Object();
    shell.showDetailActions(first, const [Text('first')]);
    shell.showDetailActions(second, const [Text('second')]);
    shell.clearDetailActions(first);
    await tester.pump();
    expect((shell.actions.single as Text).data, 'second');
    shell.clearDetailActions(second);
    shell.showDetailActions(first, const [Text('first')]);
    shell.clearDetailActions(second);
    await tester.pump();
    expect((shell.actions.single as Text).data, 'first');
    shell.clearDetailActions(first);
    await tester.pump();
    expect(shell.actions, isEmpty);
  });

  testWidgets('watch now starts episode one even when the source is reversed', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final actions = <(int, int)>[];
    final detail = ExtensionDetail(title: 'Test', episodes: [
      ExtensionEpisodeGroup(title: 'T1', urls: [ep(3), ep(2), ep(1)]),
    ]);
    await tester.pumpWidget(fixture(scroll, detail,
        onPlay: (group, index) => actions.add((group, index))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-resume')));
    expect(actions, [(0, 2)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('same-title releases stay selectable and a repeated URL appears once', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1250, 1080);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final detail = ExtensionDetail(title: 'Return', related: [
      ExtensionListItem(title: 'Return', url: '/second?token=a&edition=b#ch', anilistId: 20),
      ExtensionListItem(title: 'Alternate', url: '/second?token=a&edition=b#ch'),
    ]);
    final chosen = <Object?>[];
    await tester.pumpWidget(fixture(scroll, detail,
      onRelated: (item) => chosen.add(item.url),
      onWork: (work) async { chosen.add(work.anilistId); },
      loadExtras: () async => const DetailMediaExtras(related: [
        DetailWork(title: 'Return', anilistId: 20),
        DetailWork(title: 'Return', anilistId: 32),
      ]),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-tab-related')));
    await tester.pumpAndSettle();
    expect(find.byType(MediaPoster), findsNWidgets(2));
    await tester.tap(find.byType(MediaPoster).first);
    await tester.tap(find.byType(MediaPoster).last);
    expect(chosen, ['/second?token=a&edition=b#ch', 32]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('related grid builds visible items and can reach beyond item 30', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(920, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final detail = ExtensionDetail(title: 'Origin', related: [
      for (var i = 0; i < 55; i++) ExtensionListItem(title: 'Work $i', url: '/work/$i'),
    ]);
    final selected = <String>[];
    await tester.pumpWidget(fixture(scroll, detail,
        onRelated: (item) => selected.add(item.url)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-tab-related')));
    await tester.pumpAndSettle();
    expect(find.byType(MediaPoster).evaluate().length, lessThan(30));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MediaPoster).last);
    expect(selected, ['/work/54']);
    await tester.pumpWidget(const SizedBox());
  });
}
