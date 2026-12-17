import 'package:jiruhub/edition.dart';
import 'dart:async';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_code_editor/flutter_code_editor.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/custom_source.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/url_source.dart';
import 'package:jiruhub/views/dialogs/create_source_dialog.dart';
import 'package:jiruhub/views/pages/extension/extension_page.dart';

const _submit = Key('create-source-submit');
const _cancel = Key('create-source-cancel');
const _url = Key('create-source-url');
const _name = Key('create-source-name');

Future<void> _app(WidgetTester tester, Widget home) async {
  await tester.pumpWidget(
    fluent.FluentApp(
      navigatorKey: rootNavigatorKey,
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        FlutterI18nDelegate(
          translationLoader: FileTranslationLoader(
            basePath: 'assets/i18n',
            fallbackFile: 'en',
            forcedLocale: const Locale('es'),
          ),
        ),
      ],
      home: Material(child: home),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, CreateSourceDialog dialog) async {
  await _app(
    tester,
    Builder(
      builder: (context) => TextButton(
        onPressed: () =>
            showDialog<bool>(context: context, builder: (_) => dialog),
        child: const Text('Open'),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(_url), 'https://animeyt.cc/');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('create-source-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: temporary,
      cacheDirectory: temporary,
    );
  });
  // Each widget test runs in a separate fake async zone.
  setUp(() {
    rootBundle.evict('assets/js/url_source_adapter.js');
    rootBundle.evict('assets/desktop/site_rules.js');
  });
  tearDownAll(() async => temporary.delete(recursive: true));

  testWidgets(
    'the extensions page has both actions and opens an editable template',
    (tester) async {
      addTearDown(() => Get.reset());
      await _app(tester, const ExtensionPage());
      expect(find.text('Agregar fuente'), findsOneWidget);
      expect(find.text('Crear fuente'), findsOneWidget);
      if (isStoreEdition) {
        expect(find.text('Repositorio de extensiones'), findsNothing);
        expect(find.text('Condiciones del servicio'), findsOneWidget);
      }
      await tester.tap(find.byKey(const Key('create-source')));
      await tester.pumpAndSettle();
      final field = tester.widget<CodeField>(find.byType(CodeField));
      expect(field.readOnly, isFalse);
      expect(field.controller.fullText, customSourceTemplate);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(_cancel));
      await tester.pumpAndSettle();
      expect(find.byType(CreateSourceDialog), findsNothing);
    },
  );

  testWidgets(
    'a changed draft needs a new check and only the last script is installed',
    (tester) async {
      final checked = <String>[];
      final saved = <UrlSourceImport>[];
      await _open(
        tester,
        CreateSourceDialog(
          importer: UrlSourceImporter(
            probe: (_, script, _) async {
              checked.add(script);
              return [
                ExtensionListItem(
                  title: 'River',
                  url: 'https://example.org/river',
                ),
              ];
            },
          ),
          installSource: (source, {cancellation}) async => saved.add(source),
        ),
      );
      await tester.enterText(find.byKey(_name), 'Series');
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();
      expect(find.text('Guardar fuente'), findsOneWidget);
      expect(saved, isEmpty);
      final code = tester.widget<CodeField>(find.byType(CodeField)).controller;
      code.fullText = customSourceTemplate.replaceFirst(
        'return this.reader.latest(page);',
        'return this.reader.latest(1);',
      );
      await tester.pumpAndSettle();
      expect(find.text('Probar fuente'), findsOneWidget);
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();
      expect(checked, hasLength(2));
      await tester.enterText(find.byKey(_url), 'https://example.org/new');
      await tester.pumpAndSettle();
      expect(find.text('Probar fuente'), findsOneWidget);
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();
      expect(checked, hasLength(3));
      expect(checked.last, contains('return this.reader.latest(1);'));
      expect(checked.last, contains('https://example.org/new'));
      await tester.tap(find.byKey(_submit));
      await tester.pumpAndSettle();
      expect(saved.single.script, checked.last);
      expect(find.byType(CreateSourceDialog), findsNothing);
    },
  );

  testWidgets('narrow editor retains errors and cancels an unfinished check', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    final pending = Completer<List<ExtensionListItem>>();
    DiscoverCancellation? current;
    await _open(
      tester,
      CreateSourceDialog(
        importer: UrlSourceImporter(
          probe: (_, _, operation) {
            current = operation;
            return pending.future;
          },
        ),
        installSource: (_, {cancellation}) async => fail('unexpected install'),
      ),
    );
    final field = tester.widget<CodeField>(find.byType(CodeField));
    field.focusNode!.requestFocus();
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CodeField)).height, greaterThan(150));
    tester.view.resetViewInsets();
    field.focusNode!.unfocus();
    await tester.pumpAndSettle();
    final code = field.controller;
    code.fullText = 'invalid';
    await tester.pumpAndSettle();
    expect(code.fullText, 'invalid');
    await tester.tap(find.byKey(_submit));
    await tester.pumpAndSettle();
    expect(find.textContaining('Revisa la sintaxis'), findsOneWidget);
    expect(code.fullText, 'invalid');
    expect(current, isNull);
    code.fullText = customSourceTemplate;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_submit));
    await tester.pump();
    expect(current?.cancelled, isFalse);
    expect(tester.widget<CodeField>(find.byType(CodeField)).readOnly, isTrue);
    await tester.tap(find.byKey(_cancel));
    await tester.pumpAndSettle();
    expect(current?.cancelled, isTrue);
    pending.complete([]);
    await tester.pumpAndSettle();
    expect(find.byType(CreateSourceDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
