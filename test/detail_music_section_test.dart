import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/views/widgets/detail/detail_music_section.dart';

import 'music_controller_test.dart' show ControlledMusicPlayer;

const theme = AnimeTheme(
  id: 'opening',
  aniListId: 100,
  slug: 'OP1',
  title: 'A & B / C',
  artists: ['Artist + Friend'],
  audioUrl: 'https://a.animethemes.moe/Example-OP1.ogg',
  pageUrl: 'https://animethemes.moe/anime/example/OP1',
  episodes: '1–12',
);

Widget fixture({
  required MusicController controller,
  List<AnimeTheme> themes = const [theme],
  bool enabled = true,
  bool loading = false,
  bool error = false,
  bool identityAvailable = true,
  VoidCallback? onEnable,
  VoidCallback? onDefer,
  VoidCallback? onRetry,
  Future<bool> Function(Uri)? onOpen,
  double textScale = 1,
  bool lightHost = false,
}) => MaterialApp(
  theme: lightHost ? ThemeData.light() : ThemeData.dark(),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: SingleChildScrollView(
        child: DetailMusicSection(
          controller: controller,
          themes: themes,
          enabled: enabled,
          loading: loading,
          error: error,
          identityAvailable: identityAvailable,
          onEnable: onEnable,
          onDefer: onDefer,
          onRetry: onRetry,
          onOpenExternal: onOpen,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'consent is explicit and loading the section never allocates audio',
    (tester) async {
      final isolation = PlaybackIsolation();
      var created = 0;
      final music = MusicController(
        isolation: isolation,
        createPlayer: () {
          created++;
          return ControlledMusicPlayer();
        },
      );
      var enabled = 0;
      var deferred = 0;
      await tester.pumpWidget(
        fixture(
          controller: music,
          enabled: false,
          lightHost: true,
          onEnable: () => enabled++,
          onDefer: () => deferred++,
        ),
      );
      expect(find.text('detail.music-consent-title'), findsOneWidget);
      final consentContext = tester.element(
        find.text('detail.music-consent-title'),
      );
      expect(Theme.of(consentContext).brightness, Brightness.dark);
      expect(DefaultTextStyle.of(consentContext).style.color, Colors.white);
      expect(find.text(theme.title), findsNothing);
      expect(created, 0);
      await tester.tap(find.byKey(const ValueKey('music-enable')));
      expect(enabled, 1);
      expect(created, 0);
      await tester.tap(find.text('detail.music-later'));
      expect(deferred, 1);
      await tester.pumpWidget(const SizedBox());
      music.dispose();
      await tester.pump();
      isolation.dispose();
    },
  );

  testWidgets(
    'unknown anime identity and service failure are not empty catalogs',
    (tester) async {
      final isolation = PlaybackIsolation();
      final music = MusicController(isolation: isolation);
      await tester.pumpWidget(
        fixture(controller: music, themes: [], identityAvailable: false),
      );
      expect(find.text('detail.music-no-identity'), findsOneWidget);
      expect(find.text('detail.music-empty'), findsNothing);
      var retried = 0;
      await tester.pumpWidget(
        fixture(
          controller: music,
          themes: [],
          error: true,
          onRetry: () => retried++,
        ),
      );
      expect(find.text('detail.music-unavailable'), findsOneWidget);
      expect(find.text('detail.music-empty'), findsNothing);
      await tester.tap(find.text('detail.music-retry'));
      expect(retried, 1);
      await tester.pumpWidget(const SizedBox());
      music.dispose();
      await tester.pump();
      isolation.dispose();
    },
  );

  testWidgets('missing audio offers browser links without a play button', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const noAudio = AnimeTheme(
      id: 'ending',
      aniListId: 100,
      slug: 'ED1',
      title: 'A & B / C',
      artists: ['Artist + Friend'],
      pageUrl: 'https://animethemes.moe/anime/example/ED1',
    );
    final isolation = PlaybackIsolation();
    var created = 0;
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      createPlayer: () {
        created++;
        return ControlledMusicPlayer();
      },
    )..setQueue([noAudio]);
    final opened = <Uri>[];
    await tester.pumpWidget(
      fixture(
        controller: music,
        themes: [noAudio],
        textScale: 1.5,
        onOpen: (uri) async {
          opened.add(uri);
          return true;
        },
      ),
    );
    expect(find.byKey(ValueKey('music-play-${noAudio.key}')), findsNothing);
    expect(find.text('detail.music-no-audio'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('music-youtube-${noAudio.key}')));
    await tester.pump();
    expect(opened.last.host, 'www.youtube.com');
    expect(
      opened.last.queryParameters['search_query'],
      'A & B / C Artist + Friend',
    );
    await tester.ensureVisible(
      find.byKey(ValueKey('music-spotify-${noAudio.key}')),
    );
    await tester.tap(find.byKey(ValueKey('music-spotify-${noAudio.key}')));
    await tester.pump();
    expect(opened.last.host, 'open.spotify.com');
    expect(opened.last.pathSegments, ['search', 'A & B / C Artist + Friend']);
    await tester.ensureVisible(
      find.byKey(ValueKey('music-video-${noAudio.key}')),
    );
    await tester.tap(find.byKey(ValueKey('music-video-${noAudio.key}')));
    await tester.pump();
    expect(opened.last.toString(), noAudio.pageUrl);
    expect(created, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    music.dispose();
    await tester.pump();
    isolation.dispose();
  });

  testWidgets('tab removal preserves audio while page disposal releases it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final isolation = PlaybackIsolation();
    final player = ControlledMusicPlayer();
    var created = 0;
    final music = MusicController(
      enabled: true,
      isolation: isolation,
      createPlayer: () {
        created++;
        return player;
      },
    )..setQueue([theme]);
    await tester.pumpWidget(
      fixture(controller: music, textScale: 1.5, lightHost: true),
    );
    final titleContext = tester.element(find.text(theme.title));
    expect(Theme.of(titleContext).colorScheme.onSurface, Colors.white);
    expect(DefaultTextStyle.of(titleContext).style.color, Colors.white);
    expect(IconTheme.of(titleContext).color, const Color(0xFFBBC6CF));
    expect(created, 0);
    await tester.tap(find.byKey(ValueKey('music-play-${theme.key}')));
    await tester.pumpAndSettle();
    expect(music.playing, isTrue);
    player.durationEvents.add(const Duration(seconds: 90));
    player.positionEvents.add(const Duration(seconds: 30));
    await tester.pump();
    expect(find.text('0:30'), findsOneWidget);
    expect(find.text('1:30'), findsOneWidget);
    final controlsContext = tester.element(find.text('0:30'));
    expect(DefaultTextStyle.of(controlsContext).style.color, Colors.white);
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('music-progress')),
    );
    expect(slider.value, 30000);
    expect(slider.max, 90000);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('Episodes'))),
    );
    await tester.pump();
    expect(music.playing, isTrue);
    expect(player.calls, isNot(contains('stop')));
    await tester.pumpWidget(fixture(controller: music, textScale: 1.5));
    expect(created, 1);
    expect(find.byKey(const ValueKey('music-controls')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('music-toggle')));
    await tester.pumpAndSettle();
    expect(music.state, MusicPlaybackState.paused);
    await tester.pumpWidget(const SizedBox());
    music.dispose();
    await tester.pumpAndSettle();
    expect(player.calls, containsAllInOrder(['stop', 'dispose']));
    expect(isolation.previewReserved, isFalse);
    isolation.dispose();
  });
}
