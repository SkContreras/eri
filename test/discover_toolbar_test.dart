import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/discover_filters.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/router/router.dart' show rootNavigatorKey;
import 'package:jiruhub/views/pages/search/catalog_results.dart' show CatalogOrder;
import 'package:jiruhub/views/pages/search/discover_poster.dart';
import 'package:jiruhub/views/pages/search/unified_catalog.dart';

import 'discover_catalog_test.dart' show result;

void main() {
  final toolbar = find.byKey(const ValueKey('discover-toolbar'));
  final preferences = find.byKey(const ValueKey('discover-preferences-panel'));
  final filters = find.byKey(const ValueKey('discover-filters-panel'));

  testWidgets('Spanish actions share one row with both desktop rail widths', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final ctl = TextEditingController();
    addTearDown(ctl.dispose);
    final app = MaterialApp(
      navigatorKey: rootNavigatorKey, locale: const Locale('es'),
      supportedLocales: const [Locale('es')],
      localizationsDelegates: [
        FlutterI18nDelegate(translationLoader: FileTranslationLoader(
          basePath: 'assets/i18n', fallbackFile: 'en', forcedLocale: const Locale('es'))),
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: Scaffold(body: MediaQuery(
        // Ahem's uniform square glyphs are wider than Segoe UI.
        data: const MediaQueryData(textScaler: TextScaler.linear(.84)),
        child: UnifiedCatalog(
          sources: [result('A', [ExtensionListItem(title:'Fixture',url:'/a')])],
          query: '', type: null, controller: ctl, onSearch: (_) {},
          onType: (_) {}, onMore: () {}, onSource: (_) {}, onMetadataChanged: (_) {},
        ),
      )),
    );
    for (final rail in [204.0, 72.0]) {
      tester.view.physicalSize = Size(1266 - rail, 713);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      final y = tester.getCenter(find.byType(TextField)).dy;
      for (final action in ['Agregar fuente', 'Filtros', 'Por fuente']) {
        expect(tester.getCenter(find.text(action)).dy, closeTo(y, 1));
      }
      expect(tester.getSize(toolbar).height, lessThan(110));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('cancel discards a draft and one Apply commits type, tag, year and sort', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1806, 980);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    ExtensionType? type;
    var selection = DiscoverFilters.empty;
    final rows = [result('A', [
      ExtensionListItem(title: 'Demo', url: '/a', tags: ['Drama'], releaseDate: '2024'),
    ])];
    var commits = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, setState) => UnifiedCatalog(
        sources: rows, controller: controller, type: type, query: '', filterSelection: selection,
        onSearch: (_) {}, onMore: () {}, onSource: (_) {},
        onFiltersChanged: (value) => setState(() { selection = value; commits++; }),
        onType: (value) => setState(() {
          type = value.type;
          selection = value.filters;
          commits++;
        }),
      ),
    ))));
    Future<void> press(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }
    final video = find.byKey(const ValueKey('discover-type-bangumi'));
    final apply = find.byKey(const ValueKey('discover-apply'));
    expect(video, findsNothing);
    await press(find.text('search.filter'));
    await press(video);
    await press(find.byTooltip('common.close'));
    expect(commits, 0);
    expect(find.byType(InputChip), findsNothing);
    await press(find.text('search.filter'));
    await press(video);
    await press(find.byTooltip('search.tag'));
    await press(find.widgetWithText(CheckedPopupMenuItem<String>, 'Drama'));
    await press(find.byTooltip('search.year'));
    await press(find.widgetWithText(CheckedPopupMenuItem<int>, '2024'));
    await press(find.byTooltip('search.sort'));
    await press(find.widgetWithText(CheckedPopupMenuItem<CatalogOrder>, 'search.newest'));
    expect(commits, 0);
    await press(apply);
    expect(commits, 1);
    expect(type, ExtensionType.bangumi);
    expect(selection, (tag: 'drama', year: 2024));
    expect(find.text('search.filter (4)'), findsOneWidget);
    expect(find.byType(InputChip), findsNWidgets(4));
    expect(find.widgetWithText(InputChip, 'search.newest'), findsOneWidget);
    tester.widget<InputChip>(find.widgetWithText(InputChip, 'extension-type.video')).onDeleted!();
    await tester.pumpAndSettle();
    expect(commits, 2);
    expect(type, isNull);
    expect(selection, (tag: 'drama', year: 2024));
    expect(find.widgetWithText(InputChip, 'search.newest'), findsOneWidget);
    await press(find.text('search.reset'));
    expect(commits, 3);
    expect(selection, DiscoverFilters.empty);
    expect(find.byType(InputChip), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a partial outage is silent in the grid and retry remains available', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var retries = 0;
    final failed = result('AnimeD23', [])..error = 'Timeout';
    Future<void> show({required bool allFailed}) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: UnifiedCatalog(
        sources: [
          failed,
          if (!allFailed) result('A', [ExtensionListItem(title: 'Available', url: '/a')]),
        ], query: '', type: null, controller: controller,
        onSearch: (_) {}, onType: (_) {}, onMore: () {}, onSource: (_) {},
        onRetry: () => retries++, metadataLoading: true, metadataEnabled: true,
        onMetadataChanged: (_) {},
      ))));
    }
    await show(allFailed: false);
    expect(find.byType(DiscoverPoster), findsOneWidget);
    expect(find.textContaining('AnimeD23'), findsNothing);
    expect(find.textContaining('search.unavailable'), findsNothing);
    expect(find.text('search.retry'), findsNothing);
    expect(find.text('search.metadata-loading'), findsNothing);
    await tester.tap(find.text('search.by-source'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('search.retry'));
    expect(retries, 1);
    await tester.tap(find.text('search.by-source'));
    await tester.pumpAndSettle();
    await show(allFailed: true);
    expect(find.text('search.incomplete-results'), findsOneWidget);
    expect(find.textContaining('AnimeD23'), findsNothing);
    await tester.tap(find.text('search.retry'));
    expect(retries, 2);
    expect(tester.takeException(), isNull);
  });

  for (final width in [1648.0, 390.0]) {
    testWidgets('compact toolbar and opt-in preferences at width $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final changes = <bool>[];
      final rows = [result('A', [ExtensionListItem(title:'Fixture',url:'/a')])];
      await tester.pumpWidget(MaterialApp(theme:ThemeData.dark(),home:Scaffold(
        body: StatefulBuilder(builder:(context,setState) => UnifiedCatalog(
          sources:rows, query:'', type:null, controller:controller,
          onSearch:(_) {},onType:(_) {},onMore:() {},onSource:(_) {},
          metadataEnabled:changes.isNotEmpty && changes.last,
          onMetadataChanged:(value) => setState(() => changes.add(value)),
        )),
      )));
      expect(toolbar,findsOneWidget);
      expect(find.byType(Switch),findsNothing);
      expect(find.text('search.metadata-explanation'),findsNothing);
      expect(changes,isEmpty);
      final originalTop = tester.getTopLeft(find.byType(DiscoverPoster).first).dy;
      if(width>1000) {
        // Unit fixture uses untranslated keys and the test font, making
        // categories wider than actual Spanish/English labels. The localized
        // preview independently enforces the tighter desktop height budget.
        expect(tester.getSize(toolbar).height,lessThan(155));
        expect(tester.getCenter(find.text('search.discover')).dy,
          closeTo(tester.getCenter(find.byType(TextField)).dy,2));
      }
      await tester.tap(find.byTooltip('search.preferences'));
      await tester.pumpAndSettle();
      expect(preferences,findsOneWidget);
      expect(find.text('search.metadata-explanation'),findsOneWidget);
      expect(tester.getTopLeft(find.byType(DiscoverPoster).first).dy,greaterThan(originalTop));
      expect(tester.widget<Switch>(find.byType(Switch)).value,isFalse);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(changes,[true]);
      expect(tester.widget<Switch>(find.byType(Switch)).value,isTrue);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(changes,[true,false]);
      await tester.tap(find.byTooltip('search.preferences'));
      await tester.pumpAndSettle();
      expect(preferences,findsNothing);
      expect(tester.getTopLeft(find.byType(DiscoverPoster).first).dy,closeTo(originalTop,.01));
      expect(tester.takeException(),isNull);
    });
  }

  testWidgets('collapsed filters remain applied, individually removable, and do not change metadata consent', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final changes = <DiscoverFilterSelection>[];
    final metadata = <bool>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
      sources:[result('A',[
        ExtensionListItem(title:'Drama title',url:'/d',tags:['Drama']),
        ExtensionListItem(title:'Action title',url:'/a',tags:['Action']),
      ])],query:'',type:null,controller:controller,
      onSearch:(_) {},onType:(_) {},onMore:() {},onSource:(_) {},
      onFiltersChanged:changes.add,onMetadataChanged:metadata.add,
    ))));
    await tester.tap(find.text('search.filter'));
    await tester.pumpAndSettle();
    expect(filters,findsOneWidget);
    await tester.tap(find.byTooltip('search.tag'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>,'Drama'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('discover-apply')));
    await tester.tap(find.byKey(const ValueKey('discover-apply')));
    await tester.pumpAndSettle();
    expect(changes,[(tag:'drama',year:null)]);
    expect(find.byType(DiscoverPoster),findsOneWidget);
    expect(find.text('search.filter (1)'),findsOneWidget);
    expect(filters,findsNothing);
    expect(find.byType(InputChip),findsOneWidget);
    expect(find.byType(DiscoverPoster),findsOneWidget);
    expect(find.byTooltip('search.local-filter-scope'),findsOneWidget);
    tester.widget<InputChip>(find.byType(InputChip)).onDeleted!();
    await tester.pumpAndSettle();
    expect(changes.last,DiscoverFilters.empty);
    expect(find.byType(DiscoverPoster),findsNWidgets(2));
    expect(metadata,isEmpty);
    await tester.tap(find.byTooltip('search.preferences'));
    await tester.pumpAndSettle();
    expect(preferences,findsOneWidget);
    await tester.tap(find.text('search.filter'));
    await tester.pumpAndSettle();
    expect(filters,findsOneWidget);
    expect(preferences,findsNothing);
    expect(tester.takeException(),isNull);
  });

  testWidgets('search icon and enter submit the same trimmed query; clear submits empty query', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final queries = <String>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
      sources:[result('A',[ExtensionListItem(title:'Fixture',url:'/a')])],
      query:'',type:null,controller:controller,
      onSearch:queries.add,onType:(_) {},onMore:() {},onSource:(_) {},
    ))));
    await tester.enterText(find.byType(TextField),'  Hoshi  ');
    await tester.tap(find.byTooltip('search.submit-query'));
    expect(queries,['Hoshi']);
    await tester.enterText(find.byType(TextField),'  Star  ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    expect(queries,['Hoshi','Star']);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('search.clear-query'));
    expect(queries,['Hoshi','Star','']);
    expect(controller.text,isEmpty);
    expect(tester.takeException(),isNull);
  });

  testWidgets('metadata recovery lives in preferences without shifting the results', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    var retries = 0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:UnifiedCatalog(
      sources:[result('A',[ExtensionListItem(title:'Fixture',url:'/a')])],
      query:'',type:null,controller:controller,onSearch:(_) {},onType:(_) {},
      onMore:() {},onSource:(_) {},metadataEnabled:true,metadataFailed:true,
      onMetadataChanged:(_) {},onMetadataRetry:() => retries++,
    ))));
    expect(preferences,findsNothing);
    expect(find.text('search.metadata-unavailable'),findsNothing);
    await tester.tap(find.byTooltip('search.preferences'));
    await tester.pumpAndSettle();
    expect(find.text('search.metadata-unavailable'),findsOneWidget);
    await tester.tap(find.text('search.retry'));
    expect(retries,1);
    expect(find.byType(DiscoverPoster),findsOneWidget);
  });

  testWidgets('narrow window and increased text scaling wrap controls without overflow', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:MediaQuery(
      data:const MediaQueryData(size:Size(320,1000),textScaler:TextScaler.linear(2)),
      child:UnifiedCatalog(
        sources:[result('A',[ExtensionListItem(title:'Fixture',url:'/a')])],
        query:'',type:null,controller:controller,onSearch:(_) {},onType:(_) {},
        onMore:() {},onSource:(_) {},onMetadataChanged:(_) {},
      ),
    ))));
    expect(toolbar,findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.tap(find.byTooltip('search.preferences'));
    await tester.pumpAndSettle();
    expect(preferences,findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
