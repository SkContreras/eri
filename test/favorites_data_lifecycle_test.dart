import 'package:jiruhub/data/services/favorite_library.dart';
import 'dart:async';
import 'dart:collection';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/controllers/search_controller.dart' show SearchResult;
import 'package:jiruhub/data/services/discover_metadata_controller.dart';
import 'package:jiruhub/views/pages/search/catalog_results.dart';
import 'package:jiruhub/data/services/anilist_library_sync.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/favorite_releases.dart';
import 'package:jiruhub/data/services/history_shelf.dart';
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

class _CountedBindings extends MapView<String, Object> {
  _CountedBindings(super.map);
  int visits = 0;
  @override
  Iterable<MapEntry<String, Object>> get entries sync* {
    for (final row in super.entries) {
      visits++;
      yield row;
    }
  }
}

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

Widget _app({
  ExtensionType? type,
  Brightness brightness = Brightness.light,
  bool active = true,
}) => fluent.FluentApp(
  theme: fluent.FluentThemeData(brightness: brightness),
  localizationsDelegates: const [
    DefaultMaterialLocalizations.delegate,
    _Translations(),
  ],
  home: TickerMode(
    enabled: active,
    child: Material(
      child: FavoritesPage(key: const ValueKey('favorites'), type: type),
    ),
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
  final customLibrary = Platform.environment['ISAR_TEST_LIB'];
  final nativeLibrary = File(customLibrary ??
      p.join(Directory.current.path, 'app', 'lib', 'libisar.so'));
  final nativeAvailable = (customLibrary != null ||
      Platform.isLinux && Abi.current() == Abi.linuxX64) && nativeLibrary.existsSync();
  final nativeSkip = !nativeAvailable;
  Directory? databaseDirectory;

  setUpAll(() async {
    JiruHubStorage.settings = settings;
    if (nativeAvailable) {
      await Isar.initializeIsarCore(
        libraries: {Abi.current(): nativeLibrary.absolute.path},
      );
      databaseDirectory = await Directory.systemTemp.createTemp(
        'sameeri-favorites-lifecycle-',
      );
      JiruHubStorage.database = await Isar.open(
        [FavoriteSchema, JiruHubDetailSchema],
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
      await db.writeTxn(() async {
        await db.favorites.clear();
        await db.jiruHubDetails.clear();
      });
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

  void mirror(List<int> ids) {
    settings.valuesByKey.addAll({
      SettingKey.aniListToken: 'fixture',
      SettingKey.aniListUserId: '51',
      AniListLibrarySync.libraryKey: {
        'owner': '51',
        'entries': [
          for (final id in ids)
            {
              'id': id,
              'title': 'Sample $id',
              'status': 'PLANNING',
              'progress': 0,
            },
        ],
      },
    });
  }

  Map<String, Object> binding(int root, int release) => {
    'version': '1',
    'root': root,
    'release': release,
    'title': 'Sample $release',
  };
  String key(String package, int id) =>
      UnifiedCatalogStore.destination(package, '/$id');
  JiruHubDetail details(String source, int id, int media) => JiruHubDetail()
    ..package = source
    ..url = '/$id'
    ..data = '{}'
    ..aniListID = '$media';
  Favorite local(String source, int id, int media) =>
      _favorite(id, 'Sample $media', ExtensionType.bangumi)..package = source;

  test('AniList translations and presentation labels share one card, never a binding', () {
    mirror([77]);
    final entry = AniListLibraryEntry.fromCollection({
      'media': {
        'id': 77,
        'title': {
          'userPreferred': 'Frieren: Beyond Journey’s End',
          'romaji': 'Sousou no Frieren',
          'english': 'Frieren: Beyond Journey’s End',
          'native': '葬送のフリーレン',
        },
        'coverImage': {'large': 'https://s4.anilist.co/fixture.jpg'},
      },
      'progress': 7,
    }, 'CURRENT')!;
    final cached = AniListLibraryEntry.fromRecord(entry.toRecord())!;
    expect(cached.aliases, ['Sousou no Frieren', '葬送のフリーレン']);
    final rows = [
      local('a', 1, 77)..title = 'Sousou no Frieren [1080p]',
      local('b', 2, 77)..title = '葬送のフリーレン (Latino)',
      local('c', 3, 77)..title = "Frieren: Beyond Journey's End",
    ];
    final group = LibraryGroup.build(
      rows, const FavoriteReleases(), [cached], const {},
    ).single;
    expect(group.title, entry.title);
    expect(group.cover, entry.cover);
    expect(group.remote?.progress, 7);
    expect(group.sources, rows);
    expect(group.linked, isFalse);
    expect(rows.first.title, 'Sousou no Frieren [1080p]');
    expect(const FavoriteReleases().release(rows.first), isNull);
    expect(LibraryGroup.build(
      rows, const FavoriteReleases(), [cached], const {}, includeRemoteOnly: false,
    ).single.sources, rows);
  });

  test('ambiguous aliases, movies, years and sequels do not merge', () {
    mirror([77, 78]);
    final entries = [
      for (final id in [77, 78])
        AniListLibraryEntry(id: id, title: 'Work $id', aliases: const ['Shared'],
          status: 'CURRENT', progress: 0, adult: false),
    ];
    final rows = [
      for (final name in ['Shared', 'Work 77 Movie', 'Work 77 Season 2',
          'Work 77 (2020)', 'K-ON!', 'K-ON!!'])
        local('a', 1, 77)..title = name,
    ];
    final groups = LibraryGroup.build(rows, const FavoriteReleases(), entries, const {});
    expect(groups, hasLength(rows.length + 2));
    expect(groups.where((g) => g.remote != null).every((g) => g.sources.isEmpty), isTrue);
    expect(LibraryGroup.build(rows, const FavoriteReleases(), entries, const {},
        includeRemoteOnly: false), hasLength(rows.length));
  });

  test('offline aliases group sources without binding or merging other seasons', () {
    mirror([77, 78]);
    final a = local('a', 1, 77);
    final b = local('b', 2, 77)..title = 'Another name';
    final comic = _favorite(3, 'Sample 77', ExtensionType.manga);
    final groups = LibraryGroup.build(
      [a, b, comic], const FavoriteReleases(),
      AniListLibrarySync.shared.entries, {'Another name': 77},
    );
    expect(groups, hasLength(3));
    expect(groups.first.sources, [a, b]);
    expect(groups.first.remote?.id, 77);
    expect(groups.first.linked, isFalse);
    expect(groups[1].sources.single, comic);
    expect(groups.last.remote?.id, 78);
    expect(const FavoriteReleases().release(b), isNull);
  });

  test('conflicting release IDs never absorb a same-title unlinked favorite', () {
    mirror([77, 78]);
    final rows = [for (final id in [1, 2, 3]) local('a', id, 77)];
    final links = FavoriteReleases({
      FavoriteReleases.key(rows[0]): 77, FavoriteReleases.key(rows[1]): 78,
    });
    final groups = LibraryGroup.build(
      rows, links, AniListLibrarySync.shared.entries, const {},
    );
    expect(groups.map((g) => g.remote?.id), [77, 78, null]);
    expect(groups.last.sources.single, rows.last);
  });

  Future<void> fixture(
    WidgetTester tester,
    List<Favorite> rows,
    List<JiruHubDetail> data,
  ) async {
    final db = DatabaseService.db;
    await tester.runAsync(
      () => db.writeTxn(() async {
        await db.favorites.putAll(rows);
        await db.jiruHubDetails.putAll(data);
      }),
    );
    // Use only the mirror. Do not start any network synchronization.
    await tester.pumpWidget(_app(active: false));
    await _pumpUntil(tester, () => _titles(tester).isNotEmpty);
  }

  Finder remote(int id) => find.byKey(ValueKey(('remote', id)));

  testWidgets(
    'the same linked release is displayed once and keeps its usable local source',
    (t) async {
      mirror([77]);
      ExtensionUtils.runtimes['a'] = _source('a', ExtensionType.bangumi)
        ..isinit = true;
      await fixture(
        t,
        [local('a', 1, 77)..title = 'Local name', local('b', 2, 77)],
        [details('a', 1, 77), details('b', 2, 77)],
      );
      expect(_titles(t), ['Sample 77']);
      final card = t.widget<ExtensionItemCard>(find.byType(ExtensionItemCard));
      expect(card.package, 'a');
      expect(card.update, isNotNull);
      expect(remote(77), findsNothing);
      await t.runAsync(
        () async => expect(await DatabaseService.db.favorites.count(), 2),
      );
      await t.pumpWidget(const SizedBox());
    },
    skip: nativeSkip,
  );

  testWidgets(
    'two seasons stay local and dropping one from the mirror keeps the other',
    (t) async {
      mirror([77, 78]);
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 77),
        key('b', 2): binding(77, 78),
      };
      final rows = [local('b', 2, 78), local('a', 1, 77)];
      await fixture(t, rows, []);
      expect(_titles(t), ['Sample 78', 'Sample 77']);
      expect(remote(77), findsNothing);
      expect(remote(78), findsNothing);
      settings.valuesByKey[AniListLibrarySync.knownKey] = {
        '51': [77, 78],
      };
      mirror([77]);
      await settings.put(
        AniListLibrarySync.libraryKey,
        settings.get(AniListLibrarySync.libraryKey),
      );
      await t.pump();
      expect(_titles(t), ['Sample 77']);
      expect(const FavoriteReleases().visible(rows).single.url, '/1');
      await t.pumpWidget(const SizedBox());
    },
    skip: nativeSkip,
  );

  testWidgets(
    'a shared title needs confirmation and the link updates the mounted library',
    (t) async {
      mirror([77]);
      final item = local('a', 1, 77);
      await fixture(t, [item], []);
      expect(remote(77), findsNothing);
      expect(_titles(t), ['Sample 77']);
      final verify = find.byKey(const ValueKey(('verify', 77)));
      await t.tap(verify);
      await t.pumpAndSettle();
      expect(find.text('Sample 77 · AniList #77'), findsOneWidget);
      await t.tap(find.text('common.cancel'));
      await t.pumpAndSettle();
      expect(verify, findsOneWidget);
      await t.tap(verify);
      await t.pumpAndSettle();
      await t.tap(find.byType(ListTile));
      await _pumpUntil(t, () => verify.evaluate().isEmpty);
      await t.runAsync(() async {
        expect(
          (await DatabaseService.getJiruHubDetail('a', '/1'))?.aniListID,
          '77',
        );
        expect(
          await DatabaseService.linkUnidentifiedFavorite(item, 78),
          isFalse,
        );
      });
      await t.pumpWidget(const SizedBox());
    },
    skip: nativeSkip,
  );

  testWidgets(
    'a manual correction supersedes catalog and is retained after invalidation',
    (t) async {
      mirror([77, 78]);
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 77),
      };
      await fixture(t, [local('a', 1, 77)], [details('a', 1, 77)]);
      final previous = _query(t);
      await settings.put(UnifiedCatalogStore.bindingsKey, <String, dynamic>{});
      await t.pump();
      expect(remote(77), findsNothing);
      await settings.put(UnifiedCatalogStore.bindingsKey, {
        key('a', 1): binding(77, 77),
      });
      await t.runAsync(() async {
        await DatabaseService.putJiruHubDetail(
          'a',
          '/1',
          ExtensionDetail(title: 'Sample'),
          anilistID: '78',
        );
      });
      await _pumpUntil(t, () => remote(78).evaluate().isEmpty);
      expect(remote(77), findsOneWidget);
      expect(_query(t), same(previous));
      await t.runAsync(() async {
        await DatabaseService.putJiruHubDetail(
          'a',
          '/1',
          ExtensionDetail(title: 'Sample'),
          anilistID: '',
        );
      });
      await _pumpUntil(t, () => remote(77).evaluate().isEmpty);
      expect(remote(78), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
    skip: nativeSkip,
  );

  test(
    'a missing or inactive extension can only fall back to the same release',
    () {
      ExtensionUtils.runtimes['b'] = _source('b', ExtensionType.bangumi)
        ..isinit = true;
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 78),
        key('b', 2): binding(77, 77),
      };
      expect(UnifiedCatalogStore.playableDestination('a', '/1'), (
        package: 'a',
        url: '/1',
      ));
      ExtensionUtils.runtimes['a'] = _source('a', ExtensionType.bangumi)
        ..isinit = false;
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 78),
        key('b', 2): binding(77, 78),
      };
      expect(UnifiedCatalogStore.playableDestination('a', '/1'), (
        package: 'b',
        url: '/2',
      ));
      const corrected = FavoriteReleases({(package: 'a', url: '/1'): 79});
      expect(corrected.destination(local('a', 1, 79)), (
        package: 'a',
        url: '/1',
      ));
    },
  );

  test(
    'Discover and Favorites agree after a manual ID supersedes the catalog',
    () async {
      const source = (package: 'a', url: '/1');
      final runtime = ExtensionUtils.runtimes['a'] = _source('a', ExtensionType.bangumi)
        ..isinit = true;
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 77),
      };
      final results = [
        SearchResult(
          runitme: runtime,
          result: [ExtensionListItem(title: 'Sample', url: '/1')],
          completed: true,
        ),
      ];
      final controller = DiscoverMetadataController(
        onlineAllowed: () => false, homeCache: () => const [], debounce: Duration.zero,
      );
      addTearDown(controller.dispose);
      Future<void> link(String value) => DatabaseService.putJiruHubDetail(
        'a', '/1', ExtensionDetail(title: 'Sample'), anilistID: value,
      );
      await link('78');
      final ready = Completer<void>();
      controller.addListener(() {
        if (!ready.isCompleted && controller.localEvidence[source]?.id == 78) {
          ready.complete();
        }
      });
      controller.update(results, 'Sample');
      await ready.future.timeout(const Duration(seconds: 5));
      for (final id in [78, 79, 77]) {
        if (id != 78) {
          await link(id == 77 ? '' : '$id');
          await Future<void>.delayed(Duration.zero);
        }
        final evidence = controller.localEvidence;
        expect(evidence[source]?.id, id);
        final catalog = CatalogResults(results, 'Sample', localEvidence: evidence);
        final groups = CatalogProjection(
          catalog.titles,
          bindings: UnifiedCatalogStore.destinationIndex(),
          localEvidence: evidence,
        ).groups;
        expect(groups.single.verifiedReleases[source], id);
        if (id != 77) expect(groups.single.canonicalRoot, isNot(77));
        final favorite = local('a', 1, 77);
        final releases = await FavoriteReleases.load([favorite]);
        expect(releases.release(favorite), id);
      }
    },
    skip: nativeSkip,
  );

  test(
    'an inactive source cannot redirect through a manually relinked alternative',
    () async {
      final origin = local('a', 1, 78);
      final backup = ExtensionUtils.runtimes['b'] = _source(
        'b',
        ExtensionType.bangumi,
      )..isinit = true;
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 78),
        key('b', 2): binding(77, 78),
        key('c', 3): binding(77, 77),
      };
      const releases = FavoriteReleases();
      expect(await releases.availableDestination(origin), (package: 'b', url: '/2'));
      await DatabaseService.putJiruHubDetail(
        'b', '/2', ExtensionDetail(title: 'Sample'), anilistID: '77',
      );
      expect(await releases.availableDestination(origin), isNull);
      await DatabaseService.putJiruHubDetail(
        'b', '/2', ExtensionDetail(title: 'Sample'), anilistID: '78',
      );
      backup.isinit = false;
      expect(await releases.availableDestination(origin), isNull);
    },
    skip: nativeSkip,
  );

  test(
    'a changed link prevents a stale group deletion or metadata overwrite',
    () async {
      final db = DatabaseService.db;
      final rows = [local('a', 1, 78), local('b', 2, 78)];
      await db.writeTxn(() async {
        await db.favorites.putAll(rows);
        await db.jiruHubDetails.putAll([details('a', 1, 78), details('b', 2, 78)]);
      });
      await DatabaseService.putJiruHubDetail(
        'b', '/2', ExtensionDetail(title: 'Corrected'), anilistID: '77',
      );
      // A delayed metadata response contains the old link.
      await DatabaseService.putJiruHubDetail(
        'b', '/2', ExtensionDetail(title: 'Fresh metadata'),
        anilistID: '78', preserveAniListLink: true,
      );
      expect(await DatabaseService.linkedAniListId('b', '/2'), 77);
      expect(await DatabaseService.removeFavorites(
        rows, matches: (_, id) => id == 78,
      ), isFalse);
      expect(await db.favorites.count(), 2);
    },
    skip: nativeSkip,
  );

  test('missing favorite sources share a single reverse catalog index', () {
    final bindings = _CountedBindings({
      for (var id = 1; id <= 1000; id++) key('x', id): binding(id, id),
    });
    settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = bindings;
    for (var id = 1; id <= 20; id++) {
      UnifiedCatalogStore.playableDestination('x', '/$id');
    }
    expect(bindings.visits, 1000);
  });

  DetailPageController controllerFor(String package, int id) {
    final runtime = ExtensionUtils.runtimes[package] = _source(
      package,
      ExtensionType.bangumi,
    )..isinit = true;
    final controller = DetailPageController(package: package, url: '/$id')
      ..runtime.value = runtime
      ..detail = ExtensionDetail(title: 'Sample')
      ..isLoading.value = false;
    addTearDown(controller.scrollController.dispose);
    return controller;
  }

  test(
    'removing one release leaves the other season and unrelated anime intact',
    () async {
      final db = DatabaseService.db;
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 77),
        key('b', 2): binding(77, 78),
        key('z', 3): binding(99, 99),
      };
      await db.writeTxn(
        () => db.favorites.putAll([
          local('a', 1, 77),
          local('b', 2, 78),
          local('z', 3, 99),
        ]),
      );
      final c = controllerFor('b', 2);
      await c.refreshFavorite();
      expect(c.isFavorite.value, isTrue);
      await c.toggleFavorite();
      expect(c.isFavorite.value, isFalse);
      final after = await DatabaseService.getFavoritesByType();
      expect(after.map((item) => item.id), [3, 1]);
      expect(AniListLibrarySync.connected, isFalse);
    },
    skip: nativeSkip,
  );

  test(
    'the heart checks the chosen ID even if the catalog still suggests an older one',
    () async {
      mirror([43]);
      settings.valuesByKey[AniListLibrarySync.knownKey] = {
        '51': [42, 43],
      };
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(42, 42),
      };
      final db = DatabaseService.db;
      await db.writeTxn(() async {
        await db.favorites.put(local('a', 1, 43));
        await db.jiruHubDetails.put(details('a', 1, 43));
      });
      final c = controllerFor('a', 1)..aniListID.value = '43';
      await c.refreshFavorite();
      expect(c.libraryAniListId, 43);
      expect(c.isFavorite.value, isTrue);
    },
    skip: nativeSkip,
  );

  test(
    'changing seasons scopes local additions, the heart and tracking to the visible release',
    () async {
      final db = DatabaseService.db;
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 77),
        key('b', 2): binding(77, 78),
      };
      ExtensionUtils.runtimes['b'] = _source('b', ExtensionType.bangumi)
        ..isinit = true;
      await db.writeTxn(() => db.favorites.put(local('a', 1, 77)));
      OfficialInstallment release(int id, String title) => OfficialInstallment(
        id: id,
        title: title,
        aliases: [title],
        format: 'TV',
        count: 12,
        date: id == 77 ? '2024-04-01' : '2025-04-01',
        finished: true,
        prequels: id == 77 ? {} : {77},
        sequels: id == 77 ? {78} : {},
        related: {},
      );
      final first = release(77, 'Example'),
          second = release(78, 'Example Season 2');
      final c = controllerFor('a', 1)
        ..aniListID.value = '77'
        ..officialStructure.value = OfficialAnimeStructure.build(first, [
          first,
          second,
        ]);
      await c.refreshFavorite();
      expect(c.isFavorite.value, isTrue);
      await c.selectRelease(78);
      expect(c.trackingMediaId, '78');
      expect(c.aniListID.value, '77');
      expect(c.isFavorite.value, isFalse);
      await c.toggleFavorite();
      expect(c.isFavorite.value, isTrue);
      final rows = await DatabaseService.getFavoritesByType();
      expect(rows.map((item) => item.url), ['/2', '/1']);
      expect(rows.first.title, second.title);
      await c.toggleFavorite();
      expect((await DatabaseService.getFavoritesByType()).single.url, '/1');
      for (final ambiguous in [null, 999]) {
        await c.selectRelease(ambiguous);
        expect(c.releaseNeedsConfirmation, isTrue);
        expect(c.trackingMediaId, isEmpty);
        expect(c.isFavorite.value, isFalse);
        await c.toggleFavorite();
        expect((await DatabaseService.getFavoritesByType()).single.url, '/1');
      }
      await c.selectRelease(77);
      expect(c.releaseNeedsConfirmation, isFalse);
      expect(c.trackingMediaId, '77');
      expect(c.isFavorite.value, isTrue);
    },
    skip: nativeSkip,
  );

  test(
    'history retains separately resumable seasons under one catalog root',
    () {
      settings.valuesByKey[UnifiedCatalogStore.bindingsKey] = {
        key('a', 1): binding(77, 77),
        key('b', 2): binding(77, 78),
      };
      History history(String package, int id) => History()
        ..package = package
        ..url = '/$id'
        ..type = ExtensionType.bangumi
        ..title = 'Season $id'
        ..episodeTitle = 'Part $id'
        ..date = DateTime(2026, 1, id)
        ..progress = id == 1 ? '30' : '60'
        ..totalProgress = '60';
      final groups = HistoryEntry.group([history('a', 1), history('b', 2)]);
      expect(groups, hasLength(2));
      final saved = HistoryEntry.select(
        groups,
        query: 'Part 1',
        filter: HistoryFilter.pending,
      );
      expect(saved.single.history.url, '/1');
      expect(saved.single.sources, hasLength(1));
    },
  );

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
            'release': 7,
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
      await settings.put(
        UnifiedCatalogStore.preferencesKey,
        <String, Object?>{},
      );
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
