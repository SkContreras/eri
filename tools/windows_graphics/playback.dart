// Release-only local experiment. Stage a silent test.mp4 beside the runner.
// No normal profile, network requests, real installer or game interaction.
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:hive_flutter/adapters.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/services/media/episode_video_controller.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/video_output_status.dart';
import 'package:jiruhub/services/media/windows_texture_probe.dart';
import 'package:jiruhub/services/windows_exit_binding.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/theme/artwork_colors.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/views/widgets/compatible_video.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

Future<void> main(List<String> args) async {
  final binding = WindowsExitBinding();
  final base = File(Platform.resolvedExecutable).parent;
  final log = File('${base.path}/playback.log')..writeAsStringSync('');
  final elapsed = Stopwatch()..start();
  void record(Object text) => log.writeAsStringSync(
    '${elapsed.elapsedMilliseconds} $text\n',
    mode: FileMode.append,
    flush: true,
  );
  final legacy = args.contains('--compatibility');
  final software = args.contains('--software');
  final checkColors = args.contains('--check-colors');
  final uhd = args.contains('--uhd');
  final guard = VanguardGuard.shared;
  int errors = 0;
  void checkpoint(String label) {
    final s = windowsVanguardServices();
    record(
      '$label vgk=${s.vgk.name} vgc=${s.vgc.name} '
      'restricted=${guard.protected} embedded=$embeddedYouTubeAvailable',
    );
    if ((!software || legacy) &&
        (s.vgk != ServiceState.running || s.vgc != ServiceState.running)) {
      throw StateError('Vanguard not confirmed at $label');
    }
    if (guard.blockNow != legacy || embeddedYouTubeAvailable == legacy) {
      throw StateError('Unexpected playback policy');
    }
  }

  final work = await Directory.systemTemp.createTemp('sameeri-playback-');
  final sub = logger.onRecord.listen((r) => record(r.message));
  FlutterError.onError = (error) {
    errors++;
    record('FlutterError ${error.exception.runtimeType}');
  };
  final sample = args.contains('--memory')
      ? ffi.DynamicLibrary.open('${base.path}/memory_probe.dll').lookupFunction<
          ffi.Pointer<Utf8> Function(),
          ffi.Pointer<Utf8> Function()
        >('memory_sample')
      : null;
  void measure(String phase) {
    if (sample != null) record('$phase ${sample().toDartString()}');
  }

  var passed = false;
  try {
    final preset = EpisodeAnime4K.values.byName(args.first);
    if (software &&
        (legacy ||
            args.contains('--hardware') ||
            preset != EpisodeAnime4K.off)) {
      throw ArgumentError('Use off --software for the standalone CPU test');
    }
    final clip = File('${base.path}/test.mp4');
    if (!clip.existsSync()) throw StateError('Missing silent clip');
    Hive.init(work.path);
    final settings = JiruHubStorage.settings = await Hive.openBox('probe');
    await settings.putAll({
      SettingKey.episodeRenderMode: software
          ? 'software'
          : args.contains('--hardware')
          ? 'hardware'
          : 'auto',
      SettingKey.episodeAnime4K: preset.name,
      if (legacy) SettingKey.windowsVanguardCompatibility: true,
      SettingKey.episodeRestoration: {
        'render4K': uhd,
        'automatic': false,
        'remasterMode': 'performance',
      },
    });
    guard.configureForPlayback(
      JiruHubStorage.getSetting(SettingKey.windowsVanguardCompatibility),
    );
    record(
      'preset=${preset.name} uhd=$uhd renderer=${Platform.environment["SAMEERI_WINDOWS_RENDERER"]}',
    );
    checkpoint('begin');
    if (Platform.isWindows) installWindowsTextureProbe();
    MediaKit.ensureInitialized();
    measure('start');
    final cycles = args.contains('--repeat') ? 4 : 1;
    for (var cycle = 1; cycle <= cycles; cycle++) {
      record('cycle=$cycle');
      final control = Anime4KControl(
        blocked: () => guard.blockNow,
        blockChanges: guard,
      );
      final viewport = EpisodeViewport();
      Player? owner;
      try {
        final player = owner = Player(
          configuration: const PlayerConfiguration(
            muted: true,
            protocolWhitelist: ['file'],
          ),
        );
        player.stream.error.listen((_) {
          errors++;
          record('mpv error');
        });
        final native = player.platform as NativePlayer;
        final video = createEpisodeVideoController(
          player,
          viewport: viewport,
          anime4K: control,
          onAnime4KNotice: (n) => record('notice=${n.name}'),
        );
        final screen = GlobalKey();
        final app = MaterialApp(
          home: Scaffold(
            body: CompatibleVideo(
              child: EpisodeVideoSurface(
                viewport: viewport,
                child: Video(
                  controller: video,
                  controls: null,
                  wakelock: false,
                  pauseUponEnteringBackgroundMode: false,
                ),
              ),
            ),
          ),
        );
        runApp(checkColors ? RepaintBoundary(key: screen, child: app) : app);
        await windowManager.ensureInitialized();
        await windowManager.setTitle('Sameeri · Prueba local · ${preset.name}');
        await windowManager.setSize(const Size(960, 540));
        await video.platform.future.timeout(const Duration(seconds: 10));
        await native.setProperty('ao', 'null');
        await player.open(Media(clip.uri.toString()));
        await video.waitUntilFirstFrameRendered.timeout(
          const Duration(seconds: 10),
        );
        checkpoint('first-frame');
        var verified = 0;
        var changes = 0;
        var frameChanges = 0;
        VideoOutputStatus? previous;
        final sizes = <int>{};
        var last = 0;
        final count = args.contains('--long') ? 30 : 12;
        for (var i = 0; i < count; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (i == count ~/ 2) checkpoint('playing');
          if (args.contains('--resize') && i % 3 == 1) {
            await windowManager.setSize(
              i.isOdd ? const Size(1040, 585) : const Size(960, 540),
            );
          }
          if (args.contains('--textures') && i < count - 5 && i.isEven) {
            final w = i % 4 == 0 ? 1280 : 1920;
            await video.setSize(width: w, height: w * 9 ~/ 16);
          }
          measure('play');
          final decoder = await native.getProperty('hwdec-current');
          final vf = await native.getProperty('vf');
          final shaders = await native.getProperty('glsl-shaders');
          final width =
              int.tryParse(await native.getProperty('video-out-params/w')) ?? 0;
          final neural =
              vf.contains('vapoursynth') &&
              width > (player.state.videoParams.w ?? width);
          final time = player.state.position.inMilliseconds;
          final drops = await native.getProperty('frame-drop-count');
          final decDrops = await native.getProperty('decoder-frame-drop-count');
          final rect = video.rect.value;
          final output = VideoOutputStatus.read(video);
          final delivered = output != null && output.delivered > 0;
          if (delivered &&
              (previous?.id != output.id ||
                  previous?.delivered != output.delivered)) {
            frameChanges++;
          }
          previous = output;
          if (rect != null && (legacy || software || delivered)) {
            sizes.add(rect.width.round());
          }
          final hardware =
              decoder.isNotEmpty && decoder != 'no' && decoder != 'none';
          final correct = legacy || software
              ? !hardware && output == null && shaders.isEmpty && vf.isEmpty
              : hardware &&
                    delivered &&
                    (preset == EpisodeAnime4K.off
                        ? shaders.isEmpty && vf.isEmpty
                        : control.active &&
                              (preset == EpisodeAnime4K.remaster
                                  ? neural
                                  : shaders.isNotEmpty) &&
                              (!uhd ||
                                  (rect?.width == 3840 &&
                                      rect?.height == 2160)));
          if (time > last) changes++;
          last = time;
          if (correct) {
            verified++;
          } else {
            verified = 0;
          }
          record(
            'timeMs=$time hw=$decoder vfWidth=$width neural=$neural '
            'shaders=${shaders.isNotEmpty} state=${control.state.name} '
            'surface=${rect?.width}x${rect?.height} drops=$drops '
            'texture=${output?.id} delivered=${output?.delivered} '
            'budgetLimited=${output?.budgetLimited} '
            'decoderDrops=$decDrops valid=$correct',
          );
        }
        if (verified < 4 || changes < count * .7 || last < count * 350) {
          throw StateError('Playback or requested filter not sustained');
        }
        if (!legacy && !software && frameChanges < count * .7) {
          throw StateError(
            'The playback clock advanced without new GPU frames',
          );
        }
        if (args.contains('--textures') && !sizes.containsAll([1280, 1920])) {
          throw StateError('Missing texture transition');
        }
        if (checkColors) {
          await binding.endOfFrame;
          await _verifyQuadrants(screen);
          record('colors=red,green,blue,white');
        }
        if (!legacy && preset != EpisodeAnime4K.off) {
          await player.pause();
          await control.toggle();
          if (control.state != Anime4KState.off ||
              (await native.getProperty('vf')).isNotEmpty ||
              (await native.getProperty('glsl-shaders')).isNotEmpty) {
            throw StateError('Original comparison failed');
          }
          record('comparison=original');
        }
        if (args.contains('--covers')) {
          final palette = DiscoverPaletteCache();
          final bytes = Uint8List.sublistView(
            await rootBundle.load('assets/images/scene-example.webp'),
          );
          var colors = 0;
          try {
            for (var i = 0; i < 30; i++) {
              final codec = await ui.instantiateImageCodec(
                bytes,
                targetWidth: 720 + i * 4,
              );
              try {
                final image = (await codec.getNextFrame()).image;
                try {
                  if (await palette.request('local-$i', image) != null) {
                    colors++;
                  }
                } finally {
                  image.dispose();
                }
              } finally {
                codec.dispose();
              }
              await Future<void>.delayed(const Duration(milliseconds: 65));
            }
          } finally {
            palette.dispose();
          }
          record('covers=30 colors=$colors');
          measure('covers');
          if (colors != (legacy ? 0 : 30)) {
            throw StateError('Palette test failed');
          }
          // Exercise the final frame while the UI is still animating, including
          // the case where another observer vetoes the first request.
          runApp(
            const MaterialApp(home: Center(child: CircularProgressIndicator())),
          );
          await binding.endOfFrame;
          final observer = AppLifecycleListener(
            onExitRequested: () async => ui.AppExitResponse.cancel,
          );
          final decision = await binding.handleRequestAppExit();
          observer.dispose();
          if (decision != ui.AppExitResponse.cancel || binding.drain.closing) {
            throw StateError('A cancelled exit stopped rendering');
          }
          record('cancel=continued');
        }
      } finally {
        runApp(const SizedBox.shrink());
        await binding.endOfFrame;
        await owner?.dispose();
        control.dispose();
        await MediaKit.waitForPendingDisposals();
        await Future<void>.delayed(const Duration(milliseconds: 500));
        measure('released');
        if (args.contains('--observe-rest') && cycle == cycles) {
          for (var seconds = 10; seconds <= 60; seconds += 10) {
            await Future<void>.delayed(const Duration(seconds: 10));
            measure('rest${seconds}s');
          }
        }
      }
    }
    checkpoint('end');
    passed = true;
  } catch (e, stack) {
    record('FAIL $e $stack');
  } finally {
    guard.stop();
    await Hive.close();
    await work.delete(recursive: true);
    await sub.cancel();
    final timer = Stopwatch()..start();
    final response = await binding.handleRequestAppExit();
    final drained = await binding.drain.finish();
    record(
      'closed=${response.name} drained=$drained errors=$errors drainMs=${timer.elapsedMilliseconds}',
    );
    record(
      passed && drained && errors == 0 && response == ui.AppExitResponse.exit
          ? 'PASS'
          : 'FAIL',
    );
    await ServicesBinding.instance.exitApplication(ui.AppExitType.required);
  }
}

// A moving playback clock alone cannot detect an empty, flipped or
// red/blue-swapped external texture. Check the composited Flutter frame.
Future<void> _verifyQuadrants(GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage();
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    for (var i = 0; i < 4; i++) {
      final x = image.width * (i.isEven ? 1 : 3) ~/ 4;
      final y = image.height * (i < 2 ? 1 : 3) ~/ 4;
      final offset = 4 * (y * image.width + x);
      for (var channel = 0; channel < 4; channel++) {
        final high = channel == 3 || channel == i || i == 3;
        final value = data.getUint8(offset + channel);
        if (high ? value < 200 : value > 55) {
          throw StateError('Quadrant $i channel $channel was $value');
        }
      }
    }
  } finally {
    image.dispose();
  }
}
