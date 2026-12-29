import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/anime_themes_provider.dart';
import 'package:jiruhub/data/services/music_library.dart';
import 'package:jiruhub/controllers/music_controller.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/views/widgets/detail/detail_music_section.dart';
import 'package:jiruhub/views/widgets/detail/music_waveform.dart';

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
  AnimeThemesResult? result,
  bool identityAvailable = true,
  VoidCallback? onEnable,
  VoidCallback? onDefer,
  VoidCallback? onRetry,
  Future<bool> Function(Uri)? onOpen,
  double textScale = 1,
  bool lightHost = false,
  MusicLibrary? library,
  VoidCallback? onFavoritesChanged,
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
          result: result,
          identityAvailable: identityAvailable,
          onEnable: onEnable,
          onDefer: onDefer,
          onRetry: onRetry,
          onOpenExternal: onOpen,
          library: library,
          onFavoritesChanged: onFavoritesChanged,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('favorite button saves and removes a theme in the library', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('eri-music-widget'),
    ))!;
    final settings = (await tester.runAsync(
      () => Hive.openBox<dynamic>('music-widget', path: directory.path),
    ))!;
    addTearDown(() async {
      await settings.close();
      await directory.delete(recursive: true);
    });
    final library = (await tester.runAsync(
      () async => MusicLibrary(settings),
    ))!;
    final music = MusicController();
    addTearDown(music.dispose);
    late Completer<void> finished;
    await tester.pumpWidget(
      fixture(
        controller: music,
        library: library,
        onFavoritesChanged: () => finished.complete(),
      ),
    );

    final favorite = find.byKey(ValueKey('music-favorite-${theme.key}'));
    await tester.runAsync(() async {
      finished = Completer<void>();
      tester.widget<IconButton>(favorite).onPressed!();
      await finished.future.timeout(const Duration(seconds: 3));
    });
    await tester.pumpAndSettle();
    expect(find.byTooltip('music.remove'), findsOneWidget);
    expect(library.themes(allowNsfw: false).single.key, theme.key);

    await tester.runAsync(() async {
      finished = Completer<void>();
      tester.widget<IconButton>(favorite).onPressed!();
      await finished.future.timeout(const Duration(seconds: 3));
    });
    await tester.pumpAndSettle();
    expect(find.byTooltip('music.save'), findsOneWidget);
    expect(library.themes(allowNsfw: false), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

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
          result: const AnimeThemesResult(
            aniListId: 100,
            status: AnimeThemesStatus.unavailable,
          ),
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

  testWidgets('30 second pause counts down without sending a new request', (
    tester,
  ) async {
    final music = MusicController();
    addTearDown(music.dispose);
    var retried = 0;
    await tester.pumpWidget(
      fixture(
        controller: music,
        themes: [],
        result: AnimeThemesResult(
          aniListId: 100,
          status: AnimeThemesStatus.unavailable,
          problem: AnimeThemesProblem.rateLimited,
          retryAt: DateTime.now().add(const Duration(seconds: 30)),
        ),
        onRetry: () => retried++,
      ),
    );
    expect(find.text('detail.music-limited'), findsOneWidget);
    for (final second in [30, 29, 1]) {
      final retry = find.text('detail.music-retry ($second s)');
      expect(retry, findsOneWidget);
      await tester.tap(retry);
      expect(retried, 0);
      await tester.pump(Duration(seconds: second == 29 ? 28 : 1));
    }
    expect(retried, 0);
    await tester.tap(find.text('detail.music-retry'));
    expect(retried, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'errors, content filters and a memory-only result have separate labels',
    (tester) async {
      final music = MusicController();
      addTearDown(music.dispose);
      for (final item in {
        AnimeThemesProblem.network: 'detail.music-network',
        AnimeThemesProblem.timeout: 'detail.music-timeout',
        AnimeThemesProblem.invalidResponse: 'detail.music-invalid',
        AnimeThemesProblem.filtered: 'detail.music-filtered',
      }.entries) {
        await tester.pumpWidget(
          fixture(
            controller: music,
            themes: [],
            result: AnimeThemesResult(
              aniListId: 100,
              status: AnimeThemesStatus.unavailable,
              problem: item.key,
            ),
          ),
        );
        expect(find.text(item.value), findsOneWidget);
        expect(find.text('detail.music-empty'), findsNothing);
        expect(find.text('detail.music-retry'), findsOneWidget);
      }
      await tester.pumpWidget(
        fixture(
          controller: music,
          result: const AnimeThemesResult(
            aniListId: 100,
            status: AnimeThemesStatus.ready,
            themes: [theme],
            cacheIssue: AnimeThemesCacheIssue.full,
          ),
        ),
      );
      expect(find.text('detail.music-cache-full'), findsOneWidget);
      expect(find.text(theme.title), findsOneWidget);
      expect(find.text('detail.music-retry'), findsNothing);
      await tester.pumpWidget(const SizedBox());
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
    expect(find.byKey(ValueKey('music-artwork-${theme.key}')), findsOneWidget);
    expect(find.byType(MusicWaveform), findsNothing);
    await tester.tap(find.byKey(ValueKey('music-play-${theme.key}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(music.playing, isTrue);
    expect(
      tester
          .widget<MusicWaveform>(
            find.byKey(const ValueKey('music-player-wave')),
          )
          .playing,
      isTrue,
    );
    expect(
      tester
          .widget<MusicWaveform>(
            find.byKey(ValueKey('music-theme-wave-${theme.key}')),
          )
          .playing,
      isTrue,
    );
    player.durationEvents.add(const Duration(seconds: 90));
    await tester.pump();
    final row = find.byKey(ValueKey('music-theme-wave-${theme.key}'));
    final before = tester.widget<MusicWaveform>(row);
    player.positionEvents.add(const Duration(seconds: 30));
    await tester.pump();
    expect(tester.widget<MusicWaveform>(row), same(before));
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
    expect(
      tester
          .widget<MusicWaveform>(
            find.byKey(const ValueKey('music-player-wave')),
          )
          .playing,
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
    music.dispose();
    await tester.pumpAndSettle();
    expect(player.calls, containsAllInOrder(['stop', 'dispose']));
    expect(isolation.previewReserved, isFalse);
    isolation.dispose();
  });
}
