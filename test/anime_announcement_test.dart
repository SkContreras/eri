import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/anime_announcement.dart';
import 'package:jiruhub/data/services/announcement_list.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/anime_catalog_rail.dart';
import 'package:jiruhub/views/widgets/home/announced_anime_dialog.dart';
import 'package:jiruhub/views/widgets/home/announcement_list_button.dart';
import 'package:jiruhub/views/widgets/home/home_catalog_details.dart';
import 'package:jiruhub/views/widgets/home/home_media_poster.dart';

const item = Featured(
  title: 'A title',
  overview: 'A new season.',
  meta: ['2028'],
  backdrop: '',
  reason: '',
  match: null,
  anilistId: 27,
  artworkFormat: 'TV',
);

const media = <String, dynamic>{
  'id': 27,
  'isAdult': false,
  'status': 'NOT_YET_RELEASED',
  'format': 'TV',
  'title': {'romaji': 'Tsuki', 'english': 'A title'},
  'startDate': {'year': 2028},
  'source': 'LIGHT_NOVEL',
  'season': 'SPRING',
  'description': 'The second season of <i>Tsuki</i>.',
  'studios': {
    'nodes': [
      {'name': 'Producer', 'isAnimationStudio': false},
      {'name': 'Animation studio', 'isAnimationStudio': true},
    ],
  },
  'staff': {
    'edges': [
      {
        'role': 'Director',
        'node': {
          'name': {'full': 'Director name'},
        },
      },
      {
        'role': 'Episode Director',
        'node': {
          'name': {'full': 'Other director'},
        },
      },
      {
        'role': 'Original Story',
        'node': {
          'name': {'full': 'Story name'},
        },
      },
    ],
  },
  'characters': {
    'edges': [
      {
        'node': {
          'name': {'full': 'Main character'},
        },
        'voiceActors': [
          {
            'name': {'full': 'Actor name'},
          },
        ],
      },
      {
        'node': {
          'name': {'full': 'Another character'},
        },
      },
      {'node': null},
      null,
    ],
  },
  'genres': ['Comedy', 'Romance', 'Comedy'],
  'popularity': 920,
  'trailer': {'id': 'abc123xYz-0', 'site': 'youtube'},
};
final timed = <String, dynamic>{
  ...media,
  'startDate': {'year': 2028, 'month': 5, 'day': 21},
  'episodes': 12,
};

class MemorySettings extends Fake implements Box<dynamic> {
  final kv = <dynamic, dynamic>{};
  final changes = StreamController<BoxEvent>.broadcast();
  @override
  bool get isOpen => true;
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) => kv[key] ?? defaultValue;
  @override
  Future<void> put(dynamic key, dynamic value) async {
    kv[key] = value;
    changes.add(BoxEvent(key, value, false));
  }

  @override
  Stream<BoxEvent> watch({dynamic key}) => changes.stream.where((e) => key == null || key == e.key);
}

void main() {
  final box = MemorySettings();
  final store = AnnouncementList(box);
  setUpAll(() => JiruHubStorage.settings = box);
  tearDownAll(() => box.changes.close());
  setUp(() {
    box.kv
      ..clear()
      ..addAll({
        SettingKey.language: 'es',
        SettingKey.homeOnlineDiscovery: true,
        'sameeri.discovery.v3.rec.anime.id.announcement.v1.27': {
          'at': DateTime.now().millisecondsSinceEpoch,
          'data': media,
        },
      });
  });

  test('presentation handles multilingual and partial AniList results without a guessed date', () {
    final card = AnimeAnnouncement(item, media, spanish: true);
    expect(card.title, 'Tsuki');
    expect(card.alternateTitle, 'A title');
    expect(card.studio, 'Animation studio');
    expect(card.genres, ['Comedia', 'Romance']);
    expect(card.production['Dirección'], 'Director name');
    expect(card.production['Obra original'], 'Story name · Novela ligera');
    expect(card.production['Episodios'], 'Por confirmar');
    expect(card.season, 'Primavera 2028');
    expect(card.cast.map((e) => e.actor), ['Actor name', null]);
    expect(card.synopsis, 'Segunda temporada de Tsuki.');
    expect(card.trailer?.reference, 'abc123xYz-0');
    expect(card.preview, isNull);
    expect(announcementDate(media), isNull);
    expect(announcementDateLabel(media, true), isNull);
    expect(announcementDateLabel(timed, true), '21 may 2028');
    expect(announcementDateLabel(timed, false), 'May 21, 2028');
    expect(
      announcementDate({
        'startDate': {'year': 2027, 'month': 2, 'day': 29},
      }),
      isNull,
    );
    expect(
      announcementDateLabel({
        'startDate': {'year': 2028, 'month': 5},
      }, true),
      'may 2028',
    );
    final sparse = AnimeAnnouncement(
      item,
      {
        'title': {'romaji': 'A title'},
        'description': 'Hola<br>mundo',
        'bannerImage': 'file:///local',
        'trailer': {'site': 'youtube', 'id': 'x'},
        'studios': false,
        'characters': {
          'edges': [false],
        },
        'staff': {'edges': <dynamic>[]},
        'genres': 'none',
      },
      spanish: true,
      youtubeImages: true,
    );
    expect(sparse.alternateTitle, isNull);
    expect(sparse.synopsis, 'Hola\nmundo');
    expect(sparse.cast, isEmpty);
    expect(sparse.banner, isNull);
    expect(sparse.preview, isNull);
  });

  test('exact ID and privacy gates apply to cached responses too', () async {
    expect((await AnimeDiscovery.announcement(27))?['id'], 27);
    for (final data in [
      {...media, 'id': 28},
      {...media, 'isAdult': true},
    ]) {
      box.kv['sameeri.discovery.v3.rec.anime.id.announcement.v1.27'] = {
        'at': DateTime.now().millisecondsSinceEpoch,
        'data': data,
      };
      expect(await AnimeDiscovery.announcement(27), isNull);
    }
    box.kv[SettingKey.homeOnlineDiscovery] = false;
    expect(await AnimeDiscovery.announcement(27), isNull);
    expect(await AnimeDiscovery.announcementUpdates([27]), isEmpty);
  });

  test('a real profile can reopen its saved titles without the catalog or login', () async {
    final temp = await Directory.systemTemp.createTemp('eri-announce-');
    addTearDown(() async {
      await Hive.close();
      await temp.delete(recursive: true);
    });
    final first = await Hive.openBox<dynamic>('announced', path: temp.path);
    await AnnouncementList(first).update(media, saved: true);
    await first.close();
    final second = await Hive.openBox<dynamic>('announced', path: temp.path);
    final stored = AnnouncementList(second);
    expect(stored.entries[27]?['title'], media['title']);
    expect(stored.entries[27]?['staff'], isNull);
    await stored.update(media, saved: false);
    expect(stored.entries, isEmpty);
  });

  test('only opted-in reminders notify, refresh missing IDs and stop on release', () async {
    await store.update(media, saved: true);
    Future<List<Map<dynamic, dynamic>>> unexpected(List<int> ids) async =>
        fail('Unexpected lookup $ids');
    await store.check([], lookup: unexpected);
    await store.update(media, reminder: true);
    await store.check([timed], lookup: unexpected);
    expect(store.entries[27]?['notice'], 'date');
    await store.update(store.entries[27]!, read: true);
    await store.check([timed], lookup: unexpected);
    expect(store.entries[27]?['notice'], isNull);
    await store.check(
      [],
      lookup: (ids) async {
        expect(ids, [27]);
        return [
          {...timed, 'status': 'RELEASING'},
        ];
      },
    );
    expect(store.entries[27]?['notice'], 'status');
    await store.check([], lookup: unexpected);
    await store.update(store.entries[27]!, reminder: false);
    expect(store.entries[27]?['saved'], isTrue);
    expect(store.entries[27]?['notice'], isNull);
  });

  test('revocation and a bell disabled mid-request do not produce a stale alert', () async {
    await store.update(media, reminder: true);
    box.kv[SettingKey.homeOnlineDiscovery] = false;
    await store.check([], lookup: (_) async => fail('Network disabled'));
    box.kv[SettingKey.homeOnlineDiscovery] = true;
    await store.check(
      [],
      lookup: (_) async {
        await store.update(media, reminder: false);
        return [timed];
      },
    );
    expect(store.entries, isEmpty);
  });

  testWidgets('a single click opens the announcement, saves and reopens it from the rail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1512, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final catalog = (
      recent: <Map<dynamic, dynamic>>[],
      trending: <Map<dynamic, dynamic>>[],
      announced: <Map<dynamic, dynamic>>[media],
      stale: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              void open(Map<dynamic, dynamic> row) => showDialog<void>(
                context: context,
                builder: (_) => HomeCatalogDetails(item: item, announcement: row),
              );
              return AnimeCatalogRail(
                title: 'Animes anunciados',
                subtitle: 'Próximos estrenos',
                headerAction: AnnouncementListButton(
                  catalog: catalog,
                  loading: false,
                  onOpen: open,
                ),
                items: const [item],
                onOpen: (_) => open(media),
              );
            },
          ),
        ),
      ),
    );
    await tester.tapAt(tester.getCenter(find.byType(HomeMediaPoster)));
    await tester.pumpAndSettle();
    expect(find.byType(AnnouncedAnimeDialog), findsOneWidget);
    for (final text in [
      'ANUNCIADO',
      'Fecha por confirmar',
      'Tsuki',
      'Segunda temporada de Tsuki.',
      'Información de producción',
      'Main character',
      'Actor name',
      'Compartir',
      'Ver tráiler / PV',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('Buscar fuentes'), findsNothing);
    await tester.tap(find.text('Añadir a mi lista'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notificar estreno'));
    await tester.pumpAndSettle();
    expect(store.entries[27]?['reminder'], isTrue);
    await tester.tap(find.byKey(const ValueKey('close-announcement')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mi lista (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Mi lista y avisos'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(ListTile), matching: find.text('A title')));
    await tester.pumpAndSettle();
    expect(find.text('En mi lista'), findsOneWidget);
    expect(find.text('Aviso activado'), findsOneWidget);
  });

  testWidgets('close while pending cannot change the following route', (tester) async {
    final delayed = Completer<Map<dynamic, dynamic>?>();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              child: const Text('Open'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AnnouncedAnimeDialog(
                  item: item,
                  seed: media,
                  load: (id, {refresh = false}) => delayed.future,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Tsuki'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('close-announcement')));
    await tester.pumpAndSettle();
    delayed.complete(timed);
    await tester.pump();
    expect(find.byType(AnnouncedAnimeDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed detail load retains the card and supports a retry', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AnnouncedAnimeDialog(
          item: item,
          seed: media,
          load: (id, {refresh = false}) async => refresh ? timed : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Tsuki'), findsOneWidget);
    await tester.ensureVisible(find.text('Reintentar'));
    await tester.tap(find.text('Reintentar'));
    await tester.pumpAndSettle();
    expect(find.text('21 may 2028'), findsOneWidget);
    expect(find.text('Reintentar'), findsNothing);
  });

  testWidgets('window size, long titles, text scaling and missing fields', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final size in const [
      Size(1920, 1080),
      Size(1366, 768),
      Size(748, 500),
      Size(390, 844),
      Size(320, 440),
    ]) {
      tester.view.physicalSize = size;
      for (final scale in [1.0, 1.6]) {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
              child: AnnouncedAnimeDialog(
                item: item,
                seed: media,
                load: (id, {refresh = false}) async => {
                  ...timed,
                  'title': {'romaji': 'Long anime title ' * 14},
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size, $scale');
        final close = find.byKey(const ValueKey('close-announcement'));
        final top = tester.getTopLeft(close);
        await tester.ensureVisible(find.text('Reparto principal'));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(close), top);
        expect(close.hitTestable(), findsOneWidget);
      }
    }
  });
}
