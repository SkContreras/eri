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
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/views/widgets/discover_thumbnail.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/music_library_page.dart';
import 'package:jiruhub/views/widgets/music/music_workspace.dart';
import 'package:jiruhub/views/widgets/detail/music_artwork_thumbnail.dart';
import 'package:jiruhub/views/widgets/shell/retained_tabs.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/music_playback.dart'
    show MusicVideoOutput, MusicVideoSurface;
import 'music_controller_test.dart' show ControlledMusicPlayer;

class _Box extends Fake implements Box<dynamic> {
  final store = <dynamic, dynamic>{};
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

class _VideoBackend extends ControlledMusicPlayer
    implements MusicVideoOutput, MusicVideoSurface {
  @override
  Widget get surface =>
      const ColoredBox(key: ValueKey('test-video'), color: Colors.blue);
  @override
  Future<void> setVideoEnabled(bool value) async {
    calls.add('video:$value');
  }

  @override
  Future<void> setMuted(bool muted) async {}
  @override
  void cancelLoad() {}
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
      artworkUrl: i == 0 ? 'https://animethemes.moe/cover/mock.jpg' : null,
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
    if (query.view == MusicView.track) {
      return MusicPage(
        tracks: tracks.where((t) => t.id == query.value).toList(),
      );
    }
    if (query.view == MusicView.artists) {
      return MusicPage(links: tracks.first.artistLinks);
    }
    return MusicPage(tracks: tracks);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  final box = _Box();
  setUp(() {
    box.store
      ..clear()
      ..addAll({
        SettingKey.language: 'es',
        SettingKey.animeThemesEnabled: true,
      });
  });
  setUpAll(() async {
    JiruHubStorage.settings = box;
    temp = await Directory.systemTemp.createTemp('eri-music-ui-');
    Hive.init(temp.path);
    await Hive.openLazyBox<dynamic>('anime_themes_v1');
  });
  tearDownAll(() async {
    await box.changes.close();
    await Hive.close();
    await temp.delete(recursive: true);
  });
  testWidgets(
    'catalog, track links, playback, favorites, playlist and consent revocation',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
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
      Future<void> library([String? sharedTrack, int? request]) =>
          tester.pumpWidget(
            MaterialApp(
              navigatorKey: rootNavigatorKey,
              theme: ThemeData.dark(useMaterial3: true),
              localizationsDelegates: [I18nUtils.flutterI18nDelegate],
              home: Scaffold(
                body: MusicLibraryPage(
                  catalog: catalog,
                  player: player,
                  sharedTrack: sharedTrack,
                  sharedRequest: request,
                ),
              ),
            ),
          );
      // Warm the queue's 62 px portrait cover, so we can check the decoded
      // image itself instead of the placeholder when opening the menu.
      final provider = DiscoverThumbnail.provider(
        catalog.tracks.first.artworkUrl!,
        null,
        const Size(62, 62 * 1.55),
        1,
      );
      final imageKey = await provider.obtainKey(ImageConfiguration.empty);
      final frame = await tester.runAsync(
        () => createTestImage(width: 62, height: 97),
      );
      imageCache.putIfAbsent(
        imageKey,
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: frame!)),
        ),
      );
      addTearDown(() => imageCache.evict(imageKey));
      await library();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(catalog.queries.first.view, MusicView.season);
      expect(backends, isEmpty);
      expect(find.text('Canciones relacionadas'), findsOneWidget);
      expect(find.byKey(const ValueKey('music-autoplay')), findsOneWidget);
      final menu = find.byKey(const ValueKey('music-actions-entry:1'));
      final cover = find.descendant(
        of: find.byKey(const ValueKey('music-artwork-entry:1')),
        matching: find.byType(RawImage),
      );
      final decoded = tester.widget<RawImage>(cover).image;
      expect(decoded, isNotNull);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Compartir'), findsOneWidget);
      expect(ModalRoute.of(tester.element(menu))!.isCurrent, isTrue);
      expect(tester.widget<RawImage>(cover).image, same(decoded));
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.text('Compartir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copiar enlace'));
      await tester.pumpAndSettle();
      final reference = EriLink.parse(copied!)!;
      expect(reference.musicId, 1);
      expect(reference.value, 'Canción 1 · Viento');
      await tester.tap(find.byKey(const ValueKey('music-share-current')));
      await tester.pumpAndSettle();
      expect(find.text('Copiar enlace'), findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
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
      await library('8', 1);
      await tester.pumpAndSettle();
      expect(catalog.queries.last.view, MusicView.track);
      expect(catalog.queries.last.value, '8');
      expect(find.text('Canción compartida'), findsOneWidget);
      final cardMenu = find.byKey(const ValueKey('music-card-actions-entry:8'));
      expect(cardMenu.hitTestable(), findsOneWidget);
      await tester.tap(cardMenu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Compartir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copiar enlace'));
      await tester.pumpAndSettle();
      expect(EriLink.parse(copied!)?.musicId, 8);
      expect(player.playing, isFalse);
      await tester.tap(find.byTooltip('Volver'));
      await tester.pumpAndSettle();
      expect(find.text('Canción compartida'), findsNothing);
      final requests = catalog.queries.where((q) => q.view == MusicView.track);
      await library('8', 2);
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(cardMenu.hitTestable(), findsOneWidget);
      await box.put(SettingKey.animeThemesEnabled, false);
      await tester.pumpAndSettle();
      expect(player.enabled, isFalse);
      expect(player.current, isNull);
      expect(find.byKey(const ValueKey('music-stage-play')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
  testWidgets(
    'tabs hand off one decoder, audio-only and close preserve the playing queue',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final backends = <_VideoBackend>[];
      final isolation = PlaybackIsolation();
      final player = MusicController(
        preferVideo: true,
        allowYouTube: false,
        isolation: isolation,
        createSource: (source) {
          expect(source, MusicSource.video);
          final backend = _VideoBackend();
          backends.add(backend);
          return backend;
        },
      );
      final catalog = _Catalog();
      const channel = MethodChannel('window_manager');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      final shell = Get.put(PaletteController());
      final appearance = Appearance.shared;
      final saved = appearance.values.value;
      addTearDown(() {
        appearance.values.value = saved;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        messenger.setMockMethodCallHandler(channel, null);
        Get.reset();
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 820);
      final active = ValueNotifier<bool>(true);
      final tracks = [
        for (var i = 0; i < 3; i++)
          AnimeTheme(
            id: '${170 + i}',
            entryId: 500 + i,
            aniListId: 777 + i,
            slug: 'OP',
            type: 'OP',
            title: 'Canción larga $i',
            artists: const ['Artista'],
            videoUrl: 'https://v.animethemes.moe/Sample-OP$i.webm',
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavigatorKey,
          theme: ThemeData.dark(useMaterial3: true),
          localizationsDelegates: [I18nUtils.flutterI18nDelegate],
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: active,
              builder: (context, visible, _) => MusicWorkspace(
                player: player,
                libraryVisible: visible,
                openLibrary: () => active.value = true,
                child: RetainedTabs(
                  index: visible ? 8 : 0,
                  retain: const {0, 8},
                  child: visible
                      ? MusicLibraryPage(catalog: catalog)
                      : const Text('Inicio'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The visualization keeps ticking as long as music is playing.
      Future<void> settleFrames() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 100));
      }

      player.setQueue(tracks);
      await settleFrames();
      final filter = find.byKey(const ValueKey('music-queue-search'));
      await tester.enterText(filter, 'LARGA 1');
      await settleFrames();
      expect(find.byKey(const ValueKey('music-queue-entry:500')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('music-queue-entry:501')));
      await settleFrames();
      expect(player.currentIndex, 1);
      expect(player.queue, orderedEquals(tracks));
      await tester.enterText(filter, '');
      await settleFrames();
      expect(
        find.byKey(const ValueKey('music-queue-entry:500')),
        findsOneWidget,
      );
      final backend = backends.single;
      backend.durationEvents.add(const Duration(seconds: 90));
      await settleFrames();
      backend.positionEvents.add(const Duration(seconds: 38));
      await settleFrames();
      final progress = find.byKey(const ValueKey('music-library-progress'));
      expect(tester.widget<Slider>(progress).value, 38000);
      final surface = find.byKey(
        const ValueKey('test-video'),
        skipOffstage: false,
      );
      expect(surface, findsOneWidget);
      final mini = find.byKey(const ValueKey('music-mini'));
      expect(mini, findsNothing);
      Future<void> tap(String name) async {
        await tester.tap(find.byKey(ValueKey('music-mini-$name')));
        await settleFrames();
      }

      await tester.tap(find.byKey(const ValueKey('music-actions-entry:501')));
      await settleFrames();
      expect(find.text('Información del tema'), findsOneWidget);
      active.value = false;
      await settleFrames();
      expect(
        find.text('Información del tema', skipOffstage: false),
        findsNothing,
      );
      expect(mini, findsOneWidget);
      expect(find.byKey(const ValueKey('music-mini-share')), findsOneWidget);
      expect(surface, findsOneWidget);
      expect(player.playing, isTrue);
      expect(player.currentIndex, 1);
      expect(player.position.inSeconds, 38);
      final miniProgress = find.descendant(
        of: mini,
        matching: find.byType(LinearProgressIndicator),
      );
      backend.positionEvents.add(const Duration(seconds: 45));
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(miniProgress).value, 0.5);
      backend.positionEvents.add(const Duration(seconds: 38));
      await tester.pump();
      final start = tester.getTopLeft(mini);
      await tester.drag(mini, const Offset(-120, -50));
      await settleFrames();
      expect(tester.getTopLeft(mini).dx, lessThan(start.dx));
      await tap('play');
      expect(player.playing, isFalse);
      await tap('play');
      expect(player.playing, isTrue);
      await tap('mode');
      expect(box.store[SettingKey.musicFloating], 'audio');
      expect(backend.calls.last, 'video:false');
      expect(surface, findsNothing);
      final artwork = find.descendant(
        of: mini,
        matching: find.byType(MusicArtworkThumbnail),
      );
      expect(tester.widget<MusicArtworkThumbnail>(artwork).theme, tracks[1]);
      expect(
        tester.widget<MusicArtworkThumbnail>(artwork).cachedFramesOnly,
        isTrue,
      );
      expect(
        find.descendant(of: mini, matching: find.byType(BackdropFilter)),
        findsOneWidget,
      );
      await tap('repeat');
      expect(player.repeat, isTrue);
      await tap('repeat');
      await tap('mute');
      expect(player.muted, isTrue);
      await tap('mute');
      expect(player.muted, isFalse);
      await box.put(SettingKey.homePerformanceProfile, 'economy');
      await settleFrames();
      expect(
        find.descendant(of: mini, matching: find.byType(BackdropFilter)),
        findsNothing,
      );
      expect(artwork, findsOneWidget);
      await box.put(SettingKey.homePerformanceProfile, 'balanced');
      await settleFrames();
      expect(player.position.inSeconds, 38);
      expect(backends, hasLength(1));
      await tap('open');
      expect(surface, findsOneWidget);
      expect(mini, findsNothing);
      expect(backend.calls.last, 'video:true');
      expect(player.position.inSeconds, 38);
      expect(backend.calls.where((c) => c.startsWith('open:')), hasLength(1));
      // A retained music tab must not keep tinting the other tabs when
      // the user clears a custom color with the mini player still running.
      expect(shell.chrome, isNot(same(shell.current)));
      appearance.values.value = {...Appearance.defaults, 'accent': '#AD1122'};
      active.value = false;
      await settleFrames();
      final banner = SameeriPalette.fromArtwork(Colors.blue, Colors.cyan);
      shell.palette.value = banner;
      expect(shell.chrome.accent, isNot(banner.accent));
      appearance.values.value = {...Appearance.defaults};
      await settleFrames();
      expect(shell.chrome, same(banner));
      await tap('next');
      expect(player.currentIndex, 2);
      expect(shell.chrome, same(banner));
      expect(tester.widget<MusicArtworkThumbnail>(artwork).theme, tracks[2]);
      expect(backends.last.calls, contains('video:false'));
      await tap('previous');
      expect(player.currentIndex, 1);
      await tap('mode');
      expect(box.store[SettingKey.musicFloating], 'video');
      expect(surface, findsOneWidget);
      expect(artwork, findsNothing);
      await tap('close');
      expect(mini, findsNothing);
      expect(player.queue, orderedEquals(tracks));
      expect(player.currentIndex, 1);
      expect(backends.last.calls, contains('dispose'));
      expect(isolation.previewReserved, isFalse);
      active.value = true;
      await settleFrames();
      await player.play(1);
      await box.put(SettingKey.musicFloating, 'pause');
      active.value = false;
      await settleFrames();
      expect(player.playing, isFalse);
      expect(mini, findsNothing);
      expect(player.currentIndex, 1);
      await box.put(SettingKey.musicFloating, 'audio');
      await settleFrames();
      expect(mini, findsOneWidget);
      await tap('play');
      final episode = isolation.reserveEpisode();
      await episode.ready;
      await settleFrames();
      expect(mini, findsNothing);
      expect(player.state, MusicPlaybackState.idle);
      expect(player.queue, orderedEquals(tracks));
      episode.release();
      await box.put(SettingKey.animeThemesEnabled, false);
      await settleFrames();
      expect(player.enabled, isFalse);
      expect(player.queue, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      active.dispose();
      isolation.dispose();
    },
  );
}
