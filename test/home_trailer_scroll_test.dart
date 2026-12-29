import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart';
import 'package:jiruhub/views/widgets/music/music_workspace.dart';

import 'music_controller_test.dart' show ControlledMusicPlayer, song;
import 'preview_player_contract_test.dart' show FakeHost;

class _Settings extends Fake implements Box<dynamic> {
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      const {
        SettingKey.homeMetadata,
        SettingKey.homeOnlineDiscovery,
        SettingKey.animeThemesEnabled,
      }.contains(key)
      ? true
      : defaultValue;

  @override
  bool get isOpen => true;
  final changes = StreamController<BoxEvent>.broadcast(sync: true);
  @override
  Stream<BoxEvent> watch({dynamic key}) => changes.stream;
}

class _Host extends FakeHost implements VisibilityAwareYouTubeHost {
  @override
  Future<void> setVisible(bool visible) async => calls.add('visible:$visible');
}

const _item = Featured(
  title: 'Takagi-san',
  overview: '',
  backdrop: '',
  meta: ['2018'],
  reason: '',
  match: null,
  youtubeId: 'g4VJra3sLMg',
);

Future<void> _mount(WidgetTester tester, Widget child) async {
  Get.put(PaletteController());
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 820);
  const channel = MethodChannel('window_manager');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    channel,
    (call) async => call.method != 'isMinimized',
  );
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    messenger.setMockMethodCallHandler(channel, null);
    Get.reset();
  });
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

void main() {
  setUpAll(() {
    JiruHubStorage.settings = _Settings();
  });
  testWidgets(
    '90 seconds offscreen preserve the same player and remaining 14 seconds',
    (tester) async {
      final gate = PlaybackIsolation();
      final host = _Host();
      final media = FeaturedMediaController(
        isolation: gate,
        createSession: (_, __) => PreviewSession(
          YouTubePreviewPlayer(host),
          surface: const SizedBox.expand(),
        ),
      );
      final scroll = ScrollController();
      final transitions = <bool>[];
      await _mount(
        tester,
        SingleChildScrollView(
          controller: scroll,
          child: Column(
            children: [
              FeaturedHero(
                item: _item,
                mediaController: media,
                autoplay: true,
                youtubeAllowed: true,
                onScrollPauseChanged: transitions.add,
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      );
      // Exercise real layout even on CI builds without the desktop embed define.
      if (!embeddedYouTubeAvailable) {
        media.select(TrailerAsset.youtube(_item.youtubeId), enabled: true);
      }
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await tester.pump();
      expect(media.playing, isTrue);
      final viewport = find.byKey(const ValueKey('youtube-player-viewport'));
      final element = tester.element(viewport);
      final bottom = tester.getBottomLeft(viewport).dy;
      Future<void> move(double offset) async {
        scroll.jumpTo(offset);
        await tester.pump();
        await tester.pump();
      }

      await move(13);
      expect(find.textContaining('Vuelve al inicio'), findsNothing);
      await move(bottom - 10);
      expect(media.playing, isTrue);
      expect(host.calls, isNot(contains('pause')));
      await tester.pump(const Duration(seconds: 6));
      await move(bottom + 1);
      expect(media.state, FeaturedMediaState.paused);
      expect(host.calls, contains('visible:false'));
      await move(1400);
      await tester.pump(const Duration(seconds: 90));
      expect(media.state, FeaturedMediaState.paused);
      expect(gate.previewReserved, isTrue);
      expect(host.calls, isNot(contains('dispose')));
      await move(bottom - 10);
      expect(media.playing, isTrue);
      expect(tester.element(viewport), same(element));
      expect(
        host.calls,
        containsAllInOrder(['visible:false', 'visible:true', 'play']),
      );
      await move(0);
      expect(transitions, [true, false]);
      expect(host.calls.where((s) => s.startsWith('load:')), hasLength(1));
      await tester.pump(const Duration(seconds: 13));
      expect(media.playing, isTrue);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(media.state, FeaturedMediaState.finished);
      expect(gate.previewReserved, isFalse);
      await tester.pumpWidget(const SizedBox());
      media.dispose();
      scroll.dispose();
      await tester.pump();
      gate.dispose();
    },
  );

  testWidgets(
    'rapid scrolling preserves resume intent and honors manual pauses',
    (tester) async {
      final gate = PlaybackIsolation();
      final host = _Host();
      final media = FeaturedMediaController(
        isolation: gate,
        createSession: (_, __) => PreviewSession(YouTubePreviewPlayer(host)),
      );
      media.select(
        TrailerAsset.youtube(_item.youtubeId),
        enabled: true,
        immediate: true,
        fullPreview: true,
      );
      await tester.pump();
      expect(media.playing, isTrue);
      media.setScrollPaused(true);
      await tester.pump();
      // Hide again before the first resume is acknowledged.
      media.setScrollPaused(false);
      media.setScrollPaused(true);
      await tester.pump();
      expect(media.playing, isFalse);
      media.setScrollPaused(false);
      await tester.pump();
      expect(media.playing, isTrue);
      await media.togglePlayback();
      await tester.pump();
      final calls = host.calls.length;
      media.setScrollPaused(true);
      await tester.pump(const Duration(minutes: 5));
      media.setScrollPaused(false);
      await tester.pump();
      expect(media.state, FeaturedMediaState.paused);
      expect(host.calls, hasLength(calls));
      media.dispose();
      await tester.pump();
      expect(gate.previewReserved, isFalse);
      gate.dispose();
    },
  );

  testWidgets('busy decoder does not mark a valid video as missing', (
    tester,
  ) async {
    final gate = PlaybackIsolation();
    final lease = gate.tryAcquirePreview()!;
    final media = FeaturedMediaController(isolation: gate);
    media.select(
      TrailerAsset.youtube(_item.youtubeId),
      enabled: true,
      immediate: true,
    );
    await tester.pump();
    expect(media.error?.reason, PreviewFailureReason.playerBusy);
    expect(media.error?.retryAlternative, isFalse);
    expect(media.error?.countsForCircuit, isFalse);
    lease.release();
    media.dispose();
    await tester.pump();
    gate.dispose();
  });

  testWidgets(
    'Home hands off floating music only on request and restores the song position',
    (tester) async {
      final gate = PlaybackIsolation();
      final host = _Host();
      final backends = <ControlledMusicPlayer>[];
      final music = MusicController(
        enabled: true,
        isolation: gate,
        createPlayer: () {
          final backend = ControlledMusicPlayer();
          backends.add(backend);
          return backend;
        },
      )..setQueue([song('1')]);
      unawaited(music.play(0));
      await tester.pump();
      expect(music.playing, isTrue);
      final backend = backends.single;
      backend.durationEvents.add(const Duration(seconds: 90));
      backend.positionEvents.add(const Duration(seconds: 27));
      backend.disposing = Completer<void>();
      final media = FeaturedMediaController(
        isolation: gate,
        createSession: (_, __) => PreviewSession(
          YouTubePreviewPlayer(host),
          surface: const SizedBox.expand(),
        ),
      );
      await _mount(
        tester,
        MusicWorkspace(
          player: music,
          libraryVisible: false,
          openLibrary: () {},
          child: SingleChildScrollView(
            child: FeaturedHero(
              item: _item,
              mediaController: media,
              autoplay: true,
              youtubeAllowed: true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 5));
      expect(music.playing, isTrue);
      expect(media.error, isNull);
      expect(find.textContaining('No se encontró un avance'), findsNothing);
      await tester.tap(find.text('Pausar música y ver avance'));
      await tester.pump();
      expect(music.state, MusicPlaybackState.paused);
      expect(music.position, const Duration(seconds: 27));
      expect(host.calls, isEmpty);
      backend.disposing!.complete();
      await tester.pump();
      await tester.pump();
      expect(media.playing, isTrue);
      expect(host.calls, contains('load:g4VJra3sLMg'));
      unawaited(music.toggle());
      await tester.pump();
      expect(host.disposalConfirmed, isTrue);
      expect(backends.last.calls, containsAllInOrder(['seek:27', 'play']));
      expect(music.playing, isTrue);
      expect(music.position, const Duration(seconds: 27));
      await tester.pumpWidget(const SizedBox());
      media.dispose();
      await tester.pump();
      expect(gate.previewReserved, isFalse);
      gate.dispose();
    },
    skip:
        !(Platform.isLinux || Platform.isWindows) || !embeddedYouTubeAvailable,
  );
}
