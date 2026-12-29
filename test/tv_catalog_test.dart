import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/views/tv/tv_catalog.dart';
import 'package:jiruhub/views/tv/tv_navigation.dart';
import 'package:jiruhub/views/tv/tv_sections.dart';

class _Local extends Fake implements Box<dynamic> {
  final options = <dynamic, dynamic>{};
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      options[key] ?? defaultValue;
  @override
  Future<void> put(dynamic key, dynamic value) async {
    options[key] = value;
  }

  @override
  Stream<BoxEvent> watch({dynamic key}) => const Stream.empty();
}

class _Source extends ExtensionService {
  _Source(
    String id, {
    bool adult = false,
    ExtensionType type = ExtensionType.bangumi,
  }) {
    extension = Extension(
      package: id,
      author: '',
      version: '1',
      lang: 'es',
      license: '',
      type: type,
      webSite: 'https://example.invalid/',
      name: id,
      nsfw: adult,
    );
    isinit = true;
  }
  int opens = 0;
  final queries = <String>[];
  final result = Completer<List<ExtensionListItem>>();
  @override
  Future<List<ExtensionListItem>> latest(int page) async {
    opens++;
    return [];
  }

  @override
  Future<List<ExtensionListItem>> search(
    String kw,
    int page, {
    Map<String, List<String>>? filter,
  }) {
    queries.add(kw);
    return result.future;
  }
}

void main() {
  final settings = _Local();
  setUpAll(() => JiruHubStorage.settings = settings);
  setUp(() {
    settings.options.clear();
    DiscoverRequestScheduler.shared.setConcurrency(2);
    ExtensionUtils.runtimes.clear();
    ExtensionUtils.installedExtensions.clear();
  });
  void add(_Source s) {
    ExtensionUtils.runtimes[s.extension.package] = s;
    ExtensionUtils.installedExtensions[s.extension.package] = s.extension;
  }

  Future<void> show(WidgetTester tester, Widget body) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (_, child) => TvFocusFrame(child: child!),
        home: TvShell(index: 0, onSelect: (_) {}, child: body),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('El teclado es voluntario y entrar a Buscar no genera tráfico', (
    tester,
  ) async {
    final a = _Source('Video A'), b = _Source('Video B');
    final blocked = _Source('Oculta', adult: true),
        book = _Source('Libro', type: ExtensionType.manga);
    for (final src in [a, b, blocked, book]) {
      add(src);
    }
    await show(tester, const TvCatalog());
    expect(find.text('Video A'), findsOneWidget);
    expect(find.text('Libro'), findsNothing);
    expect(find.text('Oculta'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(
      Focus.of(tester.element(find.text('Buscar por título'))).hasFocus,
      isTrue,
    );
    expect(find.byType(TextField), findsNothing);
    expect(a.opens + b.opens, 0);
    expect(a.queries, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'prueba');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(a.queries, ['prueba']);
    expect(b.queries, ['prueba']);
    expect(blocked.queries, isEmpty);
    expect(book.queries, isEmpty);
    b.result.complete([ExtensionListItem(title: 'Primero', url: '/first')]);
    await tester.pump();
    await tester.pump();
    expect(find.text('Primero'), findsOneWidget);
    final before = tester.getCenter(find.text('Primero'));
    a.result.complete([ExtensionListItem(title: 'Después', url: '/second')]);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('Primero')), before);
    expect(find.text('Después'), findsOneWidget);
    await tester.tap(find.byTooltip('Borrar búsqueda'));
    await tester.pumpAndSettle();
    expect(a.opens + b.opens, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Abrir una fuente solicita solo esa fuente', (tester) async {
    final a = _Source('a'), b = _Source('b');
    add(a);
    add(b);
    await show(tester, const TvCatalog(package: 'b'));
    expect(a.opens, 0);
    expect(b.opens, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Fuentes y ajustes de video se ven con el mando', (tester) async {
    add(_Source('Origen'));
    await show(tester, const TvSources());
    expect(find.text('Origen'), findsOneWidget);
    expect(find.text('Activa'), findsOneWidget);
    await show(tester, const TvSettings());
    await tester.tap(find.text('Saltar la introducción'));
    await tester.pumpAndSettle();
    expect(settings.options[SettingKey.introAutoSkip], false);
    expect(tester.takeException(), isNull);
  });
  test(
    'La TV ofrece cinco secciones y siempre respeta su límite de consultas',
    () {
      expect(TvShell.destinations.map((e) => e.label), [
        'Inicio',
        'Buscar',
        'Biblioteca',
        'Fuentes',
        'Ajustes',
      ]);
      if (isTvEdition) {
        for (final limit in [null, 1, 2, 3, 5, 6]) {
          settings.options[SettingKey.discoverConcurrency] = limit;
          MiruRequest.refreshConcurrency();
          expect(
            DiscoverRequestScheduler.shared.concurrency,
            limit == 1 ? 1 : 2,
          );
        }
      }
    },
  );
}
