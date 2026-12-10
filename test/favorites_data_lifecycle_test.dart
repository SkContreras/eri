import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/data/services/unified_catalog_store.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/favorites_page.dart';
import 'package:jiruhub/views/widgets/extension_item_card.dart';
import 'package:path/path.dart' as p;

class _Settings extends Fake implements Box<dynamic> {
  final valuesByKey = <dynamic, dynamic>{};
  final events = StreamController<BoxEvent>.broadcast();
  int delivered = 0;

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      valuesByKey.containsKey(key) ? valuesByKey[key] : defaultValue;

  @override
  Future<void> put(dynamic key, dynamic value) async {
    valuesByKey[key] = value;
    events.add(BoxEvent(key, value, false));
  }

  @override
  Stream<BoxEvent> watch({dynamic key}) => events.stream
      .where((event) => key == null || event.key == key)
      .map((event) {
        delivered++;
        return event;
      });
}

class _Translations extends LocalizationsDelegate<FlutterI18n> {
  const _Translations();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<FlutterI18n> load(Locale locale) => SynchronousFuture(
    FlutterI18n(null, '.')
      ..decodedMap = {
        'home': {'favorite-all': 'Favorites {type}'},
      },
  );

  @override
  bool shouldReload(_Translations old) => false;
}

ExtensionService _source(String package, ExtensionType type) =>
    ExtensionService()
      ..extension = Extension(
        package: package,
        name: package,
        version: '1',
        author: '',
        lang: '',
        license: '',
        type: type,
        webSite: '',
      );

Favorite _favorite(int id, String title, ExtensionType type) => Favorite()
  ..id = id
  ..package = 'source'
  ..url = '/$id'
  ..type = type
  ..title = title
  ..date = DateTime(2025, 1, id);

Widget _app({ExtensionType? type, Brightness brightness = Brightness.light}) =>
    fluent.FluentApp(
      theme: fluent.FluentThemeData(brightness: brightness),
      localizationsDelegates: const [_Translations()],
      home: Material(
        child: FavoritesPage(key: const ValueKey('favorites'), type: type),
      ),
    );

Future<List<Favorite>> _query(WidgetTester tester) => tester
    .widget<FutureBuilder<List<Favorite>>>(
      find.descendant(
        of: find.byType(FavoritesPage),
        matching: find.byType(FutureBuilder<List<Favorite>>),
      ),
    )
    .future!;

List<String> _titles(WidgetTester tester) => tester
    .widgetList<ExtensionItemCard>(find.byType(ExtensionItemCard))
    .map((card) => card.title)
    .toList();

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  // Isar delivers native work through real isolate messages. Yield to those
  // messages, then pump the widget test's fake microtasks and scheduled frame.
  for (var turn = 0; turn < 100; turn++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 1));
    if (ready()) return;
  }
  fail('Native favorite update did not reach the page');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final settings = _Settings();
  final nativeLibrary = File(
    p.join(Directory.current.path, 'app', 'lib', 'libisar.so'),
  );
  final nativeAvailable =
      Platform.isLinux &&
      Abi.current() == Abi.linuxX64 &&
      nativeLibrary.existsSync();
  // These widget tests use the bundled Linux x64 Isar core.
  final nativeSkip = !nativeAvailable;
  Directory? databaseDirectory;

  setUpAll(() async {
    JiruHubStorage.settings = settings;
    if (nativeAvailable) {
      await Isar.initializeIsarCore(
        libraries: {Abi.linuxX64: nativeLibrary.absolute.path},
      );
      databaseDirectory = await Directory.systemTemp.createTemp(
        'sameeri-favorites-lifecycle-',
      );
      JiruHubStorage.database = await Isar.open(
        [FavoriteSchema],
        directory: databaseDirectory!.path,
        name: 'favorites-lifecycle',
      );
    }
  });

  setUp(() async {
    settings.valuesByKey.clear();
    settings.delivered = 0;
    ExtensionUtils.runtimes.clear();
    if (nativeAvailable) {
      final db = JiruHubStorage.database;
      await db.writeTxn(() => db.favorites.clear());
    }
  });

  tearDownAll(() async {
    ExtensionUtils.runtimes.clear();
    await settings.events.close();
    if (databaseDirectory != null) {
      await JiruHubStorage.database.close(deleteFromDisk: true);
      await databaseDirectory!.delete(recursive: true);
    }
  });

  testWidgets(
    'rebuilds reuse the query while catalog changes regroup existing data',
    (tester) async {
      final db = DatabaseService.db;
      await tester.runAsync(
        () => db.writeTxn(
          () => db.favorites.putAll([
            _favorite(1, 'First', ExtensionType.bangumi),
            _favorite(2, 'Second', ExtensionType.bangumi),
          ]),
        ),
      );
      await tester.pumpWidget(_app());
      await _pumpUntil(tester, () => _titles(tester).length == 2);
      final state = tester.state(find.byType(FavoritesPage));
      final query = _query(tester);
      expect(_titles(tester), ['Second', 'First']);

      await tester.pumpWidget(_app(brightness: Brightness.dark));
      expect(tester.state(find.byType(FavoritesPage)), same(state));
      expect(_query(tester), same(query));
      expect(_titles(tester), ['Second', 'First']);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      await settings.put(UnifiedCatalogStore.bindingsKey, {
        for (final id in [1, 2])
          UnifiedCatalogStore.destination('source', '/$id'): {
            'root': 7,
            'release': id,
            'title': 'Shared series',
          },
      });
      await tester.pump();
      expect(_titles(tester), ['Second']);
      expect(_query(tester), same(query));

      await settings.put(UnifiedCatalogStore.bindingsKey, <String, Object?>{});
      await tester.pump();
      expect(_titles(tester), ['Second', 'First']);
      expect(_query(tester), same(query));
      await settings.put(UnifiedCatalogStore.preferencesKey, <String, Object?>{});
      await tester.pump();
      expect(_query(tester), same(query));

      await tester.pumpWidget(const SizedBox.shrink());
      expect(settings.events.hasListener, isFalse);
      expect(tester.takeException(), isNull);
    },
    skip: nativeSkip,
  );

  testWidgets(
    'native favorite additions and removals invalidate the cached query',
    (tester) async {
      ExtensionUtils.runtimes['source'] = _source(
        'source',
        ExtensionType.bangumi,
      );
      await tester.pumpWidget(_app());
      await _pumpUntil(
        tester,
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      );
      final emptyQuery = _query(tester);
      expect(_titles(tester), isEmpty);

      await tester.runAsync(() async {
        await DatabaseService.toggleFavorite(
          package: 'source',
          url: '/added',
          name: 'Added favorite',
        );
      });
      await _pumpUntil(tester, () => _titles(tester).isNotEmpty);
      expect(_titles(tester), ['Added favorite']);
      final populatedQuery = _query(tester);
      expect(populatedQuery, isNot(same(emptyQuery)));

      await tester.runAsync(() async {
        await DatabaseService.toggleFavorite(
          package: 'source',
          url: '/added',
          name: 'Added favorite',
        );
      });
      await _pumpUntil(tester, () => _titles(tester).isEmpty);
      expect(_query(tester), isNot(same(populatedQuery)));

      await tester.pumpWidget(const SizedBox.shrink());
      final delivered = settings.delivered;
      expect(settings.events.hasListener, isFalse);
      await settings.put(UnifiedCatalogStore.bindingsKey, <String, Object?>{});
      await tester.runAsync(() async {
        await DatabaseService.toggleFavorite(
          package: 'source',
          url: '/after-close',
          name: 'After close',
        );
      });
      await tester.pump();
      expect(settings.delivered, delivered);
      expect(find.byType(FavoritesPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: nativeSkip,
  );

  testWidgets(
    'changing the favorite type replaces the query without replacing state',
    (tester) async {
      final db = DatabaseService.db;
      await tester.runAsync(
        () => db.writeTxn(
          () => db.favorites.putAll([
            _favorite(1, 'Anime', ExtensionType.bangumi),
            _favorite(2, 'Manga', ExtensionType.manga),
          ]),
        ),
      );
      await tester.pumpWidget(_app(type: ExtensionType.bangumi));
      await _pumpUntil(tester, () => _titles(tester).contains('Anime'));
      expect(_titles(tester), ['Anime']);
      final state = tester.state(find.byType(FavoritesPage));
      final animeQuery = _query(tester);

      await tester.pumpWidget(_app(type: ExtensionType.manga));
      expect(tester.state(find.byType(FavoritesPage)), same(state));
      expect(_query(tester), isNot(same(animeQuery)));
      await _pumpUntil(tester, () => _titles(tester).contains('Manga'));
      expect(_titles(tester), ['Manga']);
      final mangaQuery = _query(tester);

      await tester.pumpWidget(_app());
      expect(_query(tester), isNot(same(mangaQuery)));
      await _pumpUntil(tester, () => _titles(tester).length == 2);
      expect(_titles(tester), ['Manga', 'Anime']);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(settings.events.hasListener, isFalse);
      expect(tester.takeException(), isNull);
    },
    skip: nativeSkip,
  );
}
