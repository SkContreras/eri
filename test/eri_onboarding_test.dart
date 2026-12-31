import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/views/widgets/shell/mobile_navigation.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/widgets/home/eri_start.dart';
import 'package:jiruhub/views/widgets/home/first_source.dart';
import 'package:jiruhub/views/widgets/home/home_privacy_choice.dart';
import 'package:jiruhub/views/widgets/shell/desktop_theme.dart';
import 'package:jiruhub/views/widgets/shell/desktop_toolbar.dart';
import 'package:jiruhub/views/widgets/shell/eri_guide.dart';
import 'package:jiruhub/views/widgets/shell/guide_topics.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';

Widget app(Widget child, {double scale = 1, bool es = true}) => MaterialApp(
  theme: desktopMaterialTheme,
  localizationsDelegates: GlobalMaterialLocalizations.delegates,
  supportedLocales: const [Locale('es'), Locale('en')],
  locale: Locale(es ? 'es' : 'en'),
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: Scaffold(body: child),
    ),
  ),
);

void main() {
  if (isStoreEdition && const bool.fromEnvironment('ERI_STAGED_ASSETS')) {
    for (final es in [true, false]) {
      testWidgets('offline Store tutorial leads to the catalog (es=$es)', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(920, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        String? target;
        await tester.pumpWidget(
          app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  target = await showDialog<String>(
                    context: context,
                    builder: (_) => EriGuide(
                      es: es,
                      desktop: true,
                      initial: GuideTopic.repository,
                    ),
                  );
                },
                child: const Text('Tutorial'),
              ),
            ),
            es: es,
          ),
        );
        await tester.tap(find.text('Tutorial'));
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsWidgets);
        final button = find.text(es ? 'Ver catálogo' : 'Browse catalog');
        await tester.scrollUntilVisible(
          button,
          180,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey(GuideTopic.repository)),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(target, 'store-catalog');
        expect(tester.takeException(), isNull);
      });
    }
  }
  test('contextual help distinguishes settings from playback and account', () {
    final entries = guideEntries(es: true, desktop: true);
    GuideTopic? topic(String path) =>
        guideTopicForPage(Uri.parse(path), entries);
    expect(topic('/settings'), GuideTopic.preferences);
    expect(topic('/settings?section=account'), GuideTopic.account);
    expect(
      topic('/extension'),
      isStoreEdition ? GuideTopic.repository : GuideTopic.source,
    );
    expect(topic('/search?q=eri'), GuideTopic.discover);
    expect(topic('/'), isNull);
  });

  testWidgets('phone guide follows the tab labels even in light mode', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final entries = guideEntries(es: true, desktop: false);
    expect(
      entries.firstWhere((e) => e.topic == GuideTopic.discover).button,
      'Ir a Buscar',
    );
    expect(
      entries.firstWhere((e) => e.topic == GuideTopic.library).button,
      'Abrir Biblioteca',
    );
    expect(
      entries.expand((e) => e.steps).join(' '),
      isNot(contains('Descubrir')),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: const Scaffold(body: EriGuide(es: true, desktop: false)),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(TextField))).brightness,
      Brightness.dark,
    );
    await tester.enterText(find.byType(TextField), 'ver episodio');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buscar y reproducir'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Ir a Buscar'), 200);
    expect(find.text('Ir a Buscar'), findsOneWidget);
  });

  test(
    'guide topics resolve to actual tabs or permitted actions per edition',
    () {
      for (final desktop in [true, false]) {
        for (final store in [true, false]) {
          for (final es in [true, false]) {
            final entries = guideEntries(
              es: es,
              desktop: desktop,
              store: store,
            );
            expect(
              entries.map((e) => e.topic).toSet(),
              hasLength(entries.length),
            );
            final destinations = desktop ? desktopTabs : mobileDestinations;
            for (final e in entries) {
              expect([
                ...destinations,
                'source',
                if (store && desktop) 'store-catalog',
                'room',
              ], contains(Uri.parse(e.path).path));
              expect(e.steps.length, greaterThanOrEqualTo(2));
            }
            if (store) {
              expect(entries.any((e) => e.path == '/extension_repo'), isFalse);
            }
            if (!desktop) {
              expect(entries.any((e) => e.topic == GuideTopic.music), isTrue);
              expect(entries.any((e) => e.topic == GuideTopic.news), isTrue);
              expect(entries.any((e) => e.topic == GuideTopic.rooms), isTrue);
            }
          }
        }
      }
    },
  );

  testWidgets(
    'first steps adapt to an installed source and open specific help',
    (tester) async {
      var starts = 0;
      final help = <GuideTopic?>[];
      Widget page(bool ready) => app(
        SingleChildScrollView(
          child: EriStart(
            desktop: true,
            hasSources: ready,
            onStart: () => starts++,
            onHelp: help.add,
          ),
        ),
      );
      await tester.pumpWidget(page(false));
      await tester.pumpAndSettle();
      expect(find.text('Bienvenido a Eri'), findsOneWidget);
      await tester.tap(find.text('Agregar fuente'));
      await tester.tap(find.text('Cómo empezar'));
      await tester.pumpWidget(page(true));
      await tester.pumpAndSettle();
      expect(find.text('Agregar fuente'), findsNothing);
      await tester.tap(find.text('Buscar títulos'));
      await tester.tap(find.text('Cómo empezar'));
      await tester.ensureVisible(find.text('Música'));
      await tester.tap(find.text('Música'));
      expect(starts, 2);
      expect(help, [
        isStoreEdition ? GuideTopic.repository : GuideTopic.source,
        GuideTopic.discover,
        GuideTopic.music,
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the setup dialog requires a deliberate choice', (tester) async {
    SourceChoice? choice;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final result = await showDialog<SourceResult>(
                context: context,
                builder: (_) => const FirstSourceDialog(),
              );
              choice = result?.choice;
            },
            child: const Text('Start'),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(choice, isNull);
    await open();
    final repository = find.text('Explorar el repositorio');
    if (!isStoreEdition) {
      await tester.tap(repository);
      await tester.pumpAndSettle();
      expect(choice, SourceChoice.repository);
      await open();
    } else {
      expect(repository, findsNothing);
    }
    await tester.tap(find.text('Ya tengo un enlace'));
    await tester.pumpAndSettle();
    expect(choice, SourceChoice.address);
  });

  testWidgets(
    'preview permission stays optional and needs an explicit decision',
    (tester) async {
      final choices = <bool>[];
      await tester.pumpWidget(
        app(HomePrivacyChoice(onChoice: choices.add, busy: false)),
      );
      await tester.pumpAndSettle();
      Future<void> open() async {
        await tester.tap(find.text('Ver opciones'));
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.textContaining('automáticamente con sonido'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(choices, isEmpty);
      await open();
      await tester.tap(find.text('Activar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ahora no'));
      expect(choices, [true, false]);
    },
  );

  testWidgets('search in help ignores accents and returns the right route', (
    tester,
  ) async {
    String? selected;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showDialog<String>(
                context: context,
                builder: (_) => const EriGuide(es: true, desktop: true),
              );
            },
            child: const Text('Help'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Help'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ZZZZ');
    await tester.pumpAndSettle();
    expect(find.textContaining('Sin coincidencias'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'MUSICA');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir Música'));
    await tester.pumpAndSettle();
    expect(selected, '/music');
  });

  testWidgets('small screens can open an article and return to the guide', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(340, 550));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      app(const EriGuide(es: false, desktop: false), es: false, scale: 1.55),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'offline');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch offline'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Watch offline'), findsOneWidget);
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: Column(
            children: [
              EriStart(
                hasSources: false,
                desktop: false,
                onStart: () {},
                onHelp: (_) {},
              ),
              HomePrivacyChoice(onChoice: (_) {}, busy: false),
            ],
          ),
        ),
        scale: 1.65,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Música'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone navigation reaches all seven routes and the guide', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tabs = <int>[];
    await tester.pumpWidget(
      app(
        Align(
          alignment: Alignment.bottomCenter,
          child: EriMobileNavigation(
            selected: 0,
            onSelect: tabs.add,
            onGuide: () => tabs.add(-1),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['Inicio', 'Buscar', 'Biblioteca']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    for (final label in [
      'Descargas',
      'Identificar anime',
      'Extensiones',
      'Ajustes',
      'Guía de Eri',
    ]) {
      await tester.tap(find.text('Más'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(tabs, [0, 1, 6, 4, 5, 2, 3, -1]);
  });

  testWidgets('F1 opens help and Ctrl+K works with or without a search field', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    final calls = <String>[];
    Future<void> pressSearch() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    for (final visible in [false, true]) {
      await tester.pumpWidget(
        app(
          EriShortcuts(
            searchFocus: node,
            onDiscover: () => calls.add('discover'),
            onGuide: () => calls.add('guide'),
            child: visible ? TextField(focusNode: node) : const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.f1);
      await pressSearch();
    }
    expect(calls, ['guide', 'discover', 'guide']);
    expect(node.hasFocus, isTrue);
  });

  testWidgets('desktop toolbar handles search, narrow windows and actions', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? query;
    var asked = false;
    for (final width in [1266.0, 900.0, 640.0, 480.0]) {
      await tester.binding.setSurfaceSize(Size(width, 713));
      await tester.pumpWidget(
        app(
          DesktopToolbar(
            searchFocus: node,
            onSearch: (q) => query = q,
            onGuide: () => asked = true,
            social: const SizedBox(width: 350),
            actions: const SizedBox(width: 10),
            caption: const SizedBox.shrink(),
            toggleRail: width >= 1024 ? () {} : null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (width == 1266) {
        await tester.enterText(find.byType(TextField), '  A & B?  ');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        expect(query, 'A & B?');
      }
      await tester.tap(find.byIcon(Icons.help_outline_rounded));
      expect(asked, isTrue);
      asked = false;
      expect(tester.takeException(), isNull, reason: 'width = $width');
    }
  });
}
