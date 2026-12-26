import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

const hd = VideoParams(dw: 1280, dh: 720);
const fullHD = VideoParams(dw: 1920, dh: 1080);
const uhd = VideoParams(dw: 3840, dh: 2160);

class _Streams extends PlatformPlayer {
  _Streams() : super(configuration: const PlayerConfiguration());
  bool get watchingVideo => videoParamsController.hasListener;
  void change(VideoParams value) {
    state = state.copyWith(videoParams: value);
    videoParamsController.add(value);
  }
}

class _Player extends Fake implements NativePlayer {
  final data = _Streams();
  @override
  PlayerState get state => data.state;
  @override
  PlayerStream get stream => data.stream;
  @override
  List<Future<void> Function()> get release => data.release;
  @override
  bool disposed = false;
  String shaders = '';
  String decoder = 'd3d11va-copy';
  String drops = '0';
  String sync = '';
  bool reject = false;

  @override
  Future<String> getProperty(
    String key, {
    bool waitForInitialization = true,
  }) async {
    return switch (key) {
      'glsl-shaders' => shaders,
      'hwdec-current' => decoder,
      'frame-drop-count' => drops,
      'avsync' => sync,
      _ => throw ArgumentError(key),
    };
  }

  @override
  Future<void> setProperty(
    String key,
    String value, {
    bool waitForInitialization = true,
  }) async {
    expect(key, 'glsl-shaders');
    if (!reject) shaders = value;
  }
}

class _Platform extends Fake implements PlatformVideoController {}

class _MissingAssets extends Fake implements AssetBundle {}

class _Video extends Fake implements VideoController {
  @override
  final platform = Completer<PlatformVideoController>()..complete(_Platform());
  @override
  Future<void> waitUntilFirstFrameRendered = Future<void>.value();
  @override
  final rect = ValueNotifier<Rect?>(null);
  final sizes = <(int?, int?)>[];
  final changes = StreamController<(int?, int?)>.broadcast();
  @override
  Future<void> setSize({int? width, int? height}) async {
    rect.value = width == null
        ? null
        : Rect.fromLTWH(0, 0, width.toDouble(), height!.toDouble());
    sizes.add((width, height));
    changes.add((width, height));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Player player;
  late _Video video;
  late StreamController<void> checks;
  late Size? display;
  late List<Anime4KNotice> notices;
  late List<Anime4KStatus> states;
  setUp(() {
    display = const Size(3840, 2160);
    notices = [];
    states = [];
    checks = StreamController<void>.broadcast();
    player = _Player();
    video = _Video();
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    player.data.change(fullHD);
  });
  tearDown(() async {
    player.disposed = true;
    await player.data.dispose();
    await video.changes.close();
    expect(checks.hasListener, isFalse);
    await checks.close();
    video.rect.dispose();
  });
  Future<void> apply(EpisodeAnime4K mode, {AssetBundle? assets}) =>
      attachEpisodeAnime4K(
        player,
        video,
        mode,
        assets: assets,
        checks: checks.stream,
        displaySize: () => display,
        onNotice: notices.add,
        onStatus: states.add,
      );

  Future<void> sample(
    int seconds,
    int? dropped, {
    bool playing = true,
    bool buffering = false,
  }) async {
    player.data.state = player.state.copyWith(
      playing: playing,
      buffering: buffering,
      position: Duration(seconds: seconds),
    );
    player.drops = dropped?.toString() ?? '';
    checks.add(null);
    await pumpEventQueue();
  }

  test('the Flutter bundle contains the expected mpv shaders', () async {
    final detail = await rootBundle.loadString(
      'assets/anime4k/Sameeri_Detail.glsl',
    );
    expect(detail, contains('//!HOOK MAIN'));
    expect(detail, contains('//!BIND HOOKED'));
    for (final file in EpisodeAnime4K.values.expand((e) => e.shaders).toSet()) {
      final source = await rootBundle.loadString('assets/anime4k/$file');
      expect(source, contains('//!HOOK MAIN'));
      if (file.contains('Upscale')) {
        expect(
          source,
          contains(
            '//!WHEN OUTPUT.w MAIN.w / 1.200 > OUTPUT.h MAIN.h / 1.200 > *',
          ),
        );
        expect(source, contains('Depth-to-Space'));
        expect(source, contains('//!WIDTH conv2d_last_tf.w 2 *'));
      }
    }
  });

  test(
    'defaults to off and never takes over an existing shader chain',
    () async {
      expect(EpisodeAnime4K.fromSetting(null), EpisodeAnime4K.off);
      expect(EpisodeAnime4K.fromSetting('unknown'), EpisodeAnime4K.off);
      await apply(EpisodeAnime4K.off);
      expect(states, [anime4KOff]);
      expect(player.shaders, isEmpty);
      player.shaders = 'custom.glsl';
      await apply(EpisodeAnime4K.high);
      expect(player.shaders, 'custom.glsl');
      expect(states.last.mode, Anime4KMode.unavailable);
      expect(video.sizes, isEmpty);
      expect(player.release, isEmpty);
    },
  );

  test(
    'does not replace a texture before the first frame is registered',
    () async {
      final ready = Completer<void>();
      video.waitUntilFirstFrameRendered = ready.future;
      final attaching = apply(EpisodeAnime4K.high);
      await pumpEventQueue();
      expect(player.shaders, isEmpty);
      expect(video.sizes, isEmpty);
      player.data.change(hd);
      ready.complete();
      await attaching;
      expect(video.sizes, [(2560, 1440)]);
    },
  );

  test(
    'closing before the first frame never installs a shader or timer',
    () async {
      final ready = Completer<void>();
      video.waitUntilFirstFrameRendered = ready.future;
      final attaching = apply(EpisodeAnime4K.high);
      await pumpEventQueue();
      player.disposed = true;
      ready.complete();
      await attaching;
      expect(video.sizes, isEmpty);
      expect(player.release, isEmpty);
      expect(checks.hasListener, isFalse);
    },
  );

  test('Light restores without changing the texture size', () async {
    await apply(EpisodeAnime4K.light);
    expect(states.last, (mode: Anime4KMode.restore, height: 1080));
    expect(player.shaders, endsWith('Restore_CNN_S.glsl'));
    expect(video.sizes, isEmpty);
    expect(notices, isEmpty);
  });

  test(
    'High enhances native 1080p and replaces Detail with Upscale for 720p',
    () async {
      display = const Size(1920, 1080);
      await apply(EpisodeAnime4K.high);
      await sample(2, 0);
      await sample(4, 0);
      expect(video.sizes, isEmpty);
      expect(
        player.shaders.split(Platform.isWindows ? ';' : ':').map(p.basename),
        ['Anime4K_Restore_CNN_M.glsl', 'Sameeri_Detail.glsl'],
      );
      expect(notices, isEmpty);
      expect(states.map((s) => s.mode), [
        Anime4KMode.checking,
        Anime4KMode.detail,
      ]);
      expect(states.last.height, 1080);
      final next = video.changes.stream.first;
      player.data.change(hd);
      expect(await next.timeout(const Duration(seconds: 2)), (1920, 1080));
      // The stream reports the resize before the setSize future resumes.
      await pumpEventQueue();
      expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
      expect(player.shaders, isNot(contains('Sameeri_Detail')));
      expect(states.last, (mode: Anime4KMode.upscale, height: 1080));
    },
  );

  test(
    'changing monitors preserves aspect ratio, caps at 2x and falls back to Restore',
    () async {
      display = const Size(3440, 1440);
      await apply(EpisodeAnime4K.balanced);
      expect(video.sizes, [(2560, 1440)]);
      expect(player.shaders, endsWith('Upscale_CNN_x2_S.glsl'));
      display = const Size(7680, 4320);
      await sample(2, 0);
      expect(video.sizes.last, (3840, 2160));
      display = const Size(1920, 1080);
      await sample(4, 0);
      expect(video.sizes.last, (null, null));
      expect(player.shaders, endsWith('Restore_CNN_M.glsl'));
      await sample(6, 0);
      expect(notices, [Anime4KNotice.restoreOnly]);
      display = const Size(2560, 1600);
      await sample(8, 0);
      expect(video.sizes.last, (2560, 1440));
      expect(player.shaders, endsWith('Upscale_CNN_x2_S.glsl'));
    },
  );

  test(
    'unknown display and exactly 1.2x on either axis never load Upscale',
    () async {
      display = null;
      await apply(EpisodeAnime4K.balanced);
      expect(player.shaders, endsWith('Restore_CNN_M.glsl'));
      display = const Size(2304, 2160);
      await sample(2, 0);
      display = const Size(3840, 1296);
      await sample(4, 0);
      expect(video.sizes, isEmpty);
      expect(notices, [Anime4KNotice.restoreOnly]);
      display = const Size(2320, 1305);
      await sample(6, 0);
      expect(video.sizes, [(2320, 1305)]);
      expect(player.shaders, endsWith('Upscale_CNN_x2_S.glsl'));
    },
  );

  test(
    'adaptive sources capped to the same output reapply the cached size',
    () async {
      display = const Size(1920, 1080);
      player.data.change(hd);
      await apply(EpisodeAnime4K.balanced);
      player.data.change(const VideoParams(dw: 960, dh: 540));
      await sample(2, 0);
      expect(video.sizes, [(1920, 1080), (null, null), (1920, 1080)]);
      expect(notices, isEmpty);
    },
  );

  test(
    'Restore is used when the coded plane fails the shader threshold',
    () async {
      display = const Size(1920, 1080);
      player.data.change(const VideoParams(dw: 1280, dh: 720, w: 1600, h: 720));
      await apply(EpisodeAnime4K.balanced);
      expect(player.shaders, endsWith('Restore_CNN_M.glsl'));
      expect(video.sizes, isEmpty);
      expect(notices, [Anime4KNotice.restoreOnly]);
    },
  );

  test('stop and reopen do not resize a retiring texture', () async {
    await apply(EpisodeAnime4K.high);
    final shaders = player.shaders;
    player.data.change(const VideoParams());
    await sample(0, 0, playing: false);
    expect(states.last.mode, Anime4KMode.checking);
    expect(video.sizes, [(3840, 2160)]);
    expect(player.shaders, shaders);
    player.data.change(fullHD);
    await sample(2, 0);
    expect(video.sizes, [(3840, 2160)]);
    expect(notices, isEmpty);
    player.data.change(const VideoParams());
    await sample(0, 0, playing: false);
    await player.release.single();
    expect(video.sizes, hasLength(1));
  });

  test(
    'the status follows the confirmed texture and preserves an external chain',
    () async {
      await apply(EpisodeAnime4K.high);
      expect(states.last, (mode: Anime4KMode.upscale, height: 2160));
      video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
      await sample(2, 0);
      expect(states.last.mode, Anime4KMode.checking);
      video.rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
      await sample(4, 0);
      expect(states.last.mode, Anime4KMode.upscale);
      player.shaders = 'other.glsl';
      await sample(6, 0);
      expect(states.last.mode, Anime4KMode.unavailable);
      expect(player.shaders, 'other.glsl');
      expect(checks.hasListener, isFalse);
    },
  );

  test(
    'each shader is copied byte-for-byte and removed when the player closes',
    () async {
      await apply(EpisodeAnime4K.balanced);
      final files = player.shaders
          .split(Platform.isWindows ? ';' : ':')
          .map(File.new)
          .toList();
      expect(files, hasLength(2));
      for (final file in files) {
        final source = await rootBundle.load(
          'assets/anime4k/${p.basename(file.path)}',
        );
        expect(
          await file.readAsBytes(),
          source.buffer.asUint8List(source.offsetInBytes, source.lengthInBytes),
        );
      }
      await player.release.single();
      expect(await files.first.parent.exists(), isFalse);
    },
  );

  test(
    'requires acceleration and restores native size if the decoder falls back',
    () async {
      player.decoder = 'no';
      await apply(EpisodeAnime4K.balanced);
      expect(player.shaders, isEmpty);
      expect(video.sizes, isEmpty);
      player.decoder = 'd3d11va-copy';
      final sized = video.changes.stream.first;
      checks.add(null);
      expect(await sized.timeout(const Duration(seconds: 2)), (3840, 2160));
      player.decoder = '';
      await sample(4, 0);
      expect(player.shaders, isEmpty);
      expect(video.sizes.last, (null, null));
      expect(notices, [Anime4KNotice.noGpu]);
      expect(states.last.mode, Anime4KMode.noGpu);
      player.decoder = 'd3d11va-copy';
      await sample(6, 0);
      expect(checks.hasListener, isFalse);
      expect(video.sizes, hasLength(2));
    },
  );

  test('a rejected texture size cannot leave a 2x preset enabled', () async {
    await apply(EpisodeAnime4K.high);
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    await sample(2, 0);
    expect(player.shaders, isNotEmpty);
    await sample(4, 0);
    expect(player.shaders, isEmpty);
    expect(video.sizes.last, (null, null));
    expect(notices, [Anime4KNotice.unavailable]);
    expect(states.last.mode, Anime4KMode.unavailable);
    expect(checks.hasListener, isFalse);
  });

  test(
    'a frozen playback clock restores native output even without drop counts',
    () async {
      await apply(EpisodeAnime4K.high);
      await sample(2, null);
      await sample(2, null);
      expect(player.shaders, isNotEmpty);
      await sample(2, null);
      expect(player.shaders, isEmpty);
      expect(notices, [Anime4KNotice.performance]);
      expect(states.last.mode, Anime4KMode.paused);
      expect(video.sizes, [(3840, 2160), (null, null)]);
      expect(checks.hasListener, isFalse);
      expect(player.data.watchingVideo, isFalse);
    },
  );

  test(
    'startup, pauses, buffering and seeks interrupt stall detection',
    () async {
      await apply(EpisodeAnime4K.high);
      for (var i = 0; i < 4; i++) {
        await sample(0, 0);
      }
      await sample(6, 0);
      await sample(6, 0);
      await sample(6, 0, playing: false);
      await sample(6, 0);
      await sample(6, 0);
      await sample(6, 0, buffering: true);
      await sample(6, 0);
      await sample(6, 0);
      await sample(24, 0);
      await sample(24, 0);
      await sample(18, 0);
      await sample(20, 0);
      expect(player.shaders, isNotEmpty);
      expect(video.sizes, [(3840, 2160)]);
    },
  );

  test(
    'sustained A/V drift falls back when playback time still advances',
    () async {
      await apply(EpisodeAnime4K.high);
      await sample(2, 0);
      player.sync = '0.70';
      await sample(4, 0);
      player.sync = 'nan';
      await sample(6, 0);
      player.sync = '-0.85';
      await sample(8, 0);
      expect(player.shaders, isNotEmpty);
      await sample(10, 0);
      expect(player.shaders, isEmpty);
      expect(video.sizes.last, (null, null));
      expect(checks.hasListener, isFalse);
    },
  );

  test('waits for the new texture after a quality change', () async {
    await apply(EpisodeAnime4K.balanced);
    await sample(2, 0);
    final previous = video.rect.value;
    final resized = video.changes.stream.first;
    player.data.change(hd);
    expect(await resized.timeout(const Duration(seconds: 2)), (2560, 1440));
    video.rect.value = previous;
    await sample(4, 0);
    video.rect.value = const Rect.fromLTWH(0, 0, 2560, 1440);
    await sample(6, 0);
    expect(player.shaders, isNotEmpty);
    expect(video.sizes.last, (2560, 1440));
  });

  test(
    'only sustained output drops disable the preset for this player',
    () async {
      await apply(EpisodeAnime4K.balanced);
      await sample(2, 80);
      await sample(4, 88);
      await sample(6, 89);
      await sample(8, 94);
      await sample(30, 104); // seek
      await sample(32, 114);
      await sample(34, 124, playing: false);
      await sample(36, 134);
      await sample(38, 144);
      await sample(40, 154, buffering: true);
      await sample(42, 164);
      await sample(44, 174);
      await sample(46, null);
      await sample(48, 180);
      await sample(50, 190);
      await sample(52, 0); // counter reset
      await sample(54, 4);
      expect(player.shaders, isNotEmpty);
      await sample(56, 8);
      expect(player.shaders, isEmpty);
      expect(video.sizes.last, (null, null));
      expect(checks.hasListener, isFalse);
      expect(player.data.watchingVideo, isFalse);
      player.data.change(hd);
      await sample(58, 8);
      expect(video.sizes, hasLength(2));
    },
  );

  test(
    'Balanced restores first and tracks adaptive resolution and rotation',
    () async {
      display = const Size(3840, 3840);
      await apply(EpisodeAnime4K.balanced);
      expect(
        player.shaders.split(Platform.isWindows ? ';' : ':').map(p.basename),
        ['Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_S.glsl'],
      );
      expect(video.sizes, [(3840, 2160)]);
      Future<void> change(VideoParams params, (int?, int?) expected) async {
        final next = video.changes.stream.first;
        player.data.change(params);
        expect(await next.timeout(const Duration(seconds: 2)), expected);
      }

      await change(hd, (2560, 1440));
      await change(uhd, (null, null));
      expect(player.shaders, isEmpty);
      await change(const VideoParams(dw: 1280, dh: 720, rotate: 90), (
        1440,
        2560,
      ));
      expect(player.shaders, endsWith('Upscale_CNN_x2_S.glsl'));
      await player.release.single();
      expect(player.data.watchingVideo, isFalse);
    },
  );

  test('High uses the medium model and does not double UHD', () async {
    player.data.change(uhd);
    await apply(EpisodeAnime4K.high);
    expect(player.shaders, isEmpty);
    expect(video.sizes, isEmpty);
    final next = video.changes.stream.first;
    player.data.change(fullHD);
    expect(await next.timeout(const Duration(seconds: 2)), (3840, 2160));
    expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
  });

  test('missing or rejected shaders do not enlarge the texture', () async {
    await apply(EpisodeAnime4K.balanced, assets: _MissingAssets());
    expect(player.shaders, isEmpty);
    expect(video.sizes, isEmpty);
    player.reject = true;
    await apply(EpisodeAnime4K.balanced);
    expect(video.sizes.where((size) => size.$1 != null), isEmpty);
  });
}
