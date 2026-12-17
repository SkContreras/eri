import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/media/episode_context.dart';
import 'package:jiruhub/services/media/episode_sources.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/community/forum.dart';
import 'package:jiruhub/views/pages/watch/video/episode_watch_page.dart';
import 'package:jiruhub/views/widgets/media_surface_theme.dart';

class _Settings extends Fake implements Box<dynamic> {
  final changes = StreamController<BoxEvent>.broadcast(sync: true);
  final store = <dynamic, dynamic>{};
  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      store[key] ?? defaultValue;
  @override
  Future<void> put(dynamic key, dynamic value) async {
    store[key] = value;
    changes.add(BoxEvent(key, value, false));
  }

  @override
  Future<void> putAll(Map<dynamic, dynamic> entries) async {
    for (final e in entries.entries) {
      await put(e.key, e.value);
    }
  }

  @override
  Stream<BoxEvent> watch({dynamic key}) => changes.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  final settings = _Settings();
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eri-episode-');
    await JiruHubDirectory.ensureInitialized(
      documentsDirectory: temp,
      cacheDirectory: temp,
    );
    JiruHubStorage.settings = settings;
  });
  tearDownAll(() async {
    await settings.changes.close();
    await temp.delete(recursive: true);
  });
  setUp(() => settings.store.clear());

  testWidgets(
    'episode route, watch marks, same player, no consent prompt and episode-specific forum on all sizes',
    (tester) async {
      const title = 'Horizonte de verano';
      final runtime = ExtensionService()
        ..extension = Extension(
          package: 'example.test',
          name: 'Source',
          lang: 'es',
          author: 'Test',
          version: '1',
          license: 'MIT',
          type: ExtensionType.bangumi,
          webSite: 'https://example.test',
        );
      final episodes = [
        for (var n = 12; n > 0; n--)
          ExtensionEpisode(
            name: 'Ep. $n',
            url: '/ep/$n',
            title: 'Viaje al mar $n',
            durationSeconds: 1430,
          ),
      ];
      final detail = ExtensionDetail(
        title: title,
        malId: 4,
        anilistId: 54,
        format: 'TV',
        releaseDate: '2026-10-04',
        desc: 'Una mañana de octubre, el tren de la costa vuelve a circular.',
        episodes: [
          ExtensionEpisodeGroup(
            title: 'Temporada 1',
            urls: episodes,
            audioLabel: 'SUB',
          ),
        ],
      );
      final runtimes = ExtensionUtils.runtimes;
      runtime.isinit = true;
      ExtensionUtils.runtimes = {'example.test': runtime};
      addTearDown(() => ExtensionUtils.runtimes = runtimes);
      final info = EpisodeContext(
        detail: detail,
        sources: EpisodeSources(
          source: CatalogSourceDetail(
            package: 'example.test',
            name: 'Source',
            version: '1',
            url: '/show',
            detail: detail,
          ),
          group: 0,
          preference: const SourcePreference(),
          keyAt: (_) => null,
          catalog: () => null,
          online: () => true,
          replace: (_) => false,
        ),
        boundId: 54,
        group: 0,
        episodes: episodes,
        tags: const ['Aventura', 'Drama', 'Música'],
      );
      final isolation = PlaybackIsolation();
      final lease = isolation.reserveEpisode();
      final c = VideoPlayerController(
        title: title,
        playList: episodes,
        detailUrl: '/show',
        playIndex: 2,
        episodeGroupId: 0,
        runtime: runtime,
        anilistID: '54',
        playbackLease: lease,
        episodeContext: info,
      );
      c.availableServers.addAll({'HLS': 'first', 'MP4': 'second'});
      c.currentServerName.value = 'HLS';
      c.isGettingWatchData.value = false;
      final stage = GlobalKey();
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 900);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaSurfaceTheme(
            child: EpisodeWatchPage(
              controller: c,
              video: ColoredBox(
                key: stage,
                color: Colors.black,
                child: const Center(
                  child: Icon(
                    Icons.play_circle_outline_rounded,
                    size: 62,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byKey(stage)).aspectRatio,
        closeTo(16 / 9, .001),
      );
      expect(tester.getSize(find.byKey(stage)).width, lessThan(1200));
      expect(find.text('Episode 10 · Viaje al mar 10'), findsOneWidget);
      expect(find.text('Drama'), findsOneWidget);
      expect(find.text('HLS'), findsOneWidget);
      c.availableServers.clear();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('episode-extension')));
      await tester.pumpAndSettle();
      expect(find.text('Retry with Source'), findsOneWidget);
      await tester.tapAt(const Offset(6, 6));
      await tester.pumpAndSettle();
      c.availableServers.addAll({'HLS': 'first', 'MP4': 'second'});
      await tester.pumpAndSettle();
      expect(
        tester.widget<CommunityForum>(find.byType(CommunityForum)).link?.topic,
        'a/54/10',
      );
      expect(c.skipEnabled.value, isTrue);
      await tester.tap(find.byKey(const ValueKey('episode-mark-watched')));
      await tester.pumpAndSettle();
      expect(find.text('Watched'), findsOneWidget);
      expect(find.text('1 / 12'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('episode-index-1')));
      await tester.pumpAndSettle();
      expect(c.index.value, 1);
      expect(
        tester.widget<CommunityForum>(find.byType(CommunityForum)).link?.topic,
        'a/54/11',
      );
      expect(find.text('Mark as watched'), findsOneWidget);
      await tester.tap(find.text('Previous'));
      await tester.pumpAndSettle();
      expect(c.index.value, 2);
      expect(find.byKey(const ValueKey('episode-aniskip')), findsNothing);
      expect(find.byKey(const ValueKey('episode-auto-next')), findsNothing);
      expect(find.text('Enable AniSkip'), findsNothing);
      expect(settings.store.containsKey(SettingKey.aniSkip), isFalse);
      final original = stage.currentContext;
      final gradientsBehindVideo = find.ancestor(
        of: find.byKey(stage),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).gradient is LinearGradient,
        ),
      );
      expect(gradientsBehindVideo, findsOneWidget);
      c.isFullScreen.value = true;
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(stage)), const Size(1400, 900));
      expect(gradientsBehindVideo, findsNothing);
      expect(stage.currentContext, same(original));
      c.isFullScreen.value = false;
      await tester.pumpAndSettle();
      for (final size in [
        const Size(1024, 640),
        const Size(720, 500),
        const Size(390, 760),
        const Size(320, 640),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byKey(stage)).aspectRatio,
          closeTo(16 / 9, .001),
        );
        expect(stage.currentContext, same(original));
        expect(gradientsBehindVideo, findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.byTooltip('Episode comments'));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(CommunityForum)).dy, lessThan(220));
      expect(find.text('Watch episode 10'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await c.close();
      isolation.dispose();
    },
  );
}
