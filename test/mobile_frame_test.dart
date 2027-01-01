import 'package:flutter/material.dart';
import 'package:jiruhub/views/community/social_bar.dart';
import 'package:jiruhub/views/community/social_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/views/pages/main_page.dart';
import 'package:jiruhub/views/widgets/shell/desktop_theme.dart';
import 'package:jiruhub/views/widgets/shell/mobile_frame.dart';
import 'package:jiruhub/views/widgets/shell/mobile_navigation.dart';
import 'package:jiruhub/views/widgets/shell/neon_background.dart';

void main() {
  testWidgets('mobile social actions survive narrow windows and rotation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    Get.put(PaletteController());
    addTearDown(() => Get.reset());
    final visits = <SocialPage?>[];
    for (final size in const [
      Size(320, 568),
      Size(350, 700),
      Size(380, 800),
      Size(390, 844),
      Size(400, 844),
      Size(454, 844),
      Size(540, 900),
      Size(608, 900),
      Size(1100, 720),
      Size(568, 320),
      Size(640, 340),
      Size(768, 369),
      Size(1067, 600),
      Size(1280, 720),
    ]) {
      tester.view.physicalSize = size;
      visits.clear();
      await tester.pumpWidget(
        MaterialApp(
          theme: desktopMaterialTheme,
          home: EriMobileFrame(
            selected: 0,
            onSelect: (_) {},
            onSearch: (_) {},
            onGuide: () {},
            onAdd: () {},
            rail: (_) => const SizedBox(width: 72),
            child: const SizedBox(),
            social: CommunityActions(
              es: true,
              compact: size.width < 1100,
              card: const {},
              activity: 3,
              messages: 2,
              requests: 1,
              active: false,
              warning: false,
              label: 'Crear o unirse a sala',
              open: ([page]) => visits.add(page),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$size');
      await tester.tap(
        size.width < 1100
            ? find.byTooltip('Crear o unirse a sala')
            : find.text('Crear o unirse a sala'),
      );
      for (final title in [
        'Amigos y solicitudes',
        'Mensajes',
        'Notificaciones',
        'Mi perfil',
      ]) {
        await tester.tap(find.byTooltip(title));
      }
      expect(visits, [
        null,
        SocialPage.friends,
        SocialPage.inbox,
        SocialPage.alerts,
        SocialPage.me,
      ], reason: '$size');
    }
  });

  testWidgets('caption and phone status bar reserve the top inset only once', (
    tester,
  ) async {
    Get.put(PaletteController());
    addTearDown(() => Get.reset());
    await tester.binding.setSurfaceSize(const Size(608, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final submitted = <String>[];
    for (final windowed in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: desktopMaterialTheme,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(608, 780),
              padding: EdgeInsets.only(top: 32),
              viewPadding: EdgeInsets.only(top: 32),
            ),
            child: EriMobileFrame(
              windowCaption: windowed,
              selected: 0,
              onSelect: (_) {},
              onSearch: submitted.add,
              onGuide: () {},
              onAdd: () {},
              social: const SizedBox(width: 248),
              rail: (_) => const SizedBox(),
              child: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bar = tester.getRect(find.byKey(const ValueKey('eri-top-bar')));
      expect(bar.top, 0);
      expect(bar.height, windowed ? 56 : 88);
      final field = find.byType(TextField);
      expect(tester.getCenter(field).dy, windowed ? 28 : 60);
      expect(tester.getSize(field).width, greaterThan(120));
      await tester.enterText(field, '  Frieren ');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(submitted, ['Frieren', 'Frieren']);
  });

  testWidgets('anime detail keeps the desktop toolbar flush with the caption', (
    tester,
  ) async {
    Get.put(PaletteController());
    addTearDown(() => Get.reset());
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final actions = <String>[];
    for (final width in [
      320.0,
      350.0,
      390.0,
      420.0,
      494.0,
      550.0,
      563.0,
      608.0,
      640.0,
      1100.0,
    ]) {
      final size = Size(width, 720);
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
        MaterialApp(
          theme: desktopMaterialTheme,
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              padding: const EdgeInsets.only(top: 32),
              viewPadding: const EdgeInsets.only(top: 32),
            ),
            child: EriMobileFrame(
              windowCaption: true,
              selected: 0,
              onSelect: (_) => actions.add('search'),
              onSearch: actions.add,
              onGuide: () => actions.add('help'),
              onAdd: () => actions.add('add'),
              rail: (_) => throw StateError('No rail on detail routes'),
              detail: MobileDetailActions(
                back: () => actions.add('back'),
                web: () => actions.add('web'),
                items: [
                  PopupMenuItem<VoidCallback>(
                    value: () => actions.add('refresh'),
                    child: const Text('Refresh details'),
                  ),
                ],
              ),
              social: CommunityActions(
                es: true,
                compact: width < 1100,
                card: const {},
                activity: 3,
                messages: 2,
                requests: 1,
                active: false,
                warning: false,
                label: 'Sala',
                open: ([page]) => actions.add('social'),
              ),
              child: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'width $width');
      expect(tester.getRect(find.byKey(const ValueKey('eri-top-bar'))).top, 0);
      expect(find.byType(EriMobileNavigation), findsNothing);
      expect(find.byType(AppBar), findsNothing);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      expect(actions.last, 'back');
      await tester.tap(find.byTooltip('Mi perfil'));
      expect(actions.last, 'social');
      if (width >= 550) {
        await tester.tap(find.byIcon(Icons.public));
        expect(actions.last, 'web');
        await tester.enterText(find.byType(TextField), ' Frieren ');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(actions.last, 'Frieren');
      }
      await tester.tap(find.byTooltip('Options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Refresh details'));
      await tester.pumpAndSettle();
      expect(actions.last, 'refresh');
    }
  });

  testWidgets('Eri adapts the desktop rail without losing the current page', (
    tester,
  ) async {
    Get.put(PaletteController());
    addTearDown(() => Get.reset());
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final tabs = <int>[];
    final queries = <String>[];
    final key = GlobalKey();
    tester.view.physicalSize = const Size(1024, 540);
    await tester.pumpWidget(
      MaterialApp(
        theme: desktopMaterialTheme,
        home: EriMobileFrame(
          selected: 0,
          onSelect: tabs.add,
          onSearch: queries.add,
          onGuide: () => tabs.add(-1),
          onAdd: () => tabs.add(-2),
          rail: (expanded) => DesktopSideRail(
            mobile: true,
            expanded: expanded,
            selected: 0,
            onSelect: tabs.add,
          ),
          child: SizedBox(key: key),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final original = key.currentContext;
    expect(find.byType(GlassBackground), findsOneWidget);
    expect(find.byType(EriMobileNavigation), findsNothing);
    expect(find.byIcon(Icons.library_music_outlined), findsOneWidget);
    expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
    expect(find.byIcon(Icons.newspaper_outlined), findsOneWidget);
    for (final icon in [
      Icons.home_outlined,
      Icons.search_rounded,
      Icons.image_search_rounded,
      Icons.favorite_outline_rounded,
      Icons.download_outlined,
      Icons.grid_view_rounded,
      Icons.settings_outlined,
    ]) {
      final target = find.descendant(
        of: find.byType(DesktopSideRail),
        matching: find.byIcon(icon),
      );
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(tabs, [0, 1, 5, 6, 4, 2, 3]);
    await tester.enterText(find.byType(TextField), '  hibike  ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(queries, ['hibike']);
    await tester.tap(find.byIcon(Icons.menu_rounded));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(DesktopSideRail)).width, 72);
    for (final size in [
      const Size(768, 369),
      const Size(680, 384),
      const Size(360, 720),
      const Size(568, 320),
      const Size(320, 568),
      const Size(1024, 540),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(
        find.byType(EriMobileNavigation),
        size.width < 640 ? findsOneWidget : findsNothing,
      );
      expect(key.currentContext, same(original));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('phone opens desktop rail and searches without losing the tab', (tester) async {
    Get.put(PaletteController());
    addTearDown(() => Get.reset());
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final tabs = <int>[];
    final queries = <String>[];
    await tester.pumpWidget(MaterialApp(theme: desktopMaterialTheme, home: EriMobileFrame(
      selected: 0, onSelect: tabs.add, onSearch: queries.add,
      onGuide: () {}, onAdd: () {},
      rail: (expanded) => DesktopSideRail(mobile: true, expanded: expanded, selected: 0, onSelect: tabs.add),
      child: const Text('active tab'),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.menu_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(DesktopSideRail), findsOneWidget);
    final repo = find.byIcon(Icons.inventory_2_outlined);
    await tester.ensureVisible(repo);
    await tester.tap(repo);
    await tester.pumpAndSettle();
    expect(tabs, [9]);
    expect(tester.state<ScaffoldState>(find.byType(Scaffold).first).isDrawerOpen, isFalse);
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('eri-top-bar')),matching: find.byIcon(Icons.search_rounded)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  Frieren  ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(queries, ['Frieren']);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('active tab'), findsOneWidget);
  });

  testWidgets('phone menu opens Music and Community from More', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tabs = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: EriMobileNavigation(
            selected: 0,
            onSelect: tabs.add,
            onGuide: () {},
          ),
        ),
      ),
    );
    for (final icon in [
      Icons.library_music_outlined,
      Icons.newspaper_outlined,
    ]) {
      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(icon));
      await tester.pumpAndSettle();
    }
    expect(tabs, [7, 8]);
  });

  test('search submissions and normal tab switches keep their own state', () {
    final c = MainController();
    c.searchMobile('  test ');
    expect(c.selectedTab.value, 1);
    expect(c.mobileSearch.value?.query, 'test');
    c.changeTab(6);
    c.searchMobile('');
    expect(c.mobileSearch.value?.revision, 1);
    c.searchMobile('test');
    expect(c.mobileSearch.value?.revision, 2);
  });
}
