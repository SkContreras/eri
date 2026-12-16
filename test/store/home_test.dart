import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_progress.dart';
import 'package:jiruhub/data/services/open_animation.dart';
import 'package:jiruhub/store/home.dart';
import 'package:jiruhub/store/library.dart';
import 'package:jiruhub/store/main.dart';
import 'package:jiruhub/store/media_files.dart';
import 'package:path/path.dart' as p;

class _Files extends StoreFiles {
  _Files() : super(Directory.systemTemp);

  final requests = <OpenAnimation>[];
  final transfer = Completer<File>();

  @override
  Future<File> download(OpenAnimation film, void Function(int) onProgress) {
    requests.add(film);
    onProgress(500000);
    return transfer.future;
  }

  @override
  Future<void> cancel() async {
    if (!transfer.isCompleted) {
      transfer.completeError(const HttpException('Cancelled'));
    }
  }
}

void main() {
  late StoreLibrary library;
  late _Files files;

  Future<void> open(
    WidgetTester tester, {
    String locale = 'es',
    Size size = const Size(1440, 960),
    List<LibraryVideo> seed = const [],
  }) async {
    library = StoreLibrary((_) async {});
    files = _Files();
    await library.add(seed);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      StoreApp(
        locale: Locale(locale),
        home: StoreHome(library: library, files: files, pick: () async => []),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> click(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final address = find.byKey(const Key('store-source-url'));
  final submit = find.byKey(const Key('store-download'));

  testWidgets(
    'El teclado permite buscar y agregar una fuente sin descargarla',
    (tester) async {
      await open(tester);
      Future<void> shortcut(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      await shortcut(LogicalKeyboardKey.keyO);
      expect(library.items, isEmpty);
      await shortcut(LogicalKeyboardKey.keyF);
      expect(
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue,
      );
      await shortcut(LogicalKeyboardKey.keyL);
      expect(address, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(address, findsNothing);
      expect(files.requests, isEmpty);
    },
  );

  testWidgets(
    'Reconoce enlaces localmente y pide confirmación antes de descargar',
    (tester) async {
      await open(tester);
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'Eri');
      expect(find.text('Eri'), findsOneWidget);
      expect(find.text('Tu biblioteca de vídeo'), findsOneWidget);
      await click(tester, find.byKey(const Key('store-add-files')));
      expect(library.items, isEmpty);
      await click(tester, find.byKey(const Key('store-add-source')));
      await tester.enterText(address, 'https://example.org/fuente.js');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      expect(find.textContaining('Enlace no reconocido'), findsOneWidget);
      const film = OpenAnimation.granDillama;
      await tester.enterText(address, film.page);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      expect(find.text('Caminandes · Gran Dillama'), findsOneWidget);
      expect(find.textContaining('Wikimedia recibirá'), findsOneWidget);
      expect(files.requests, isEmpty);
      await click(tester, submit);
      expect(files.requests, [film]);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      files.transfer.complete(File(film.filename));
      await tester.pumpAndSettle();
      expect(library.items.single.film, film);
      expect(find.text('Gran Dillama'), findsOneWidget);
      expect(find.textContaining('disponible sin conexión'), findsOneWidget);
    },
  );

  testWidgets('La cancelación desde una tarjeta no guarda una entrada', (
    tester,
  ) async {
    await open(tester, locale: 'en');
    await click(tester, find.text('Llama Drama'));
    expect(
      tester.widget<TextField>(address).controller!.text,
      OpenAnimation.llamaDrama.page,
    );
    await click(tester, submit);
    await click(tester, find.text('Cancel'));
    expect(library.items, isEmpty);
    expect(files.requests, [OpenAnimation.llamaDrama]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Your video library'), findsOneWidget);
  });

  testWidgets(
    'Buscar, marcar favorito, borrar progreso y quitar sin tocar el original',
    (tester) async {
      final video = LibraryVideo.local(
        p.absolute('Viaje.mp4'),
      )!.withProgress(const EpisodeProgress(27, 60, savedAt: 1));
      await open(
        tester,
        seed: [video, LibraryVideo.open(OpenAnimation.llamigos)],
      );
      expect(find.text('Continuar viendo'), findsOneWidget);
      await click(tester, find.byKey(const Key('store-tab-library')));
      await tester.enterText(find.byType(TextField), 'Ninguno');
      await tester.pumpAndSettle();
      expect(find.text('Sin resultados'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Via');
      await tester.pumpAndSettle();
      expect(find.text('Viaje'), findsOneWidget);
      expect(find.text('Llamigos'), findsNothing);
      await click(tester, find.byTooltip('Agregar a favoritos'));
      await click(tester, find.byKey(const Key('store-tab-favorites')));
      expect(find.text('Viaje'), findsOneWidget);
      expect(find.text('Llamigos'), findsNothing);
      await click(tester, find.byTooltip('Opciones de vídeo'));
      await click(tester, find.text('Borrar progreso'));
      expect(library.resume, isEmpty);
      await click(tester, find.byTooltip('Opciones de vídeo'));
      await click(tester, find.text('Quitar de la biblioteca'));
      expect(find.text('El archivo seguirá en tu equipo.'), findsOneWidget);
      await click(tester, find.text('Quitar'));
      expect(library.items.single.film, OpenAnimation.llamigos);
      expect(find.text('Todavía no tienes favoritos'), findsOneWidget);
    },
  );

  testWidgets('Navegación compacta y créditos en una ventana pequeña', (
    tester,
  ) async {
    await open(tester, size: const Size(440, 655));
    expect(find.byType(NavigationBar), findsOneWidget);
    await click(tester, find.text('Mi biblioteca'));
    expect(find.text('Tu biblioteca está vacía'), findsOneWidget);
    await click(tester, find.byKey(const Key('store-add-source')));
    await tester.enterText(address, OpenAnimation.llamigos.page);
    await tester.pumpAndSettle();
    expect(find.text('Caminandes · Llamigos'), findsOneWidget);
    await click(tester, find.text('Cancelar'));
    expect(files.requests, isEmpty);
  });
}
