// Standalone Windows test entrypoint. The staged runner must have a silent,
// synthetic 16:9 test.mp4 alongside it. No app profile or network is used.
import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/media/episode_anime4k.dart';
import 'package:jiruhub/services/media/episode_video_viewport.dart';
import 'package:jiruhub/services/media/restoration_settings.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

Future<void> main(List<String> args) async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final root = File(Platform.resolvedExecutable).parent;
  final log = File('${root.path}/probe.log');
  final display = binding.platformDispatcher.implicitView?.display.size;
  log.writeAsStringSync('Display ${display?.width} × ${display?.height}\n');
  void record(Object value) =>
      log.writeAsStringSync('$value\n', mode: FileMode.append, flush: true);
  logger.onRecord.listen((r) => record(r.message));
  FlutterError.onError = (details) => record('ERROR $details');
  VanguardGuard.shared.start();
  Player? owner;
  try {
    final preset = EpisodeAnime4K.values.byName(args.first);
    final clip = File('${root.path}/test.mp4');
    if (VanguardGuard.shared.blockNow || !clip.existsSync()) {
      throw StateError('Protected session or test clip unavailable');
    }
    MediaKit.ensureInitialized();
    final player = owner = Player(
      configuration: const PlayerConfiguration(muted: true),
    );
    final native = player.platform as NativePlayer;
    player.stream.error.listen((e) => record('mpv error: $e'));
    final video = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: true,
        hwdec: preset == EpisodeAnime4K.ultraSd ? null : 'auto-copy',
      ),
    );
    final viewport = EpisodeViewport();
    final control = Anime4KControl(
      blocked: () => VanguardGuard.shared.blockNow,
    );
    control.addListener(() => record('${control.state} ${control.rendered}'));
    runApp(
      MaterialApp(
        home: Scaffold(
          body: EpisodeVideoSurface(
            viewport: viewport,
            child: Video(controller: video, controls: null),
          ),
        ),
      ),
    );
    final attached = attachEpisodeAnime4K(
      native,
      video,
      preset,
      viewport: viewport,
      control: control,
      settings: RestorationSettings.fromSetting({
        'render4K': true,
        'temporal': true,
        'automatic': false,
        'model': args.length > 1 ? args[1] : 'cugan',
      }),
      onNotice: (n) => record(n.es),
    );
    await player.open(Media(clip.uri.toString()));
    await attached.timeout(const Duration(seconds: 18));
    var verified = false;
    for (var i = 0; i < 18; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (VanguardGuard.shared.blockNow) throw StateError('Protected session');
      final vf = await native.getProperty('vf');
      final decoder = await native.getProperty('hwdec-current');
      final width = await native.getProperty('video-out-params/w');
      final drops = await native.getProperty('frame-drop-count');
      final shaders = await native.getProperty('glsl-shaders');
      final at = player.state.position.inMilliseconds;
      final rect = video.rect.value;
      record(
        't=$at hw=$decoder filteredWidth=$width drops=$drops '
        'size=${rect?.width}x${rect?.height} vf=$vf',
      );
      final filterOk = switch (preset) {
        EpisodeAnime4K.remaster =>
          vf.contains('vapoursynth') &&
              int.parse(width) > player.state.videoParams.w!,
        EpisodeAnime4K.custom => vf.contains('atadenoise'),
        _ => shaders.contains('Upscale'),
      };
      if (control.rendered == (width: 3840, height: 2160) &&
          filterOk &&
          at > 200) {
        verified = true;
      }
      if (control.state == Anime4KState.unavailable) break;
    }
    if (!verified) throw StateError('UHD with requested filter not observed');
    await player.pause();
    await control.toggle();
    if (control.state != Anime4KState.off ||
        (await native.getProperty('vf')).isNotEmpty ||
        (await native.getProperty('glsl-shaders')).isNotEmpty) {
      throw StateError('Comparison did not clear the filters');
    }
    record('PASS $preset and original');
  } catch (e, s) {
    record('FAIL $e $s');
  } finally {
    await owner?.dispose();
    VanguardGuard.shared.stop();
    record('Disposed');
    await ServicesBinding.instance.exitApplication(AppExitType.required);
  }
}
