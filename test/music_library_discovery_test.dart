import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/data/providers/music_catalog.dart';
import 'package:jiruhub/data/services/music_library.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/music_library_page.dart';
import 'music_controller_test.dart' show ControlledMusicPlayer;

class _Box extends Fake implements Box<dynamic> {
  final store = <dynamic, dynamic>{
    SettingKey.language: 'es',
    SettingKey.animeThemesEnabled: true,
  };
  final changes = StreamController<BoxEvent>.broadcast(sync: true);
  @override
  bool get isOpen => true;
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      store[key] ?? defaultValue;
  @override
  Future<void> put(dynamic key, dynamic val) async {
    store[key] = val;
    changes.add(BoxEvent(key, val, false));
  }

  @override
  Stream<BoxEvent> watch({dynamic key}) => changes.stream;
}

class _Catalog extends MusicCatalog {
  final queries = <MusicQuery>[];
  final tracks = List.generate(
    14,
    (i) => AnimeTheme(
      id: '${i + 1}',
      entryId: i + 1,
      slug: i.isEven ? 'OP1' : 'ED1',
      type: i.isEven ? 'OP' : 'ED',
      title: 'Canción ${i + 1}',
      aniListId: 45 + i,
      animeYear: 2026,
      season: 'FALL',
      animeTitle: 'Horizonte ${i + 1}',
      artists: const ['Viento'],
      episodes: i == 0 ? '7' : '1–12',
      songId: 100 + i,
      artistLinks: const [
        MusicEntity(MusicEntityType.artist, 'viento', 'Viento'),
      ],
      series: const [MusicEntity(MusicEntityType.series, 'mar', 'El mar')],
      studios: const [
        MusicEntity(MusicEntityType.studio, 'light', 'Studio Light'),
      ],
      pageUrl: 'https://animethemes.moe/anime/show$i/OP1',
      audioUrl: 'https://a.animethemes.moe/track$i.ogg',
    ),
  );
  @override
  Future<MusicPage> fetch(
    MusicQuery query, {
    required CancelToken cancel,
    int page = 1,
    String? cursor,
    bool refresh = false,
  }) async {
    queries.add(query);
    if (query.view == MusicView.artists)
      return MusicPage(links: tracks.first.artistLinks);
    return MusicPage(tracks: tracks);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eri-music-ui-');
    Hive.init(temp.path);
    await Hive.openLazyBox<dynamic>('anime_themes_v1');
  });
  tearDownAll(() async {
    await Hive.close();
    await temp.delete(recursive: true);
  });
  testWidgets(
    'catalog, track links, playback, favorites, playlist and consent revocation',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final box = _Box();
      JiruHubStorage.settings = box;
      final catalog = _Catalog();
      final backends = <ControlledMusicPlayer>[];
      final player = MusicController(
        preferVideo: true,
        allowYouTube: false,
        createPlayer: () {
          final result = ControlledMusicPlayer();
          backends.add(result);
          return result;
        },
      );
      const channel = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      Get.put(PaletteController());
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        messenger.setMockMethodCallHandler(channel, null);
        Get.reset();
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1640, 1024);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavigatorKey,
          theme: ThemeData.dark(useMaterial3: true),
          localizationsDelegates: [I18nUtils.flutterI18nDelegate],
          home: Scaffold(
            body: MusicLibraryPage(catalog: catalog, player: player),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(catalog.queries.first.view, MusicView.season);
      expect(backends, isEmpty);
      expect(find.text('Canciones relacionadas'), findsOneWidget);
      expect(find.byKey(const ValueKey('music-autoplay')), findsOneWidget);
      final info = find.byKey(const ValueKey('music-track-details'));
      expect(info, findsNothing);
      final stage = find.byKey(const ValueKey('music-library-stage'));
      final stageBefore = tester.getRect(stage);
      expect(stageBefore.width, greaterThan(1100));
      expect(
        tester
            .getRect(find.byKey(const ValueKey('music-library-toggle')))
            .bottom,
        lessThan(1024),
      );
      final explore = tester.getRect(
        find.byKey(const ValueKey('music-tab-explore')),
      );
      final gallery = tester.getRect(
        find.byKey(const ValueKey('music-tab-galleries')),
      );
      expect(gallery.left - explore.right, greaterThanOrEqualTo(8));
      await tester.tap(find.byKey(const ValueKey('music-panel-1')));
      await tester.pumpAndSettle();
      expect(info, findsOneWidget);
      expect(tester.getRect(stage), stageBefore);
      expect(tester.getRect(info).left, greaterThan(stageBefore.right));
      expect(find.text('Ficha del anime'), findsOneWidget);
      expect(find.text('Ver episodio 7'), findsOneWidget);
      for (final (label, type, id) in [
        ('Viento', MusicView.artist, 'viento'),
        ('Studio Light', MusicView.studio, 'light'),
        ('El mar', MusicView.series, 'mar'),
        ('Horizonte 1', MusicView.anime, 'show0'),
      ]) {
        final control = find.descendant(of: info, matching: find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(catalog.queries.last.view, type);
        expect(catalog.queries.last.value, id);
        await tester.tap(find.byKey(const ValueKey('music-tab-explore')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('music-panel-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('music-autoplay')));
      await tester.pumpAndSettle();
      expect(player.autoAdvance, isTrue);
      expect(box.store[SettingKey.musicAutoplay], isTrue);
      await tester.tap(find.byKey(const ValueKey('music-stage-play')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(backends, hasLength(1));
      expect(player.current?.id, '1');
      await tester.tap(find.byKey(const ValueKey('music-favorite-current')));
      await tester.pump();
      expect(MusicLibrary.shared.contains(catalog.tracks.first), isTrue);
      await tester.tap(find.byKey(const ValueKey('music-favorite-current')));
      await tester.pump();
      expect(MusicLibrary.shared.contains(catalog.tracks.first), isFalse);
      expect(player.current?.id, '1');
      expect(player.playing, isTrue);
      backends.single.completedEvents.add(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(player.current?.id, '2');
      expect(backends, hasLength(2));
      await player.pause();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('music-panel-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('music-anime-detail')), findsOneWidget);
      expect(find.byKey(const ValueKey('music-anime-episode')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('music-panel-0')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('music-search')), 'Luz');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(catalog.queries.last.value, 'Luz');
      expect(find.text('Resultados para «Luz»'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('music-tab-playlists')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('music-list-create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('music-list-name')),
        'Viaje',
      );
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      expect(find.text('Viaje'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('music-tab-explore')));
      await tester.pumpAndSettle();
      for (final size in [
        const Size(1280, 780),
        const Size(920, 700),
        const Size(620, 800),
        const Size(390, 800),
        const Size(320, 660),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await box.put(SettingKey.animeThemesEnabled, false);
      await tester.pumpAndSettle();
      expect(player.enabled, isFalse);
      expect(player.current, isNull);
      expect(find.byKey(const ValueKey('music-stage-play')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await box.changes.close();
    },
  );
}
