import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/painting.dart' show BoxFit;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/services/media/episode_anime4k_policy.dart';
import 'package:jiruhub/services/media/episode_video_viewport.dart';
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
  final props = <String, String>{};
  final writes = <String>[];
  final reads = <String>[];
  final rejected = <String>{};
  void Function()? onShaderWrite;

  @override
  Future<String> getProperty(
    String key, {
    bool waitForInitialization = true,
  }) async {
    reads.add(key);
    if (props.containsKey(key)) return props[key]!;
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
    writes.add(key);
    if (key == 'glsl-shaders') {
      if (!reject) shaders = value;
      onShaderWrite?.call();
    } else if (!rejected.contains(key)) {
      props[key] = value;
    }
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
  late Completer<void> qualityReduced;
  setUp(() {
    display = const Size(3840, 2160);
    notices = [];
    qualityReduced = Completer<void>();
    checks = StreamController<void>.broadcast();
    player = _Player();
    video = _Video();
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
  Future<void> apply(
    EpisodeAnime4K mode, {
    AssetBundle? assets,
    EpisodeViewport? viewport,
  }) =>
      attachEpisodeAnime4K(
        player,
        video,
        mode,
        assets: assets,
        viewport: viewport,
        checks: checks.stream,
        displaySize: () => display,
        onNotice: (notice) {
          notices.add(notice);
          if (notice == Anime4KNotice.reduced && !qualityReduced.isCompleted) {
            qualityReduced.complete();
          }
        },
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
    final names = <String>{};
    for (final level in EpisodeAnime4K.values) {
      for (final params in [hd, fullHD]) {
        for (final compressed in [true, false]) {
          names.addAll(anime4KShaders(planAnime4K(
            input: (width: params.dw!, height: params.dh!),
            output: level.upscale ? (width: 3840, height: 2160) : null,
            level: level,
            params: params,
            compressed: compressed,
          )));
        }
      }
    }
    expect(names, hasLength(10));
    for (final file in names) {
      final source = await rootBundle.loadString('assets/anime4k/$file');
      expect(source, contains('//!HOOK MAIN'));
      expect(source, contains('MIT License'));
      if (file.contains('Clamp')) {
        expect(source, contains('//!HOOK PREKERNEL'));
      }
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
      expect(player.shaders, isEmpty);
      player.shaders = 'custom.glsl';
      await apply(EpisodeAnime4K.high);
      expect(player.shaders, 'custom.glsl');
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
    expect(player.shaders, endsWith('Restore_CNN_S.glsl'));
    expect(video.sizes, isEmpty);
    expect(notices, isEmpty);
  });

  test(
    'a 1080p display restores 1080p without resizing or repeating notices',
    () async {
      display = const Size(1920, 1080);
      await apply(EpisodeAnime4K.high);
      await sample(2, 0);
      await sample(4, 0);
      expect(video.sizes, isEmpty);
      expect(player.shaders, endsWith('Restore_CNN_M.glsl'));
      expect(notices, [Anime4KNotice.restoreOnly]);
      final next = video.changes.stream.first;
      player.data.change(hd);
      expect(await next.timeout(const Duration(seconds: 2)), (1920, 1080));
      expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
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
      await apply(EpisodeAnime4K.high);
      expect(player.shaders, endsWith('Restore_CNN_M.glsl'));
      display = const Size(2304, 2160);
      await sample(2, 0);
      display = const Size(3840, 1296);
      await sample(4, 0);
      expect(video.sizes, isEmpty);
      expect(notices, [Anime4KNotice.restoreOnly]);
      display = const Size(2320, 1305);
      final enlarged = video.changes.stream.first;
      await sample(6, 0);
      await enlarged.timeout(const Duration(seconds: 3));
      expect(video.sizes, [(2320, 1305)]);
      expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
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
      await apply(EpisodeAnime4K.high);
      expect(player.shaders, endsWith('Restore_CNN_Soft_M.glsl'));
      expect(video.sizes, isEmpty);
      expect(notices, [Anime4KNotice.restoreOnly]);
    },
  );

  test('stop and reopen do not resize a retiring texture', () async {
    await apply(EpisodeAnime4K.high);
    final shaders = player.shaders;
    player.data.change(const VideoParams());
    await sample(0, 0, playing: false);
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
    'each shader is copied byte-for-byte and removed when the player closes',
    () async {
      await apply(EpisodeAnime4K.balanced);
      final files = player.shaders
          .split(Platform.isWindows ? ';' : ':')
          .map(File.new)
          .toList();
      expect(files, hasLength(3));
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
    'only sustained drops reduce the preset, then recover native output',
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
      final lighter = video.changes.stream.first;
      await sample(56, 8);
      expect(await lighter.timeout(const Duration(seconds: 3)), (null, null));
      // setSize emits before the session finishes switching profiles.
      await qualityReduced.future.timeout(const Duration(seconds: 3));
      expect(player.shaders, endsWith('Restore_CNN_S.glsl'));
      expect(notices, [Anime4KNotice.reduced]);
      await sample(58, 12);
      await sample(60, 16);
      await sample(62, 20);
      expect(player.shaders, isEmpty);
      expect(video.sizes.last, (null, null));
      expect(checks.hasListener, isFalse);
      expect(player.data.watchingVideo, isFalse);
      player.data.change(hd);
      await sample(64, 20);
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
        [
          'Anime4K_Clamp_Highlights.glsl',
          'Anime4K_Restore_CNN_M.glsl',
          'Anime4K_Upscale_CNN_x2_S.glsl',
        ],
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

  test('viewport respects DPI, contain, cropped cover and physical screen', () {
    const input = Size(1280, 720);
    final view = EpisodeViewport();
    view.report(const Size(960, 720), 2, BoxFit.contain);
    expect(view.bounds(input, display), const Size(1920, 1080));
    view.report(const Size(960, 720), 2, BoxFit.cover);
    expect(view.bounds(input, display), const Size(2560, 1440));
    view.report(const Size(1920, 1080), 2, BoxFit.fill,
        screen: const Size(1920, 1080));
    expect(view.bounds(input, display), const Size(1920, 1080));
  });

  test('resize bursts never produce intermediate textures or resize after close',
      () async {
    final view = EpisodeViewport();
    player.data.change(hd);
    await apply(EpisodeAnime4K.high, viewport: view);
    expect(video.sizes, isEmpty);
    final sized = video.changes.stream.first;
    view.report(const Size(1760, 990), 1, BoxFit.contain);
    view.report(const Size(2000, 1125), 1, BoxFit.contain);
    view.report(const Size(1280, 720), 1.5, BoxFit.contain);
    expect(await sized.timeout(const Duration(seconds: 3)), (1920, 1080));
    expect(video.sizes, hasLength(1));
    expect(player.shaders, contains('Restore_CNN_Soft_M.glsl'));
    view.report(const Size(800, 450), 1, BoxFit.contain);
    await player.release.single();
    expect(view.onChanged, isNull);
    expect(video.sizes, hasLength(1));
  });

  test('restores mpv filter values, ignores rejected and externally changed options',
      () async {
    final originals = {
      'dscale': 'mitchell',
      'scale': 'spline36',
      'correct-downscaling': 'no',
      'sigmoid-upscaling': 'no',
      'cscale': 'bilinear',
      'dither': 'no',
      'dither-depth': '8',
      'temporal-dither': 'yes',
      'deband': 'no',
      'deband-iterations': '2',
      'deband-threshold': '48',
      'deband-grain': '32',
      'deband-range': '16',
    };
    player.props.addAll(originals);
    player.rejected.add('sigmoid-upscaling');
    await apply(EpisodeAnime4K.high);
    expect(player.props['dither'], 'fruit');
    expect(player.props['dither-depth'], 'auto');
    expect(player.props['scale'], 'ewa_lanczossharp');
    expect(player.props['dscale'], 'catmull_rom');
    expect(player.props['deband'], 'yes');
    expect(player.props['sigmoid-upscaling'], 'no');
    final count = player.writes.length;
    await sample(2, 0);
    await sample(4, 0);
    expect(player.writes, hasLength(count));
    player.props['cscale'] = 'lanczos';
    player.decoder = 'no';
    await sample(6, 0);
    expect(player.props, {...originals, 'cscale': 'lanczos'});
    expect(player.shaders, isEmpty);
    expect(video.sizes.last, (null, null));
  });

  test('HDR bypasses SDR filters, ten-bit SDR skips debanding', () async {
    player.props.addAll({'deband': 'no', 'dither': 'no'});
    player.data.change(const VideoParams(
      dw: 1920, dh: 1080, pixelformat: 'd3d11', hwPixelformat: 'p010le',
    ));
    await apply(EpisodeAnime4K.high);
    expect(player.props, {'deband': 'no', 'dither': 'fruit'});
    player.data.change(const VideoParams(dw: 1920, dh: 1080, gamma: 'pq'));
    await sample(2, 0);
    expect(player.props, {'deband': 'no', 'dither': 'no'});
    expect(player.shaders, isEmpty);
    expect(video.sizes.last, (null, null));
  });

  test('the selected low-rate track uses one fused denoiser, never two CNNs',
      () async {
    player.data.change(hd);
    player.data.state = player.state.copyWith(
      track: const Track(video: VideoTrack('3', null, null,
        w: 1280, h: 720, fps: 24, bitrate: 450000, codec: 'h264')),
    );
    await apply(EpisodeAnime4K.high);
    expect(player.shaders, contains('Clamp_Highlights'));
    expect(player.shaders, isNot(contains('Restore')));
    expect(player.shaders, endsWith('Upscale_Denoise_CNN_x2_M.glsl'));
    expect(likelyCompressed(fullHD, player.state.track.video, 24), isFalse);
    final native = video.changes.stream.first;
    display = const Size(1280, 720);
    await sample(2, 0);
    await native.timeout(const Duration(seconds: 3));
    expect(player.shaders, endsWith('Restore_CNN_Soft_M.glsl'));
  });

  test('render budget uses nanoseconds, frame rate and two steady intervals',
      () async {
    player.props.addAll({
      'container-fps': '24',
      'vo-passes': '{"fresh":[{"avg":19000000},{"avg":13000000}],"redraw":[]}',
      'dither': 'no',
    });
    await apply(EpisodeAnime4K.balanced);
    await sample(2, 0);
    await sample(4, 0);
    await sample(6, 0, buffering: true);
    await sample(8, 0);
    await sample(10, 0);
    expect(video.sizes, hasLength(1));
    final lighter = video.changes.stream.first;
    await sample(12, 0);
    await lighter.timeout(const Duration(seconds: 3));
    await qualityReduced.future.timeout(const Duration(seconds: 3));
    expect(player.reads.where((key) => key == 'vo-passes'), hasLength(5));
    expect(player.props['dither'], 'ordered');
    expect(player.shaders, endsWith('Restore_CNN_S.glsl'));
    expect(video.sizes, [(3840, 2160), (null, null)]);
    expect(notices, [Anime4KNotice.reduced]);
  });

  test('60 fps caps Ultra and unavailable timing data is not polled forever',
      () async {
    player.props['container-fps'] = '60';
    await apply(EpisodeAnime4K.ultra);
    expect(player.shaders, endsWith('Upscale_CNN_x2_S.glsl'));
    await sample(2, 0);
    await sample(4, 0);
    await sample(6, 0);
    expect(player.reads.where((k) => k == 'vo-passes'), hasLength(1));
    expect(video.sizes, hasLength(1));
  });

  test('external shader ownership survives a plan change', () async {
    await apply(EpisodeAnime4K.ultra);
    expect(player.shaders, contains('Restore_CNN_L.glsl'));
    expect(player.shaders, endsWith('Upscale_CNN_x2_L.glsl'));
    player.shaders = 'custom.glsl';
    display = const Size(1920, 1080);
    await sample(2, 0);
    expect(player.shaders, 'custom.glsl');
    expect(video.sizes.last, (null, null));
    expect(checks.hasListener, isFalse);
  });

  test('redraw timings and malformed averages never trigger a false reduction',
      () async {
    player.props.addAll({
      'container-fps': '24',
      'vo-passes': '{"fresh":[{"avg":1000000}],"redraw":[{"avg":99000000}]}',
    });
    await apply(EpisodeAnime4K.high);
    for (final second in [2, 4, 6]) {
      await sample(second, 0);
    }
    player.props['vo-passes'] = '{"fresh":[{"avg":99000000},{"avg":-1}]}';
    await sample(8, 0);
    await sample(10, 0);
    player.props['vo-passes'] = 'unsupported';
    await sample(12, 0);
    await sample(14, 0);
    expect(player.reads.where((key) => key == 'vo-passes'), hasLength(6));
    expect(notices, isEmpty);
    expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
    expect(video.sizes, hasLength(1));
  });

  test('a source replaced during a shader write can return to its prior plan',
      () async {
    await apply(EpisodeAnime4K.high);
    final original = player.shaders;
    final restored = Completer<void>();
    player.onShaderWrite = () {
      if (player.shaders == original) {
        if (!restored.isCompleted) restored.complete();
      } else {
        player.data.change(fullHD);
      }
    };
    player.data.change(hd);
    await restored.future.timeout(const Duration(seconds: 3));
    await pumpEventQueue();
    expect(player.shaders, original);
    expect(video.sizes, [(3840, 2160)]);
    expect(notices, isEmpty);
  });

  test('Ultra drops to High without replacing an unchanged texture', () async {
    await apply(EpisodeAnime4K.ultra);
    await sample(2, 0);
    await sample(4, 5);
    await sample(6, 10);
    await qualityReduced.future.timeout(const Duration(seconds: 3));
    expect(video.sizes, [(3840, 2160)]);
    expect(notices, [Anime4KNotice.reduced]);
    await sample(8, 10);
    await sample(10, 10);
    expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
  });
}
