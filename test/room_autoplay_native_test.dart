import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' show Get, Inst;
import 'package:hive/hive.dart';
import 'package:isar/isar.dart';
import 'package:jiruhub/controllers/watch/video_controller.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/watch_party/destination.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/jiruhub_directory.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:media_kit/media_kit.dart';

const _package = 'animeav1.com';
const _detail = 'https://animeav1.com/media/eri-fixture';
const _title = 'Autoplay fixture';

class _Source extends ExtensionService {
  _Source(this.origin) {
    extension = Extension(
      package: _package,
      author: '',
      lang: 'es',
      license: '',
      version: '1',
      type: ExtensionType.bangumi,
      webSite: '',
      name: _title,
    );
    isinit = true;
  }

  final String origin;
  final requests = <String>[];

  @override
  Future<Object?> watch(String url) async {
    requests.add(url);
    if (url == 'episode-2') {
      return ExtensionBangumiWatch(
        type: ExtensionWatchBangumiType.browser,
        url: 'https://example.invalid/watch',
        headers: {
          'X-Primary-Server': 'SUB · Web',
          'X-Servers': jsonEncode({
            'SUB · Web': 'https://example.invalid/watch',
            'LAT · Otro': 'https://example.invalid/other',
            'SUB · Video': 'https://example.invalid/video',
          }),
        },
      );
    }
    if (url != 'episode-1' &&
        url != 'episode-3' &&
        url != 'https://example.invalid/video') {
      throw StateError('Unexpected server');
    }
    return ExtensionBangumiWatch(
      type: ExtensionWatchBangumiType.mp4,
      url: '$origin/clip.mp4',
    );
  }
}

Future<void> _until(bool Function() ready, String Function() failure) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    if (elapsed.elapsed.inSeconds >= 10) fail(failure());
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final isar = Platform.environment['ERI_TEST_ISAR'];
  test(
    'native EOF follows the next episode through a same-language mirror and waits for the guest',
    () async {
      final tmp = await Directory.systemTemp.createTemp('eri-autoplay-');
      addTearDown(() => tmp.delete(recursive: true));
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: tmp,
        cacheDirectory: tmp,
      );
      Hive.init(JiruHubDirectory.getDirectory);
      JiruHubStorage.settings = await Hive.openBox<dynamic>('settings');
      addTearDown(Hive.close);
      await Isar.initializeIsarCore(libraries: {Abi.current(): isar!});
      final db = JiruHubStorage.database = await Isar.open(
        JiruHubStorage.schemas,
        directory: tmp.path,
        name: 'autoplay',
      );
      addTearDown(() => db.close(deleteFromDisk: true));
      final bytes = await File(
        'docs/pruebas/cadencia-60fps/cadence-24.mp4',
      ).readAsBytes();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((r) async {
        final res = r.response;
        try {
          res.headers.set('Content-Type', 'video/mp4');
          res.contentLength = bytes.length;
          res.add(bytes);
          await res.close();
        } on IOException {
          /* Player closed the stream. */
        }
      });
      final source = _Source('http://127.0.0.1:${server.port}');
      ExtensionUtils.runtimes[_package] = source;
      addTearDown(() {
        ExtensionUtils.runtimes.remove(_package);
      });
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['ERI_TEST_LIBMPV'],
      );
      final player = Player(
        configuration: const PlayerConfiguration(
          vo: 'null',
          muted: true,
          protocolWhitelist: ['http', 'tcp', 'file', 'data'],
        ),
      );
      final engine = player.platform as NativePlayer;
      await engine.setProperty('vid', 'auto');
      await engine.setProperty('ao', 'null');
      final isolation = PlaybackIsolation();
      final desktop = DesktopRoom.shared..enabled = true;
      final host = desktop.session;
      final controller = VideoPlayerController(
        title: _title,
        detailUrl: _detail,
        episodeGroupId: 0,
        playIndex: 0,
        playbackLease: isolation.reserveEpisode(),
        runtime: source,
        anilistID: '',
        playList: [
          for (final n in [1, 2, 3])
            ExtensionEpisode(name: 'Episodio $n', url: 'episode-$n'),
        ],
        player: player,
      );
      PartyDestination? page;
      var prepared = true, playing = false, starts = 0, pos = 0;
      final guest = PartySession(
        PartyPlayer(
          read: () => page?.watching == true
              ? PartyFrame(
                  page!.episode!,
                  pos,
                  player.state.duration.inMilliseconds,
                  playing,
                  1,
                )
              : null,
          select: (_) => false,
          play: () async {
            playing = true;
            starts++;
          },
          pause: () async {
            playing = false;
          },
          seek: (ms) async {
            pos = ms;
          },
          rate: (_) async {},
        ),
        browse: (target) async {
          if (page?.watching == true && target?.watching == true) {
            prepared = false;
          }
          page = target;
          playing = false;
          pos = 0;
        },
        prepared: () => prepared,
      );
      addTearDown(() async {
        await guest.dispose();
        await host.leave();
        await controller.close();
        Get.delete<VideoPlayerController>(tag: _title);
        desktop.enabled = false;
        isolation.dispose();
        await MediaKit.waitForPendingDisposals();
      });
      String status() =>
          'requests=${source.requests} issue=${desktop.issue.value} '
          'error=${controller.error.value} ${controller.serverFailedMessage.value} '
          'host=${host.phase} pending=${host.waitingFor} guest=${guest.phase}';
      await host.host(address: InternetAddress.loopbackIPv4);
      await _until(() => host.invitation != null, status);
      await guest.join(host.invitation!);
      await _until(() => page?.home == true && host.waitingFor == 0, status);
      controller.engines.preferred = EpisodeEngine.browser;
      Get.put<VideoPlayerController>(controller, tag: _title);
      await _until(() => player.state.playing && playing, status);
      final first = page!.episode;
      expect(starts, 1);
      await controller.seek(player.state.duration - const Duration(seconds: 2));
      await _until(() => controller.index.value == 1, status);
      await _until(
        () =>
            controller.currentServerName.value == 'SUB · Video' &&
            !controller.isGettingWatchData.value &&
            page?.episode != first,
        status,
      );
      expect(source.requests, [
        'episode-1',
        'episode-2',
        'https://example.invalid/video',
      ]);
      expect(host.holding, isTrue);
      expect(player.state.playing, isFalse);
      expect(controller.browserPlaybackUrl.value, isNull);
      final history = await DatabaseService.getHistoryByPackageAndUrl(
        _package,
        _detail,
      );
      expect(history?.episodeId, 0);
      expect(history?.progress, history?.totalProgress);
      prepared = true;
      guest.changed();
      await _until(
        () => playing && player.state.playing && !host.holding,
        status,
      );
      expect(starts, 2);
      expect(desktop.issue.value, isNull);
      // A late native completion can arrive after a guest withdrew readiness.
      // Deliver the last frames directly to mpv while UI actions remain locked.
      final second = page!.episode;
      prepared = false;
      guest.confirmPlayback();
      await _until(
        () => host.holding && !player.state.playing && !playing,
        status,
      );
      expect(controller.canControlPlayback, isFalse);
      await player.seek(player.state.duration - const Duration(seconds: 1));
      await player.play();
      await _until(
        () =>
            controller.index.value == 2 &&
            source.requests.contains('episode-3') &&
            !controller.isGettingWatchData.value &&
            page?.episode != second &&
            player.state.duration > Duration.zero,
        status,
      );
      expect(host.holding, isTrue);
      expect(player.state.playing, isFalse);
      expect(source.requests.where((url) => url == 'episode-3'), hasLength(1));
      prepared = true;
      guest.changed();
      await _until(
        () => playing && player.state.playing && !host.holding,
        status,
      );
      expect(starts, 3);
    },
    skip:
        isStoreEdition ||
        isar == null ||
        Platform.environment['ERI_NATIVE_ROOM_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
