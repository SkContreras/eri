import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/search/discover_glass_theme.dart';
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';
import 'package:jiruhub/views/widgets/cover.dart';

import 'discover_catalog_test.dart' show result;

void main() {
  test('the shell stays visible behind Discover and light scaffolds keep contrast', () {
    final dark = DiscoverGlassTheme.panelGradient(const ColorScheme.dark());
    expect(dark.colors.every((color) => color.a > 0 && color.a < .3), isTrue);
    final light = DiscoverGlassTheme.panelGradient(const ColorScheme.light());
    expect(light.colors.every((color) => color.a == 1), isTrue);
  });

  test('stable palette and glow keep two-pixel frame geometry', () {
    final accent = DiscoverGlassTheme.posterAccent('Demons\' Crest');
    expect(DiscoverGlassTheme.posterAccent('Demons\' Crest'), accent);
    expect(accent, isIn([DiscoverGlassTheme.cyan, DiscoverGlassTheme.pink, DiscoverGlassTheme.violet]));
    final idle = DiscoverGlassTheme.posterFrame(accent, active: false);
    final active = DiscoverGlassTheme.posterFrame(accent, active: true);
    expect(idle.gradient, isA<LinearGradient>());
    expect(idle.borderRadius, active.borderRadius);
    expect(DiscoverGlassTheme.posterInset, 2);
    expect(idle.boxShadow, hasLength(1));
    expect(active.boxShadow, hasLength(1));
    expect(active.boxShadow!.single.color.a, greaterThan(idle.boxShadow!.single.color.a));
    expect(active.boxShadow!.single.blurRadius, lessThanOrEqualTo(12));
  });

  test('rim invalidates only when visual parameters change', () {
    const rim = DiscoverGlassRim(radius: 13, accent: DiscoverGlassTheme.cyan);
    expect(rim.shouldRepaint(const DiscoverGlassRim(radius: 13,
      accent: DiscoverGlassTheme.cyan)), isFalse);
    expect(rim.shouldRepaint(const DiscoverGlassRim(radius: 13,
      accent: DiscoverGlassTheme.cyan, active: true)), isTrue);
    expect(rim.shouldRepaint(const DiscoverGlassRim(radius: 13,
      accent: DiscoverGlassTheme.pink)), isTrue);
  });

  testWidgets('poster preserves thumbnail dimensions, hover and input without blur', (tester) async {
    int taps = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(
      child: SizedBox(width: 160, height: 246, child: DiscoverPoster(
        title: 'Fixture', subtitle: 'Source', cover: null, headers: null,
        onTap: () => taps++,
      )),
    ))));
    final poster = find.byType(DiscoverPoster);
    final before = tester.getSize(poster);
    final cover = tester.widget<Cover>(find.byType(Cover));
    expect(cover.thumbnail, isTrue);
    expect(tester.getSize(find.byType(Cover)), const Size(156, 242));
    expect(find.byType(BackdropFilter), findsNothing);
    DiscoverGlassRim rim() => tester.widgetList<CustomPaint>(
      find.descendant(of: poster, matching: find.byType(CustomPaint)))
        .map((paint) => paint.foregroundPainter).whereType<DiscoverGlassRim>().single;
    expect(rim().active, isFalse);
    // Focus the InkWell through normal keyboard traversal before pointer input.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(rim().active, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(taps, 1);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(rim().active, isFalse);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(0,0));
    await mouse.moveTo(tester.getCenter(poster));
    await tester.pumpAndSettle();
    expect(rim().active, isTrue);
    expect(tester.getSize(poster), before);
    expect(tester.getSize(find.byType(Cover)), const Size(156, 242));
    await tester.tap(poster);
    await tester.pumpAndSettle();
    expect(taps, 2);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('glass panel and controls retain search and category behavior', (tester) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final queries = <String>[];
    final types = <ExtensionType?>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: UnifiedCatalog(
      sources: [result('Fixture', [ExtensionListItem(title: 'A', url: '/a')])],
      query: '', type: null, controller: controller,
      onSearch: queries.add, onType: (selection) => types.add(selection.type), onMore: () {}, onSource: (_) {},
    ))));
    expect(find.byType(DiscoverGlassPanel), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration!.focusedBorder!.borderSide.color, DiscoverGlassTheme.cyan);
    final ambient = tester.widget<DiscoverPoster>(find.byType(DiscoverPoster).first).ambient!;
    final owner = Object();
    const green = Color(0xFF89FFBC);
    ambient.highlight(owner, (accent: green, alternate: DiscoverGlassTheme.pink),
        hover: false, focus: true);
    await tester.pumpAndSettle();
    Color focused() => tester.widget<TextField>(find.byType(TextField))
        .decoration!.focusedBorder!.borderSide.color;
    expect(focused(), green);
    ambient.remove(owner);
    await tester.pumpAndSettle();
    expect(focused(), DiscoverGlassTheme.cyan);
    await tester.enterText(find.byType(TextField), 'Hoshi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(queries, ['Hoshi']);
    await tester.tap(find.byTooltip('search.clear-query'));
    await tester.pumpAndSettle();
    expect(queries, ['Hoshi','']);
    expect(find.text('extension-type.video'), findsNothing);
    await tester.tap(find.text('search.filter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('extension-type.video'));
    await tester.pumpAndSettle();
    expect(types, isEmpty);
    await tester.ensureVisible(find.byKey(const ValueKey('discover-apply')));
    await tester.tap(find.byKey(const ValueKey('discover-apply')));
    await tester.pumpAndSettle();
    expect(types, [ExtensionType.bangumi]);
    expect(tester.takeException(), isNull);
  });
}
