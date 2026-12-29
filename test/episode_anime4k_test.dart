import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/painting.dart' show BoxFit;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/services/media/episode_anime4k_policy.dart';
import 'package:jiruhub/services/media/episode_video_viewport.dart';
import 'package:jiruhub/services/media/video_output_status.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/services/media/restoration_settings.dart';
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
  bool commaReadback = false;
  final props = <String, String>{};
  final writes = <String>[];
  final reads = <String>[];
  final rejected = <String>{};
  void Function()? onShaderWrite;

  final commands = <List<String>>[];
  Uint8List? frame;
  Completer<Uint8List?>? pendingFrame;
  int readbacks = 0;

  @override
  Future<Uint8List?> screenshot({
    String? format = 'image/jpeg',
    bool synchronized = true,
    bool sampleColors = false,
    bool includeLibassSubtitles = false,
  }) async {
    readbacks++;
    final pending = pendingFrame;
    if (pending != null) return pending.future;
    return frame;
  }

  @override
  Future<void> command(
    List<String> args, {
    bool waitForInitialization = true,
  }) async {
    commands.add(args);
    if (args[0] == 'vf' && !rejected.contains('vf')) {
      props['vf'] = args[1] == 'add' ? args.last : '';
    }
  }

  @override
  Future<String> getProperty(
    String key, {
    bool waitForInitialization = true,
  }) async {
    reads.add(key);
    if (props.containsKey(key)) return props[key]!;
    return switch (key) {
      'glsl-shaders' => commaReadback
          ? shaders.replaceAll(Platform.isWindows ? ';' : ':', ',')
          : shaders,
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

class _TextureClock extends Stopwatch {
  @override
  Duration elapsed = Duration.zero;

  @override
  void reset() => elapsed = Duration.zero;
}

class _Video extends Fake implements VideoController {
  @override
  final platform = Completer<PlatformVideoController>()..complete(_Platform());
  @override
  Future<void> waitUntilFirstFrameRendered = Future<void>.value();
  @override
  final rect = ValueNotifier<Rect?>(null);
  bool confirmSize = true;
  bool gpu = true;
  int texture = 42;
  int delivered = 1;
  VideoOutputStatus? status({bool deferred = false}) => gpu
      ? VideoOutputStatus(id: texture, delivered: delivered, budgetLimited: deferred)
      : null;
  final sizes = <(int?, int?)>[];
  final changes = StreamController<(int?, int?)>.broadcast();
  @override
  Future<void> setSize({int? width, int? height}) async {
    if (confirmSize || width == null) {
      rect.value = width == null
          ? null
          : Rect.fromLTWH(0, 0, width.toDouble(), height!.toDouble());
    }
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
  late Completer<void> modelFallback;
  late _TextureClock clock;
  setUp(() {
    clock = _TextureClock();
    display = const Size(3840, 2160);
    notices = [];
    qualityReduced = Completer<void>();
    modelFallback = Completer<void>();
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
    EpisodeVideoDetail detail = EpisodeVideoDetail.standard,
    RestorationSettings settings = const RestorationSettings(),
    AssetBundle? assets,
    EpisodeViewport? viewport,
    Duration? timeout,
    bool deferred = false,
    Anime4KControl? control,
  }) =>
      attachEpisodeAnime4K(
        player,
        video,
        mode,
        detail: detail,
        settings: settings,
        assets: assets,
        viewport: viewport,
        checks: checks.stream,
        control: control,
        textureClock: clock,
        textureTimeout: timeout ?? const Duration(seconds: 8),
        readOutput: (_) => video.status(deferred: deferred),
        displaySize: () => display,
        onNotice: (notice) {
          notices.add(notice);
          if (notice == Anime4KNotice.reduced && !qualityReduced.isCompleted) {
            qualityReduced.complete();
          }
          if (notice == Anime4KNotice.modelFallback && !modelFallback.isCompleted) {
            modelFallback.complete();
          }
        },
      );

  Future<void> sample(
    int seconds,
    int? dropped, {
    bool playing = true,
    bool buffering = false,
    bool newFrame = true,
  }) async {
    if (newFrame) video.delivered++;
    player.data.state = player.state.copyWith(
      playing: playing,
      buffering: buffering,
      position: Duration(seconds: seconds),
    );
    player.drops = dropped?.toString() ?? '';
    checks.add(null);
    await pumpEventQueue();
  }

  final supersample = RestorationSettings.fromSetting({'render4K': true});
  for (final input in [hd, fullHD]) {
    test('UHD supersampling from ${input.dh}p ignores viewport and display, preserves comparison', () async {
      display = const Size(1920, 1080);
      player.data.change(input);
      final view = EpisodeViewport()..report(const Size(880, 495), 1, BoxFit.contain);
      final control = Anime4KControl();
      await apply(EpisodeAnime4K.high, viewport: view, settings: supersample, control: control);
      expect(video.sizes, [(3840, 2160)]);
      expect(control.rendered, (width: 3840, height: 2160));
      expect(player.shaders, contains('Upscale_CNN_x2_M'));
      expect(player.shaders, isNot(contains('Upscale_CNN_x2_S')));
      video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
      expect(control.rendered, isNull);
      video.rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
      await control.toggle();
      expect(control.rendered, isNull);
      expect(player.shaders, isEmpty);
      await control.toggle();
      expect(control.rendered, (width: 3840, height: 2160));
      expect(video.sizes, [(3840, 2160)]);
      await player.release.single();
      control.dispose();
    });
  }

  test('UHD respects aspect ratio and drops back to viewport on overload', () async {
    display = const Size(1920, 1080);
    player.data.change(const VideoParams(dw: 960, dh: 720));
    await apply(EpisodeAnime4K.high, settings: supersample);
    expect(video.sizes, [(2880, 2160)]);
    await sample(2, 0);
    await sample(4, 8);
    await sample(6, 16);
    await qualityReduced.future.timeout(const Duration(seconds: 3));
    expect(video.sizes.last, (1440, 1080));
    await sample(8, 16);
    expect(video.sizes, [(2880, 2160), (1440, 1080)]);
    expect(supersample.render4K, isTrue);
    await player.release.single();
  });

  test('UHD keeps a custom restore-only profile at native size', () async {
    player.props['container-fps'] = '24';
    await apply(EpisodeAnime4K.custom, settings: RestorationSettings.fromSetting({
      'render4K': true, 'automatic': false, 'maxScale': 1,
    }));
    expect(video.sizes, isEmpty);
    expect(player.shaders, isNot(contains('Upscale_')));
    await player.release.single();
  });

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

  test('quick comparison preserves pause, time, options and preset', () async {
    final logs = <String>[];
    final sub = logger.onRecord.listen((e) => logs.add(e.message));
    addTearDown(sub.cancel);
    final control = Anime4KControl();
    addTearDown(control.dispose);
    player.props['scale'] = 'bilinear';
    player.data.state = player.state.copyWith(
      position: const Duration(seconds: 10),
      playing: false,
    );
    player.data.change(hd);
    display = const Size(1920, 1080);
    await apply(EpisodeAnime4K.ultra, control: control);
    final original = player.shaders;
    expect(original, contains('Anime4K_Upscale_CNN_x2_L.glsl'));
    expect(control.state, Anime4KState.upscale);
    expect(logs, contains(contains('actual=1920.0x1080.0 elapsedMs=0 state=ready')));
    await Future.wait([control.toggle(), control.toggle()]);
    expect(control.state, Anime4KState.off);
    expect(player.shaders, isEmpty);
    expect(player.props['scale'], 'bilinear');
    expect(video.sizes, [(1920, 1080)]);
    await control.toggle();
    expect(control.state, Anime4KState.upscale);
    expect(player.shaders, original);
    await control.toggle();
    expect(video.sizes, [(1920, 1080)]);
    final reads = player.reads.length;
    checks.add(null);
    player.data.change(fullHD);
    await pumpEventQueue();
    expect(video.sizes.last, (null, null));
    expect(player.reads, hasLength(reads));
    expect(player.shaders, isEmpty);
    await control.toggle();
    expect(control.state, Anime4KState.restore);
    await control.toggle();
    player.data.change(hd);
    await control.toggle();
    expect(player.shaders, original);
    expect(player.state.playing, isFalse);
    expect(player.state.position, const Duration(seconds: 10));
    expect(player.release, hasLength(1));
    expect(video.sizes, [(1920, 1080), (null, null), (1920, 1080)]);
    expect(player.writes, isNot(contains('pause')));
    expect(player.writes, isNot(contains('time-pos')));
  });

  test('off is lazy and the first click uses one balanced session', () async {
    final control = Anime4KControl();
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.off, control: control);
    expect(control.state, Anime4KState.off);
    expect(player.reads, isEmpty);
    expect(player.release, isEmpty);
    expect(checks.hasListener, isFalse);
    await control.toggle();
    expect(player.shaders, contains('Anime4K_Upscale_CNN_x2_S.glsl'));
    expect(control.active, isTrue);
    await control.toggle();
    expect(player.shaders, isEmpty);
    await control.toggle();
    expect(player.release, hasLength(1));
    expect(control.active, isTrue);
  });

  test('comparison cannot override protection or foreign shaders', () async {
    final blocked = Anime4KControl(blocked: () => true);
    addTearDown(blocked.dispose);
    await apply(EpisodeAnime4K.off, control: blocked);
    await blocked.toggle();
    expect(blocked.canToggle, isFalse);
    expect(blocked.reason, Anime4KNotice.vanguard);
    expect(player.reads, isEmpty);
    final other = Anime4KControl();
    addTearDown(other.dispose);
    player.shaders = 'custom.glsl';
    await apply(EpisodeAnime4K.off, control: other);
    await other.toggle();
    expect(player.shaders, 'custom.glsl');
    expect(other.state, Anime4KState.unavailable);
    expect(other.canToggle, isFalse);
    expect(player.writes, isEmpty);
  });

  test('button follows the actual texture and locks on fallback', () async {
    final control = Anime4KControl();
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.high, control: control);
    video.rect.value = null;
    expect(control.state, Anime4KState.waiting);
    expect(control.active, isFalse);
    video.rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
    expect(control.state, Anime4KState.upscale);
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    await sample(2, 0);
    clock.elapsed = const Duration(seconds: 8);
    await sample(4, 0);
    expect(control.state, Anime4KState.unavailable);
    expect(control.canToggle, isFalse);
    expect(checks.hasListener, isFalse);
    await control.toggle();
    expect(player.shaders, isEmpty);
  });

  test('a rejected shader removal never shows the original as confirmed', () async {
    final control = Anime4KControl();
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.high, control: control);
    player.reject = true;
    await control.toggle();
    expect(control.state, Anime4KState.unavailable);
    expect(control.canToggle, isFalse);
    expect(checks.hasListener, isFalse);
  });

  test('a guard change while comparing prevents re-enabling the filter', () async {
    var blocked = false;
    final control = Anime4KControl(blocked: () => blocked);
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.high, control: control);
    await control.toggle();
    blocked = true;
    await control.toggle();
    expect(control.reason, Anime4KNotice.vanguard);
    expect(control.canToggle, isFalse);
    expect(player.shaders, isEmpty);
  });

  test('cancel a pending upscale without a delayed fallback', () async {
    final control = Anime4KControl();
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.high, control: control);
    video.rect.value = null;
    await control.toggle();
    clock.elapsed = const Duration(seconds: 10);
    await sample(4, 0);
    expect(control.state, Anime4KState.off);
    expect(notices, isEmpty);
    await control.toggle();
    expect(control.active, isTrue);
    expect(clock.elapsed, Duration.zero);
    await player.release.single();
    expect(control.canToggle, isFalse);
  });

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

  test('first completed Full HD frame keeps High at 4K across steady checks', () async {
    final ready = Completer<void>();
    video.waitUntilFirstFrameRendered = ready.future;
    final attaching = apply(EpisodeAnime4K.high);
    await pumpEventQueue();
    expect(video.sizes, isEmpty);
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    ready.complete();
    await attaching;
    final shaders = player.shaders;
    expect(shaders, isNotEmpty);
    for (final second in [2, 4, 6, 8]) {
      await sample(second, 0);
    }
    expect(video.sizes, [(3840, 2160)]);
    expect(player.shaders, shaders);
    expect(notices, isEmpty);
  });

  test('a failed restore notice cannot block player cleanup or music', () async {
    final isolation = PlaybackIsolation();
    addTearDown(isolation.dispose);
    final lease = isolation.reserveEpisode();
    await lease.ready;
    final control = Anime4KControl();
    addTearDown(control.dispose);
    await attachEpisodeAnime4K(
      player, video, EpisodeAnime4K.high,
      readOutput: (_) => video.status(),
      displaySize: () => const Size(878, 494),
      checks: checks.stream,
      control: control,
      onNotice: (notice) {
        notices.add(notice);
        throw StateError('No messenger on desktop');
      },
    );
    expect(notices, [Anime4KNotice.restoreOnly]);
    expect(player.shaders, isNotEmpty);
    expect(control.state, Anime4KState.restore);
    expect(isolation.tryAcquirePreview(), isNull);
    player.decoder = 'no';
    await sample(2, 0);
    expect(notices.last, Anime4KNotice.noGpu);
    expect(control.state, Anime4KState.unavailable);
    expect(player.shaders, isEmpty);
    expect(checks.hasListener, isTrue);
    await player.release.single();
    expect(checks.hasListener, isFalse);
    lease.release();
    final music = isolation.tryAcquirePreview();
    expect(music, isNotNull);
    music!.release();
  });

  test('mpv comma readback survives window to fullscreen and reset', () async {
    player.commaReadback = true;
    player.data.change(hd);
    display = const Size(878, 494);
    await apply(EpisodeAnime4K.high);
    expect(notices, [Anime4KNotice.restoreOnly]);
    expect(player.shaders, endsWith('Restore_CNN_Soft_M.glsl'));
    expect(video.sizes, isEmpty);
    display = const Size(1920, 1080);
    final next = video.changes.stream.first;
    await sample(2, 0);
    expect(await next.timeout(const Duration(seconds: 3)), (1920, 1080));
    expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
    expect(notices, isNot(contains(Anime4KNotice.unavailable)));
    await sample(4, 0);
    expect(player.writes.where((k) => k == 'glsl-shaders'), hasLength(2));
    player.decoder = 'no';
    await sample(6, 0);
    expect(player.shaders, isEmpty);
    expect(video.sizes.last, (null, null));
  });

  test('comma readback retains the full 1080p to 4K chain', () async {
    player.commaReadback = true;
    await apply(EpisodeAnime4K.high);
    expect(video.sizes, [(3840, 2160)]);
    expect(notices, isEmpty);
    expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
    final original = player.shaders;
    player.reject = true;
    display = const Size(1920, 1080);
    player.onShaderWrite = () => player.reject = false;
    await sample(2, 0);
    await pumpEventQueue();
    expect(original, isNotEmpty);
    expect(notices, contains(Anime4KNotice.unavailable));
    expect(player.shaders, isEmpty);
  });

  test('reordered comma lists are foreign and must never be cleared', () async {
    player.commaReadback = true;
    await apply(EpisodeAnime4K.high);
    final reversed = player.shaders
        .split(Platform.isWindows ? ';' : ':')
        .reversed
        .join(',');
    player.shaders = reversed;
    display = const Size(1920, 1080);
    await sample(2, 0);
    await pumpEventQueue();
    expect(notices, contains(Anime4KNotice.unavailable));
    expect(player.shaders, reversed);
    expect(player.writes.where((k) => k == 'glsl-shaders'), hasLength(1));
  });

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
    'same-resolution server switches recover only after acceleration returns',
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
      final writes = player.writes.length;
      player.data.change(const VideoParams());
      await pumpEventQueue();
      player.data.change(fullHD);
      await sample(6, 0);
      expect(player.writes, hasLength(writes));
      expect(notices, [Anime4KNotice.noGpu]);
      final recovered = video.changes.stream.first;
      player.decoder = 'd3d11va-copy';
      await sample(8, 0);
      expect(await recovered.timeout(const Duration(seconds: 2)), (3840, 2160));
      expect(player.shaders, isNotEmpty);
      expect(video.sizes, hasLength(3));
      await player.release.single();
      expect(checks.hasListener, isFalse);
    },
  );

  test('queued checks do not consume the texture deadline', () async {
    final logs = <String>[];
    final sub = logger.onRecord.listen((e) => logs.add(e.message));
    addTearDown(sub.cancel);
    await apply(EpisodeAnime4K.high);
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    for (var i = 0; i < 5; i++) {
      checks.add(null);
    }
    await pumpEventQueue();
    clock.elapsed = const Duration(milliseconds: 7999);
    await sample(2, 0);
    expect(player.shaders, isNotEmpty);
    expect(logs, contains(contains('actual=1920.0x1080.0 elapsedMs=7999 state=waiting')));
    clock.elapsed = const Duration(seconds: 8);
    await sample(4, 0);
    expect(logs, contains(contains('expected=3840x2160 actual=1920.0x1080.0 elapsedMs=8000 state=timeout')));
    expect(player.shaders, isEmpty);
    expect(video.sizes.last, (null, null));
    expect(notices, [Anime4KNotice.unavailable]);
    expect(checks.hasListener, isFalse);
  });

  test('a live deferred texture keeps filtering and later reaches UHD', () async {
    final control = Anime4KControl();
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.high, deferred: true, control: control);
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    await sample(2, 0);
    clock.elapsed = const Duration(milliseconds: 7999);
    await sample(4, 0);
    expect(player.shaders, isNotEmpty);
    expect(checks.hasListener, isTrue);
    expect(control.state, Anime4KState.waiting);
    video.rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
    await sample(6, 0);
    expect(control.state, Anime4KState.upscale);
    expect(clock.isRunning, isFalse);
    expect(notices, isEmpty);
  });

  test('resizing the window cannot suppress a pending texture deadline', () async {
    final view = EpisodeViewport();
    view.report(const Size(3840, 2160), 1, BoxFit.contain);
    video.confirmSize = false;
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    await apply(EpisodeAnime4K.high, deferred: true, viewport: view);
    expect(video.sizes, [(3840, 2160)]);
    // A stream of resize events keeps the 240 ms debounce pending. Its
    // next target must not hide a timeout on the current request.
    view.report(const Size(3200, 1800), 1, BoxFit.contain);
    clock.elapsed = const Duration(milliseconds: 7999);
    await sample(2, 0);
    expect(player.shaders, isNotEmpty);
    view.report(const Size(3008, 1692), 1, BoxFit.contain);
    clock.elapsed = const Duration(seconds: 8);
    await sample(4, 0);
    expect(video.sizes, [(3840, 2160), (null, null)]);
    expect(checks.hasListener, isFalse);
    expect(view.onChanged, isNull);
    expect(clock.isRunning, isFalse);
    expect(notices, [Anime4KNotice.unavailable]);
  });

  test('a budget refusal never extends the texture deadline', () async {
    await apply(EpisodeAnime4K.high, deferred: true);
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    await sample(2, 0);
    clock.elapsed = const Duration(seconds: 8);
    await sample(4, 0);
    expect(video.sizes, [(3840, 2160), (null, null)]);
    expect(player.shaders, isEmpty);
    expect(notices, [Anime4KNotice.unavailable]);
    expect(checks.hasListener, isFalse);
    expect(clock.isRunning, isFalse);
  });

  test('the timer expires even if periodic checks stop', () async {
    await attachEpisodeAnime4K(
      player, video, EpisodeAnime4K.high,
      displaySize: () => display,
      checks: checks.stream,
      readOutput: (_) => video.status(deferred: true),
      textureTimeout: const Duration(milliseconds: 60),
      onNotice: notices.add,
    );
    video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
    await video.changes.stream.first.timeout(const Duration(seconds: 2));
    await pumpEventQueue();
    expect(video.sizes.last, (null, null));
    expect(checks.hasListener, isFalse);
    expect(notices, [Anime4KNotice.unavailable]);
  });

  for (final deferred in [false, true]) {
    test('moving audio without new video frames stops filters (deferred=$deferred)', () async {
      await apply(EpisodeAnime4K.high, deferred: deferred);
      if (deferred) video.rect.value = const Rect.fromLTWH(0, 0, 1920, 1080);
      await sample(2, 0);
      await sample(4, 0, newFrame: false);
      expect(player.shaders, isNotEmpty);
      await sample(6, 0, newFrame: false);
      expect(player.shaders, isEmpty);
      expect(video.sizes.last, (null, null));
      expect(notices, [Anime4KNotice.performance]);
      expect(checks.hasListener, isFalse);
    });
  }

  test('pause, buffering, seeks and new textures reset the frame signal', () async {
    await apply(EpisodeAnime4K.high);
    await sample(2, 0);
    await sample(4, 0, newFrame: false);
    await sample(6, 0, playing: false, newFrame: false);
    await sample(8, 0, newFrame: false);
    await sample(10, 0, buffering: true, newFrame: false);
    await sample(12, 0, newFrame: false);
    await sample(14, 0, newFrame: false);
    video.texture++;
    await sample(16, 0, newFrame: false);
    await sample(18, 0, newFrame: false);
    await sample(40, 0, newFrame: false);
    await sample(42, 0, newFrame: false);
    await sample(44, 0);
    expect(player.shaders, isNotEmpty);
    expect(notices, isEmpty);
  });

  test('hardware decoding alone does not enable shaders', () async {
    video.gpu = false;
    final control = Anime4KControl();
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.high, control: control);
    expect(control.reason, Anime4KNotice.noGpu);
    expect(video.sizes, isEmpty);
    expect(player.writes, isEmpty);
    expect(checks.hasListener, isTrue);
    expect(notices, [Anime4KNotice.noGpu]);
    await player.release.single();
  });

  test('renderer loss restores the source even with an accelerated decoder', () async {
    await apply(EpisodeAnime4K.high);
    expect(player.shaders, isNotEmpty);
    video.gpu = false;
    await sample(2, 0);
    expect(video.sizes.last, (null, null));
    expect(player.shaders, isEmpty);
    expect(notices, [Anime4KNotice.noGpu]);
    player.decoder = 'no';
    video.gpu = true;
    await sample(4, 0);
    expect(player.shaders, isEmpty);
    player.decoder = 'd3d11va-copy';
    final ready = video.changes.stream.first;
    player.data.change(fullHD);
    expect(await ready.timeout(const Duration(seconds: 2)), (3840, 2160));
    await player.release.single();
    expect(checks.hasListener, isFalse);
  });

  test('Vanguard protection still wins during a server change', () async {
    final guard = ValueNotifier(false);
    final control = Anime4KControl(blocked: () => guard.value, blockChanges: guard);
    addTearDown(guard.dispose);
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.high, control: control);
    player.decoder = 'none';
    await sample(2, 0);
    expect(control.status.mode, Anime4KMode.noGpu);
    guard.value = true;
    player.decoder = 'd3d11va-copy';
    await sample(4, 0);
    expect(control.reason, Anime4KNotice.vanguard);
    expect(player.shaders, isEmpty);
    expect(checks.hasListener, isFalse);
    await player.release.single();
  });

  test('GPU output ABI keeps the frame and budget flag separate', () {
    for (final value in [-1, 0, 1]) {
      expect(VideoOutputStatus.decode(42, value), isNull);
    }
    expect(VideoOutputStatus.decode(0, 32), isNull);
    expect(VideoOutputStatus.decode(42, 2)!.delivered, 0);
    expect(VideoOutputStatus.decode(42, 100)!.budgetLimited, isFalse);
    final snapshot = VideoOutputStatus.decode(42, 101)!;
    expect(snapshot.id, 42);
    expect(snapshot.delivered, 49);
    expect(snapshot.budgetLimited, isTrue);
  });

  test('a late texture is accepted and stops the deadline', () async {
    final logs = <String>[];
    final sub = logger.onRecord.listen((e) => logs.add(e.message));
    addTearDown(sub.cancel);
    video.confirmSize = false;
    await apply(EpisodeAnime4K.high);
    clock.elapsed = const Duration(seconds: 5);
    await sample(2, 0);
    expect(logs, contains(contains('actual=null elapsedMs=5000 state=waiting')));
    clock.elapsed = const Duration(seconds: 7);
    video.rect.value = const Rect.fromLTWH(0, 0, 3840, 2160);
    expect(clock.isRunning, isFalse);
    await sample(4, 0);
    expect(clock.isRunning, isFalse);
    expect(logs, contains(contains('actual=3840.0x2160.0 elapsedMs=7000 state=ready')));
    await sample(6, 0);
    expect(logs.where((line) => line.contains('state=ready')), hasLength(1));
    expect(player.shaders, isNotEmpty);
    expect(notices, isEmpty);
  });

  test('a new size gets its own timeout and reports a missing texture', () async {
    await apply(EpisodeAnime4K.high, timeout: const Duration(seconds: 3));
    clock.elapsed = const Duration(seconds: 6);
    final changed = video.changes.stream.first;
    player.data.change(hd);
    await changed;
    await pumpEventQueue();
    expect(clock.elapsed, Duration.zero);
    video.rect.value = null;
    await sample(2, 0);
    expect(notices, isEmpty);
    clock.elapsed = const Duration(seconds: 3);
    await sample(4, 0);
    expect(notices, [Anime4KNotice.unavailable]);
    expect(video.sizes.last, (null, null));
    expect(clock.isRunning, isFalse);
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

  const yuv = VideoParams(dw: 1280, dh: 720, pixelformat: 'yuv420p');
  Anime4KPlan detailPlan({
    VideoParams params = yuv,
    VideoSize? output = (width: 1920, height: 1080),
    EpisodeVideoDetail detail = EpisodeVideoDetail.adaptive,
    EpisodeAnime4K level = EpisodeAnime4K.high,
    double? fps = 24,
    bool compressed = false,
  }) {
    return planAnime4K(
      input: (width: 1280, height: 720),
      output: output,
      level: level,
      params: params,
      compressed: compressed,
      detail: detail,
      effectiveFps: fps,
    );
  }

  test('optional shaders are packaged for the mpv hooks they require', () async {
    for (final entry in {
      'CfL_Lite': 'CHROMA',
      'ArtCNN_C4F16': 'LUMA',
      'SSIM_Downscale': 'POSTKERNEL',
      'CAS': 'SCALED',
    }.entries) {
      final source = await rootBundle.loadString('assets/anime4k/${entry.key}.glsl');
      expect(source, contains('//!HOOK ${entry.value}'));
      expect(source, isNot(contains('//!COMPUTE')));
      if (entry.key == 'CAS') expect(source, isNot(contains('//!WIDTH')));
    }
    expect(EpisodeVideoDetail.fromSetting('unknown'), EpisodeVideoDetail.standard);
    expect(EpisodeVideoDetail.fromSetting('adaptive'), EpisodeVideoDetail.adaptive);
  });

  test('CfL recognises 4:2:0 surfaces only and can run without upscaling', () {
    final p010 = detailPlan(
      params: const VideoParams(pixelformat: 'd3d11', hwPixelformat: 'p010le'),
      output: null,
    );
    expect(p010.cfl, isTrue);
    expect(p010.deband, isFalse);
    expect(p010.finish, VideoFinish.none);
    expect(anime4KShaders(p010).first, 'CfL_Lite.glsl');
    for (final format in ['yuv444p', 'yuv422p', 'rgb24', 'unknown']) {
      expect(detailPlan(params: VideoParams(pixelformat: format)).cfl, isFalse);
    }
    final chroma = detailPlan(detail: EpisodeVideoDetail.chroma);
    expect(chroma.cfl, isTrue);
    expect(chroma.finish, VideoFinish.none);
  });

  test('SSIM corrects a reduction and CAS only sharpens exact 2x', () {
    final partial = detailPlan(detail: EpisodeVideoDetail.perceptual);
    expect(anime4KShaders(partial).last, 'SSIM_Downscale.glsl');
    expect(anime4KShaders(partial), isNot(contains('CAS.glsl')));
    expect(anime4KOptions(partial)['dscale'], 'mitchell');
    final exact = detailPlan(
      detail: EpisodeVideoDetail.perceptual,
      output: (width: 2560, height: 1440),
    );
    expect(exact.cfl, isFalse);
    expect(anime4KShaders(exact).last, 'CAS.glsl');
    expect(anime4KShaders(exact), isNot(contains('SSIM_Downscale.glsl')));
    expect(anime4KOptions(exact)['dscale'], 'catmull_rom');
  });

  test('adaptive keeps only CfL at 1.5x and adds CAS at 2x', () {
    final partial = detailPlan();
    expect(partial.cfl, isTrue);
    expect(partial.finish, VideoFinish.none);
    expect(anime4KOptions(partial)['dscale'], 'catmull_rom');
    final exact = detailPlan(output: (width: 2560, height: 1440));
    expect(exact.cfl, isTrue);
    expect(exact.finish, VideoFinish.cas);
    expect(exact.matchesPasses('EriCAS'), isFalse);
    expect(exact.matchesPasses('EriCfL (Upscaling Chroma) EriCAS'), isTrue);
  });

  test('ArtCNN is exclusive and needs strictly more than 1.3x on each axis', () {
    Anime4KPlan art(VideoSize? out) =>
        detailPlan(output: out, detail: EpisodeVideoDetail.artCnn);
    expect(art(null).artCnn, isFalse);
    expect(art((width: 1664, height: 937)).artCnn, isFalse);
    expect(art((width: 1665, height: 936)).artCnn, isFalse);
    final eligible = art((width: 1665, height: 937));
    expect(anime4KShaders(eligible), ['ArtCNN_C4F16.glsl']);
    expect(eligible.matchesPasses('ArtCNN C4F16 (Conv2D)'), isFalse);
    expect(eligible.matchesPasses('ArtCNN C4F16 (Depth-To-Space)'), isTrue);
  });

  test('extra detail never overrides budget, geometry or source guards', () {
    for (final plan in [
      detailPlan(detail: EpisodeVideoDetail.standard),
      detailPlan(level: EpisodeAnime4K.balanced),
      detailPlan(params: const VideoParams(pixelformat: 'nv12', gamma: 'hlg')),
      detailPlan(params: const VideoParams(pixelformat: 'nv12', rotate: 90)),
      detailPlan(params: const VideoParams(pixelformat: 'nv12', w: 1440)),
      detailPlan(params: hd),
      detailPlan(output: (width: 3840, height: 2160)),
      detailPlan(compressed: true),
      detailPlan(fps: null),
      detailPlan(fps: 48),
    ]) {
      expect(plan.enhanced, isFalse);
    }
  });

  test('sustained pressure removes detail before lowering the base profile',
      () async {
    display = const Size(1920, 1080);
    player.data.change(yuv);
    player.props.addAll({
      'container-fps': '24',
      'dscale': 'bilinear',
      'vo-passes': '{"fresh":[{"desc":"EriSSIM (contrast)","avg":32000000}]}',
    });
    await apply(EpisodeAnime4K.high, detail: EpisodeVideoDetail.perceptual);
    expect(player.shaders, endsWith('SSIM_Downscale.glsl'));
    expect(player.props['dscale'], 'mitchell');
    await sample(2, 0);
    await sample(4, 0);
    expect(notices, isEmpty);
    await sample(6, 0);
    await qualityReduced.future.timeout(const Duration(seconds: 3));
    expect(player.props['dscale'], 'catmull_rom');
    expect(player.shaders, isNot(contains('CfL')));
    expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
    player.props['vo-passes'] = '{"fresh":[{"avg":5000000}]}';
    await sample(8, 0);
    expect(video.sizes, [(1920, 1080)]);
    expect(notices, [Anime4KNotice.reduced]);
  });

  test('inactive GPU hooks revert once without changing the texture', () async {
    player.data.change(yuv);
    player.props.addAll({
      'container-fps': '24',
      'vo-passes': '{"fresh":[{"desc":"output","avg":3000000}]}',
    });
    await apply(EpisodeAnime4K.high, detail: EpisodeVideoDetail.artCnn);
    expect(player.shaders, endsWith('ArtCNN_C4F16.glsl'));
    await sample(2, 0);
    await sample(4, 0, buffering: true);
    await sample(6, 0);
    expect(notices, isEmpty);
    await sample(8, 0);
    await qualityReduced.future.timeout(const Duration(seconds: 3));
    await sample(10, 0);
    expect(player.shaders, endsWith('Upscale_CNN_x2_M.glsl'));
    expect(video.sizes, [(2560, 1440)]);
    expect(player.writes.where((key) => key == 'glsl-shaders'), hasLength(2));
  });

  test('a rejected optional chain retries the normal profile only once', () async {
    player.data.change(yuv);
    player.props['container-fps'] = '24';
    player.reject = true;
    player.onShaderWrite = () => player.reject = false;
    await apply(EpisodeAnime4K.ultra, detail: EpisodeVideoDetail.adaptive);
    expect(player.shaders, endsWith('Upscale_CNN_x2_L.glsl'));
    expect(player.writes.where((key) => key == 'glsl-shaders'), hasLength(2));
    expect(video.sizes, [(2560, 1440)]);
    expect(notices, [Anime4KNotice.reduced]);
  });

  test('overloaded ArtCNN drops to Balanced without stacking models', () async {
    player.data.change(yuv);
    player.props['container-fps'] = '24';
    await apply(EpisodeAnime4K.ultra, detail: EpisodeVideoDetail.artCnn);
    await sample(2, 0);
    await sample(4, 5);
    await sample(6, 10);
    await qualityReduced.future.timeout(const Duration(seconds: 3));
    expect(player.shaders, isNot(contains('ArtCNN')));
    expect(player.shaders, endsWith('Upscale_CNN_x2_S.glsl'));
    expect(video.sizes, [(2560, 1440)]);
  });

  const sd = VideoParams(
    w: 568,
    h: 320,
    dw: 568,
    dh: 320,
    colormatrix: 'bt.601',
    colorlevels: 'limited',
    pixelformat: 'yuv420p',
  );

  void prepareSd() {
    player.data.change(sd);
    player.props['container-fps'] = '24';
    display = const Size(1920, 1080);
  }

  test('quick toggle and comparison share a paused Ultra SD session and guard', () async {
    prepareSd();
    var blocked = false;
    final control = Anime4KControl(blocked: () => blocked);
    addTearDown(control.dispose);
    final view = EpisodeViewport()..report(display!, 1, BoxFit.contain);
    player.data.state = player.state.copyWith(
      position: const Duration(seconds: 10),
      playing: false,
    );
    await apply(EpisodeAnime4K.ultraSd, control: control, viewport: view);
    final filters = player.shaders;
    expect(filters, contains('Eri_Clean.glsl'));
    expect(view.comparison.value?.effect, 'Anime4K 4×');
    expect(control.state, Anime4KState.upscale);
    view.compare();
    await pumpEventQueue();
    expect(view.showingOriginal, isTrue);
    expect(control.state, Anime4KState.off);
    expect(player.shaders, isEmpty);
    await control.toggle();
    expect(view.showingOriginal, isFalse);
    expect(player.shaders, filters);
    expect(video.sizes, [(1917, 1080)]);
    expect(player.state.playing, isFalse);
    expect(player.state.position, const Duration(seconds: 10));
    await control.toggle();
    blocked = true;
    view.compare();
    await pumpEventQueue();
    expect(control.reason, Anime4KNotice.vanguard);
    expect(view.showingOriginal, isTrue);
    expect(player.shaders, isEmpty);
    await player.release.single();
    expect(view.onQuickCompare, isNull);
  });

  test(
    '320p to 1080p uses two distinct CNNs but allocates only the display texture',
    () async {
      prepareSd();
      await apply(EpisodeAnime4K.ultraSd, detail: EpisodeVideoDetail.artCnn);
      expect(video.sizes, [(1917, 1080)]);
      final files = player.shaders
          .split(Platform.isWindows ? ';' : ':')
          .map(p.basename);
      expect(
        files,
        containsAllInOrder([
          endsWith('Eri_Clean.glsl'),
          endsWith('Eri_AA.glsl'),
          'Anime4K_Clamp_Highlights.glsl',
          'Anime4K_Restore_CNN_Soft_M.glsl',
          'Anime4K_Upscale_CNN_x2_M.glsl',
          'Anime4K_Upscale_CNN_x2_S.glsl',
          endsWith('CAS.glsl'),
        ]),
      );
      expect(player.readbacks, 1);
      await sample(2, 0);
      await sample(4, 0);
      expect(player.readbacks, 1);
      expect(video.sizes, hasLength(1));
    },
  );

  test('releasing the player never waits on a queued native screenshot', () async {
    prepareSd();
    final pending = player.pendingFrame = Completer<Uint8List?>();
    final view = EpisodeViewport()..report(display!, 1, BoxFit.contain);
    final started = apply(EpisodeAnime4K.ultraSd, viewport: view);
    await pumpEventQueue();
    expect(player.readbacks, 1);
    player.disposed = true;
    await player.release.single().timeout(const Duration(milliseconds: 500));
    await started;
    expect(pending.isCompleted, isFalse);
    pending.completeError(StateError('Native player disposed'));
    await pumpEventQueue();
    expect(player.writes, isEmpty);
    expect(view.comparison.value, isNull);
  });

  test('HLS remeasures after switching dimensions and returning from HDR', () async {
    prepareSd();
    final pixels = Uint8List(568 * 320 * 4);
    for (var i = 0; i < 568 * 320; i++) {
      final y = 14 + (i ~/ 568) * 2 ~/ 3 + (i % 568 ~/ 8 % 2) * 8;
      pixels.fillRange(i * 4, i * 4 + 3, y);
    }
    player.frame = pixels;
    await apply(EpisodeAnime4K.ultraSd);
    expect(player.shaders, contains('Upscale_Denoise_CNN_x2_M.glsl'));
    expect(player.readbacks, 1);
    player.frame = null;
    const nextSd = VideoParams(dw: 640, dh: 360);
    final resized = video.changes.stream.firstWhere((r) => r.$1 != null);
    player.data.change(nextSd);
    expect(await resized.timeout(const Duration(seconds: 3)), (1920, 1080));
    expect(player.readbacks, 2);
    expect(player.shaders, isNot(contains('Upscale_Denoise')));
    final reset = video.changes.stream.first;
    player.data.change(const VideoParams(dw: 640, dh: 360, gamma: 'pq'));
    expect(await reset.timeout(const Duration(seconds: 3)), (null, null));
    final sdr = video.changes.stream.first;
    player.data.change(nextSd);
    expect(await sdr.timeout(const Duration(seconds: 3)), (1920, 1080));
    await sample(2, 0);
    expect(player.readbacks, 3);
  });

  test('late frame rate metadata enables SD restoration without a resize', () async {
    prepareSd();
    player.props.remove('container-fps');
    await apply(EpisodeAnime4K.ultraSd);
    expect(player.readbacks, 0);
    expect(video.sizes, [(1136, 640)]);
    final next = video.changes.stream.firstWhere((r) => r.$1 != null);
    player.props['container-fps'] = '24';
    await sample(2, 0);
    expect(await next.timeout(const Duration(seconds: 3)), (1917, 1080));
    expect(player.readbacks, 1);
    await sample(4, 0);
    expect(player.readbacks, 1);
  });

  test('custom native-size playback stays native at higher frame rates', () async {
    prepareSd();
    player.props['container-fps'] = '60';
    await apply(
      EpisodeAnime4K.custom,
      settings: RestorationSettings.fromSetting({'maxScale': 1}),
    );
    expect(video.sizes, isEmpty);
    expect(player.shaders, isNot(contains('Upscale_')));
    expect(notices, isNot(contains(Anime4KNotice.restoreOnly)));
  });

  test('a fallback never reactivates disabled custom filters', () async {
    prepareSd();
    player.props['container-fps'] = '60';
    final view = EpisodeViewport()..report(display!, 1, BoxFit.contain);
    await apply(
      EpisodeAnime4K.custom,
      viewport: view,
      settings: RestorationSettings.fromSetting({
        'maxScale': 1,
        'restore': false,
        'clamp': false,
        'deband': false,
      }),
    );
    expect(player.shaders, isEmpty);
    expect(player.writes, isEmpty);
    expect(view.comparison.value, isNull);
    expect(video.sizes, isEmpty);
  });

  test('exactly 2.4x keeps the 2x limit and never runs a second CNN', () async {
    prepareSd();
    display = const Size(1364, 768);
    await apply(EpisodeAnime4K.ultraSd);
    expect(video.sizes, [(1136, 640)]);
    expect(player.shaders, isNot(contains('Upscale_CNN_x2_S.glsl')));
  });

  test(
    'unknown cadence, high rate and HD inputs keep the established 2x cap',
    () async {
      prepareSd();
      player.props['container-fps'] = '';
      await apply(EpisodeAnime4K.ultraSd);
      expect(video.sizes, [(1136, 640)]);
      expect(player.readbacks, 0);
      expect(player.shaders, isNot(contains('Eri_')));
      final next = video.changes.stream.first;
      player.props['container-fps'] = '24';
      player.data.change(hd);
      expect(await next.timeout(const Duration(seconds: 3)), (1920, 1080));
      expect(player.shaders, isNot(contains('Eri_')));
      expect(EpisodeAnime4K.ultraSd.limitFor(24, 2), EpisodeAnime4K.balanced);
    },
  );

  test(
    'two expensive intervals remove the second CNN and comparison retains the reduced ceiling',
    () async {
      prepareSd();
      final view = EpisodeViewport()..report(display!, 1, BoxFit.contain);
      player.props['vo-passes'] = '{"fresh":[{"avg":34000000}]}';
      await apply(EpisodeAnime4K.ultraSd, viewport: view);
      expect(view.comparison.value?.effect, 'Anime4K 4×');
      await sample(2, 1);
      expect(view.comparison.value?.renderMs, closeTo(34, .001));
      expect(view.comparison.value?.dropped, 1);
      await sample(4, 1);
      await sample(6, 1);
      await qualityReduced.future.timeout(const Duration(seconds: 3));
      expect(video.sizes.last, (1136, 640));
      expect(player.shaders, isNot(contains('Upscale_CNN_x2_S.glsl')));
      expect(view.comparison.value?.effect, 'Anime4K 2×');
      final before = video.changes.stream.first;
      view.compare();
      expect(await before.timeout(const Duration(seconds: 2)), (null, null));
      expect(view.showingOriginal, isTrue);
      expect(player.shaders, isEmpty);
      await sample(8, 22);
      expect(player.shaders, isEmpty);
      final after = video.changes.stream.first;
      view.compare();
      expect(await after.timeout(const Duration(seconds: 2)), (1136, 640));
      expect(player.shaders, isNot(contains('Upscale_CNN_x2_S.glsl')));
      await player.release.single();
      expect(view.comparison.value, isNull);
      expect(view.onCompare, isNull);
    },
  );

  test(
    'manual color and CAS are applied with bounded constants, ignoring auto detection',
    () async {
      prepareSd();
      await apply(
        EpisodeAnime4K.custom,
        settings: RestorationSettings.fromSetting({
          'automatic': false,
          'black': 4,
          'temperature': -2,
          'gamma': 5,
          'contrast': 10,
          'vibrance': 12,
          'matrix': 'sdToHd',
          'antiAlias': 0,
          'deblock': 0,
          'chroma': 0,
          'restore': false,
          'clamp': false,
          'cas': 31,
          'deband': false,
          'maxScale': 1,
        }),
      );
      expect(player.readbacks, 0);
      expect(video.sizes, isEmpty);
      final paths = player.shaders.split(Platform.isWindows ? ';' : ':');
      expect(paths, hasLength(2));
      final color = await File(paths.first).readAsString();
      for (final entry in [
        'BLACK 0.040',
        'TEMPERATURE -0.020',
        'GAMMA 1.050',
        'CONTRAST 1.100',
        'VIBRANCE 0.120',
        'MATRIX 1',
      ]) {
        expect(color, contains('#define ERI_$entry'));
      }
      expect(
        await File(paths.last).readAsString(),
        contains('#define ERI_CAS 0.310'),
      );
      expect(player.writes, isNot(contains('deband')));
    },
  );

  test(
    'comparison removes only our temporal filter and restores the same configuration',
    () async {
      prepareSd();
      player.props['vf'] = '';
      final view = EpisodeViewport()..report(display!, 1, BoxFit.contain);
      await apply(
        EpisodeAnime4K.custom,
        viewport: view,
        settings: RestorationSettings.fromSetting({
          'temporal': true,
          'maxScale': 2,
        }),
      );
      expect(player.props['vf'], contains('atadenoise='));
      expect(player.props['vf'], contains('s=5'));
      final before = video.changes.stream.first;
      view.compare();
      await before.timeout(const Duration(seconds: 2));
      expect(player.commands.last, ['vf', 'remove', '@sameeri-restoration']);
      expect(player.props['vf'], isEmpty);
      final after = video.changes.stream.first;
      view.compare();
      await after.timeout(const Duration(seconds: 2));
      expect(player.props['vf'], contains('atadenoise='));
      expect(player.readbacks, 1);
      player.props['vf'] = '@external:scale=w=1234';
      await player.release.single();
      expect(player.props['vf'], '@external:scale=w=1234');
    },
  );

  test('compatibility change interrupts a pending sample before enabling AI', () async {
    prepareSd();
    final pending = player.pendingFrame = Completer<Uint8List?>();
    final guard = ValueNotifier(false);
    final control = Anime4KControl(blocked: () => guard.value, blockChanges: guard);
    addTearDown(guard.dispose);
    addTearDown(control.dispose);
    final started = apply(EpisodeAnime4K.remaster, control: control);
    await pumpEventQueue();
    expect(player.readbacks, 1);
    guard.value = true;
    await started.timeout(const Duration(milliseconds: 500));
    pending.complete(null);
    await pumpEventQueue();
    expect(control.reason, Anime4KNotice.vanguard);
    expect(player.commands, isEmpty);
    expect(video.sizes, isEmpty);
  });

  test('compatibility change retires active AI without polling or restarting', () async {
    prepareSd();
    player.props['vf'] = '';
    final guard = ValueNotifier(false);
    final control = Anime4KControl(blocked: () => guard.value, blockChanges: guard);
    addTearDown(guard.dispose);
    addTearDown(control.dispose);
    await apply(EpisodeAnime4K.remaster, control: control);
    expect(player.props['vf'], contains('vapoursynth'));
    final reset = video.changes.stream.first;
    guard.value = true;
    await reset.timeout(const Duration(seconds: 2));
    await pumpEventQueue();
    expect(player.props['vf'], isEmpty);
    expect(player.shaders, isEmpty);
    expect(control.reason, Anime4KNotice.vanguard);
    expect(checks.hasListener, isFalse);
    guard.value = false;
    await control.toggle();
    expect(player.commands.where((c) => c[1] == 'add'), hasLength(1));
  });

  test('a lost temporal filter is detected even when video size is unchanged', () async {
    prepareSd();
    player.props['vf'] = '';
    await apply(
      EpisodeAnime4K.custom,
      settings: RestorationSettings.fromSetting({'temporal': true}),
    );
    expect(player.props['vf'], contains('atadenoise'));
    player.props['vf'] = '@external:hflip';
    await sample(2, 0);
    expect(notices, isNot(contains(Anime4KNotice.temporalFallback)));
    await sample(4, 0);
    expect(notices, contains(Anime4KNotice.temporalFallback));
    expect(player.props['vf'], '@external:hflip');
    expect(player.commands, hasLength(1));
  });

  test('a libmpv build without atadenoise keeps spatial cleanup', () async {
    prepareSd();
    player.props['vf'] = '';
    player.rejected.add('vf');
    await apply(
      EpisodeAnime4K.custom,
      settings: RestorationSettings.fromSetting({'temporal': true}),
    );
    expect(player.props['vf'], isEmpty);
    expect(notices, contains(Anime4KNotice.temporalFallback));
    expect(player.shaders, contains('Eri_Clean.glsl'));
    expect(player.shaders, contains('Upscale_CNN_x2_S.glsl'));
    await sample(2, 0);
    expect(player.commands.where((c) => c[1] == 'add'), hasLength(1));
  });

  test('a pre-existing video filter survives the temporal fallback', () async {
    prepareSd();
    player.props['vf'] = '@external:hflip';
    await apply(
      EpisodeAnime4K.custom,
      settings: RestorationSettings.fromSetting({'temporal': true}),
    );
    expect(player.commands, isEmpty);
    expect(player.props['vf'], '@external:hflip');
    expect(player.shaders, contains('Eri_Clean.glsl'));
    expect(notices, contains(Anime4KNotice.temporalFallback));
  });

  test(
    'unavailable AI backend is detected even when mpv kept the filter label',
    () async {
      prepareSd();
      player.props.addAll({
        'vf': '',
        'video-out-params/w': '568',
        'video-out-params/h': '320',
      });
      await apply(EpisodeAnime4K.remaster);
      expect(player.props['vf'], contains('vapoursynth=file=%'));
      expect(
        player.props['vf'],
        contains('buffered-frames=5:concurrent-frames=2:'
            'user-data=animeVideoV2-2-170m-limited-balanced'),
      );
      expect(player.shaders, isNot(contains('CNN')));
      await sample(2, 0);
      expect(player.shaders, isNot(contains('CNN')));
      await sample(4, 0);
      await modelFallback.future.timeout(const Duration(seconds: 3));
      expect(player.props['vf'], isEmpty);
      expect(notices, contains(Anime4KNotice.modelFallback));
      expect(player.shaders, contains('Upscale_CNN_x2_S.glsl'));
      await sample(6, 0);
      expect(player.commands.where((c) => c[1] == 'add'), hasLength(1));
    },
  );

  test(
    'CUGAN owns the neural pass until a change to HDR removes the entire graph',
    () async {
      prepareSd();
      player.props.addAll({
        'vf': '',
        'video-out-params/w': '2272',
        'video-out-params/h': '1280',
      });
      await apply(
        EpisodeAnime4K.remaster,
        settings: RestorationSettings.fromSetting({
          'model': 'cugan',
          'remasterMode': 'quality',
        }),
      );
      expect(player.props['vf'], contains('user-data=cugan-4-170m-limited-quality'));
      for (final n in [2, 4, 6]) {
        await sample(n, 0);
      }
      expect(player.shaders, isNot(contains('CNN')));
      final reset = video.changes.stream.first;
      player.data.change(const VideoParams(dw: 568, dh: 320, gamma: 'pq'));
      await reset.timeout(const Duration(seconds: 2));
      expect(player.props['vf'], isEmpty);
      expect(player.shaders, isEmpty);
    },
  );
}
