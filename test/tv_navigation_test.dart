import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/tv/tv_navigation.dart';
import 'package:jiruhub/views/tv/tv_search.dart';
import 'package:jiruhub/views/tv/tv_transport.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';

void main() {
  testWidgets(
    'La búsqueda solo abre el teclado al pulsar OK y conserva la consulta si se cancela',
    (tester) async {
      final text = TextEditingController();
      addTearDown(text.dispose);
      final submitted = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TvSearch(controller: text, onSearch: submitted.add),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      final button = tester.element(find.byIcon(Icons.search_rounded));
      Focus.of(button).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  prueba  ');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(submitted, ['prueba']);
      expect(text.text, 'prueba');
      await tester.tap(find.text('prueba'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'otra');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(text.text, 'prueba');
      expect(submitted, ['prueba']);
      await tester.tap(find.byTooltip('Borrar búsqueda'));
      await tester.pumpAndSettle();
      expect(submitted, ['prueba', '']);
    },
  );

  test('La reproducción responde al mando sin alternar por repetición', () {
    KeyEvent press(LogicalKeyboardKey k) => KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: k,
      timeStamp: Duration.zero,
    );
    KeyEvent repeat(LogicalKeyboardKey k) => KeyRepeatEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: k,
      timeStamp: Duration.zero,
    );
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.mediaPlayPause,
    ]) {
      expect(transportKey(press(key), onVideo: true), TvTransport.toggle);
      expect(transportKey(repeat(key), onVideo: true), isNull);
    }
    expect(
      transportKey(press(LogicalKeyboardKey.arrowRight), onVideo: true),
      TvTransport.forward,
    );
    expect(
      transportKey(repeat(LogicalKeyboardKey.arrowLeft), onVideo: true),
      TvTransport.back,
    );
    expect(
      transportKey(press(LogicalKeyboardKey.mediaFastForward), onVideo: false),
      TvTransport.forward,
    );
    expect(
      transportKey(press(LogicalKeyboardKey.mediaRewind), onVideo: false),
      TvTransport.back,
    );
    expect(
      transportKey(press(LogicalKeyboardKey.arrowRight), onVideo: false),
      isNull,
    );
    expect(
      transportKey(press(LogicalKeyboardKey.select), onVideo: false),
      isNull,
    );
    expect(
      transportKey(press(LogicalKeyboardKey.mediaTrackNext), onVideo: true),
      TvTransport.next,
    );
    expect(
      transportKey(press(LogicalKeyboardKey.contextMenu), onVideo: true),
      TvTransport.menu,
    );
    expect(
      transportKey(press(LogicalKeyboardKey.arrowDown), onVideo: true),
      TvTransport.options,
    );
  });
  test('Los saltos respetan los límites del episodio', () {
    const t = Duration(seconds: 100);
    expect(tvSeek(const Duration(seconds: 5), t, -10), Duration.zero);
    expect(tvSeek(const Duration(seconds: 99), t, 10), t);
    expect(
      tvSeek(const Duration(seconds: 52), t, 10),
      const Duration(seconds: 62),
    );
    expect(tvTime(const Duration(seconds: 3662)), '1:01:02');
  });
  testWidgets(
    'El mando lleva el foco a la nueva sección y nunca a otra oculta',
    (tester) async {
      final query = TextEditingController();
      addTearDown(query.dispose);
      int page = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => TvShell(
              index: page,
              onSelect: (i) => setState(() => page = i),
              child: RetainedTabs(
                index: page,
                retain: const {0, 1, 6},
                child: ListView(
                  children: [
                    if (page == 0)
                      Builder(
                        builder: (context) => TvButton(
                          onTap: () => TvShell.open(context, 1),
                          child: const Text('Buscar títulos'),
                        ),
                      )
                    else if (page == 1)
                      TvSearch(controller: query, onSearch: (_) {})
                    else
                      TvButton(
                        onTap: () {},
                        child: const Text('Mis favoritos'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> key(LogicalKeyboardKey k) async {
        await tester.sendKeyEvent(k);
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      bool hasFocus(Finder item) => Focus.of(tester.element(item)).hasFocus;
      await key(LogicalKeyboardKey.arrowDown);
      expect(hasFocus(find.text('Buscar títulos')), isTrue);
      await key(LogicalKeyboardKey.select);
      expect(page, 1);
      expect(hasFocus(find.text('Buscar por título')), isTrue);
      expect(find.byType(TextField), findsNothing);
      await key(LogicalKeyboardKey.enter);
      expect(find.byType(TextField), findsOneWidget);
      await back();
      expect(hasFocus(find.text('Buscar por título')), isTrue);
      await back();
      await key(LogicalKeyboardKey.arrowRight);
      await key(LogicalKeyboardKey.select);
      expect(page, 6);
      expect(hasFocus(find.text('Mis favoritos')), isTrue);
      await back();
      await key(LogicalKeyboardKey.arrowLeft);
      await key(LogicalKeyboardKey.select);
      expect(hasFocus(find.text('Buscar por título')), isTrue);
      await back();
      await back();
      expect(page, 0);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV Inicio');
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [
    const Size(960, 540),
    const Size(853, 480),
    const Size(1280, 720),
  ]) {
    testWidgets('Menú, contenido y Atrás sin pantalla táctil a $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      int selected = 0, pressed = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (_, child) => TvFocusFrame(child: child!),
          home: StatefulBuilder(
            builder: (context, setState) => TvShell(
              index: selected,
              onSelect: (i) => setState(() => selected = i),
              child: Center(
                child: TvButton(
                  key: ValueKey('contenido-$selected'),
                  onTap: () => pressed++,
                  child: Text('Contenido $selected'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> key(LogicalKeyboardKey k) async {
        await tester.sendKeyEvent(k);
        await tester.pumpAndSettle();
      }

      String? focus() => FocusManager.instance.primaryFocus?.debugLabel;
      expect(focus(), 'TV Inicio');
      await key(LogicalKeyboardKey.arrowRight);
      expect(focus(), 'TV Buscar');
      expect(selected, 0);
      await key(LogicalKeyboardKey.select);
      expect(selected, 1);
      expect(focus(), isNot('TV Buscar'));
      await key(LogicalKeyboardKey.select);
      expect(pressed, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(focus(), 'TV Buscar');
      for (final tab in TvShell.destinations.skip(2)) {
        await key(LogicalKeyboardKey.arrowRight);
        expect(focus(), 'TV ${tab.label}');
        await key(LogicalKeyboardKey.arrowDown);
        expect(selected, tab.index);
        await key(LogicalKeyboardKey.contextMenu);
        expect(focus(), 'TV ${tab.label}');
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(selected, 0);
      expect(focus(), 'TV Inicio');
      expect(tester.takeException(), isNull);
    });
  }
}
