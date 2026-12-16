import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';
import 'package:jiruhub/views/widgets/shell/window_geometry.dart';

void main() {
  testWidgets('music passes the surface to the mini player on pushed details', (tester) async {
    var fullSize = false;
    late final GoRouter router;
    router = GoRouter(routes: [
      ShellRoute(
        builder: (_, __, child) {
          fullSize = musicLibraryVisible(router);
          return Material(child: child);
        },
        routes: [
          for (final path in ['/', '/music', '/search', '/detail'])
            GoRoute(
              path: path,
              pageBuilder: (_, state) => desktopTabPage(state, Text(path)),
            ),
        ],
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(fullSize, isFalse);
    router.go('/music');
    await tester.pumpAndSettle();
    expect(fullSize, isTrue);
    router.push('/detail?title=one');
    await tester.pumpAndSettle();
    expect(fullSize, isFalse);
    router.push('/search?q=two');
    await tester.pumpAndSettle();
    expect(fullSize, isFalse);
    router.pop();
    await tester.pumpAndSettle();
    expect(fullSize, isFalse);
    router.pop();
    await tester.pumpAndSettle();
    expect(fullSize, isTrue);
    router.go('/');
    await tester.pumpAndSettle();
    expect(fullSize, isFalse);
  });

  testWidgets('Lazy tabs, pushed pages, focus, position and memory pressure', (tester) async {
    final starts = <String, int>{};
    final router = GoRouter(routes: [
      ShellRoute(
        builder: (_, __, child) => Material(child: child),
        routes: [
          for (final path in ['/', '/favorites', '/search', '/settings'])
            GoRoute(
              path: path,
              pageBuilder: (_, state) => desktopTabPage(
                state, _Probe(state.uri.toString(), starts),
              ),
            ),
          GoRoute(path: '/detail', builder: (_, __) => const Text('Detail')),
        ],
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(starts, {'/': 1});
    router.go('/search');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Eri');
    await tester.drag(find.byType(ListView), const Offset(0, -360));
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(
      find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    final hint = tester.state<TooltipState>(find.byType(Tooltip));
    expect(hint.ensureTooltipVisible(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Poster hint'), findsOneWidget);
    final offset = scroll.position.pixels;
    expect(offset, greaterThan(0));
    router.go('/favorites');
    await tester.pumpAndSettle();
    expect(find.text('Eri'), findsNothing);
    expect(find.text('Poster hint'), findsNothing);
    final hidden = tester.state<_ProbeState>(find.byWidgetPredicate(
      (w) => w is _Probe && w.name == '/search', skipOffstage: false));
    expect(hidden.visible, isFalse);
    expect(hidden.focus.hasFocus, isFalse);
    router.push('/search?q=other');
    await tester.pumpAndSettle();
    expect(find.text('/search?q=other'), findsOneWidget);
    expect(router.canPop(), isTrue);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('/favorites'), findsOneWidget);
    router.push('/detail');
    await tester.pumpAndSettle();
    expect(find.text('Detail'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    router.go('/settings');
    await tester.pumpAndSettle();
    router.go('/search');
    await tester.pumpAndSettle();
    expect(find.text('Eri'), findsOneWidget);
    expect(hidden.visible, isTrue);
    expect(scroll.position.pixels, offset);
    expect(starts['/search'], 1);
    expect(starts['/favorites'], 1);
    expect(find.text('/settings', skipOffstage: false), findsNothing);
    tester.binding.handleMemoryPressure();
    await tester.pumpAndSettle();
    expect(find.text('Eri'), findsOneWidget);
    expect(find.text('/favorites', skipOffstage: false), findsNothing);
    router.go('/favorites');
    await tester.pumpAndSettle();
    expect(starts['/favorites'], 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A resize burst reads once and stale geometry is discarded', (tester) async {
    var reads = 0;
    final first = Completer<Rect>();
    final writes = <(String?, String?)>[];
    final geometry = WindowGeometry(
      read: () async {
        if (++reads == 1) return first.future;
        return const Rect.fromLTWH(42, 32, 900, 600);
      },
      write: (s, p) async { writes.add((s, p)); },
    );
    for (var i = 0; i < 20; i++) {
      geometry.schedule(size: true);
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(reads, 0);
    await tester.pump(const Duration(milliseconds: 410));
    expect(reads, 1);
    geometry.schedule(position: true);
    first.complete(const Rect.fromLTWH(0, 0, 700, 400));
    await tester.pump();
    expect(writes, isEmpty);
    await tester.pump(const Duration(milliseconds: 410));
    expect(writes, [('900.0,600.0', '42.0,32.0')]);
    geometry.schedule(position: true);
    await geometry.flush();
    expect(writes.last, (null, '42.0,32.0'));
    geometry.schedule(size: true);
    geometry.dispose();
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 3);
  });
}

class _Probe extends StatefulWidget {
  const _Probe(this.name, this.starts);
  final String name;
  final Map<String, int> starts;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  final focus = FocusNode();
  bool visible = false;

  @override
  void initState() {
    super.initState();
    widget.starts.update(widget.name, (n) => n + 1, ifAbsent: () => 1);
  }

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    visible = TickerMode.valuesOf(context).enabled;
    return Column(children: [
      Tooltip(message: 'Poster hint', child: Text(widget.name)),
      TextField(focusNode: focus),
      Expanded(child: ListView.builder(
        itemExtent: 50, itemCount: 100, itemBuilder: (_, i) => Text('Row $i'),
      )),
    ]);
  }
}
