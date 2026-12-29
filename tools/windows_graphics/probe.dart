// Diagnostic entry point only. The normal Sameeri executable has no simulation
// flag, loads the user's profile and never calls this harness.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/services/media/artwork_preload.dart';
import 'package:jiruhub/services/media/episode_video_controller.dart';
import 'package:jiruhub/services/media/playback_shutdown.dart';
import 'package:jiruhub/services/media/windows_texture_probe.dart';
import 'package:jiruhub/services/windows_timings.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:jiruhub/theme/artwork_colors.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import 'revision.dart';

const channel = String.fromEnvironment('GRAPHICS_CHANNEL');
const sdk = String.fromEnvironment('GRAPHICS_SDK');
const covers = 30;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!Platform.isWindows ||
      !args.contains('--sameeri-probe') ||
      channel.isEmpty) {
    await ServicesBinding.instance.exitApplication(ui.AppExitType.required);
    return;
  }
  final trial = _Trial(simulated: args.contains('--simulate'));
  FlutterError.onError = (details) => trial.error(details.exception);
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    trial.error(error);
    return true;
  };
  try {
    await trial.run();
  } catch (error) {
    trial.error(error);
    trial.save('failed');
  } finally {
    VanguardGuard.shared.stop();
    await ServicesBinding.instance.exitApplication(ui.AppExitType.required);
  }
}

class _Trial {
  _Trial({required this.simulated});

  final bool simulated;
  final guard = VanguardGuard.shared;
  final timings = WindowsTimings.shared;
  final display = ValueNotifier<Widget>(const SizedBox.shrink());
  final frames = <int>[];
  final checkpoints = <Map<String, String>>[];
  final details = <String, Object>{};
  final elapsed = Stopwatch()..start();
  var stage = 'preflight';
  var initialRevision = 0;
  var errors = 0;
  var decoded = 0;
  var readbacks = 0;
  var preloads = 0;
  var driverConfirmed = true;

  void error(Object exception) {
    errors++;
    // Never write exception text, file names, account data or stack traces.
    details['errorType'] = exception.runtimeType.toString();
  }

  void recordFrames(List<ui.FrameTiming> batch) {
    for (final frame in batch) {
      frames.add(frame.totalSpan.inMicroseconds);
    }
  }

  void save(String result) {
    final ordered = frames.toList()..sort();
    final renderer = Platform.environment['SAMEERI_WINDOWS_RENDERER'];
    File('report.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'schema': 1,
        'channel': channel,
        'flutter': sdk,
        'commit': source,
        'mode': simulated ? 'simulated' : 'live',
        'status': result,
        'stage': stage,
        'renderer': const ['skia', 'impeller'].contains(renderer)
            ? renderer
            : 'unknown',
        'services': checkpoints,
        'samePolicyThroughout': guard.revision == initialRevision,
        'driverRunningAtChecks': checkpoints.isNotEmpty && driverConfirmed,
        'elapsedMs': elapsed.elapsedMilliseconds,
        'decoded': decoded,
        'paletteReadbacks': readbacks,
        'preloads': preloads,
        'errors': errors,
        'frames': frames.length,
        'frameP95Us': ordered.isEmpty
            ? null
            : ordered[(ordered.length * .95).ceil() - 1],
        'framesOver50ms': frames.where((us) => us > 50000).length,
        'timings': timings.snapshot,
        ...details,
      }),
      flush: true,
    );
  }

  bool checkpoint(String name) {
    stage = name;
    final services = windowsVanguardServices();
    checkpoints.add({
      'stage': stage,
      'vgc': services.vgc.name,
      'vgk': services.vgk.name,
    });
    driverConfirmed &= services.vgk == ServiceState.running;
    if (!simulated &&
        (!driverConfirmed ||
            guard.state != VanguardState.active ||
            guard.revision != initialRevision)) {
      save('unconfirmed');
      return false;
    }
    save('running');
    return true;
  }

  Future<void> run() async {
    guard.start();
    initialRevision = guard.revision;
    if (!checkpoint('preflight')) return;
    // A synthetic policy can only add restrictions and has no effect on
    // the real service samples or the software renderer used by the app.
    final policy = simulated
        ? (VanguardGuard(
            () => VanguardState.active,
            timings: WindowsTimings(enabled: false),
          )..start())
        : guard;
    try {
      if (!policy.protected) throw StateError('policy');
      runApp(_Window(display, simulated: simulated));
      await WidgetsBinding.instance.endOfFrame;
      await windowManager.ensureInitialized();
      await windowManager.setTitle('Sameeri · Prueba de gráficos · $sdk');
      await windowManager.setSize(const Size(960, 540));
      await windowManager.show();
      WidgetsBinding.instance.addTimingsCallback(recordFrames);
      try {
        if (!checkpoint('images')) return;
        await artwork(policy);
        guard.refresh();
        if (!checkpoint('player')) return;
        await video();
        if (!checkpoint('finish')) return;
      } finally {
        WidgetsBinding.instance.removeTimingsCallback(recordFrames);
      }
      final samples = timings.snapshot;
      if (errors != 0 ||
          decoded != covers ||
          preloads != 0 ||
          readbacks != 0 ||
          (samples['servicePoll']?['count'] ?? 0) == 0 ||
          (samples['pollRoundTrip']?['failed'] ?? 0) != 0 ||
          samples.containsKey('pollTimeout') ||
          frames.isEmpty) {
        throw StateError('incomplete');
      }
      if (!simulated && (samples['servicePoll']?['failed'] ?? 0) != 0) {
        save('unconfirmed');
        return;
      }
      save('passed');
    } finally {
      if (simulated) policy.dispose();
    }
  }

  Future<void> artwork(VanguardGuard policy) async {
    final data = await rootBundle.load('assets/images/scene-example.webp');
    final bytes = Uint8List.sublistView(data);
    final palette = DiscoverPaletteCache(
      guard: policy,
      extractor: (image) async {
        readbacks++;
        return DiscoverArtworkColors.extract(image);
      },
    );
    final preload = ArtworkPreload(
      guard: policy,
      eligible: () => true,
      delay: const Duration(milliseconds: 650),
      load: () async {
        preloads++;
      },
    );
    ui.Image? current;
    try {
      for (var i = 0; i < covers; i++) {
        if (i % 10 == 0) {
          await windowManager.setSize(
            i == 10 ? const Size(1080, 640) : const Size(960, 540),
          );
          preload.request();
        }
        // Fresh codecs exercise the upload path while the window is drawing.
        final codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: 960 + i % 3 * 80,
        );
        final previous = current;
        try {
          current = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
        display.value = RawImage(
          image: current,
          fit: BoxFit.cover,
          alignment: Alignment((i % 3) - 1.0, 0),
        );
        previous?.dispose();
        await palette.request('cover-$i', current);
        await WidgetsBinding.instance.endOfFrame;
        decoded++;
        await Future<void>.delayed(const Duration(milliseconds: 110));
      }
    } finally {
      display.value = const SizedBox.shrink();
      await WidgetsBinding.instance.endOfFrame;
      current?.dispose();
      palette.dispose();
      preload.dispose();
    }
  }

  Future<void> video() async {
    final root = File(Platform.resolvedExecutable).parent.parent;
    final clip = File.fromUri(root.uri.resolve('cadence-24.mp4'));
    if (!clip.existsSync()) throw StateError('missing clip');
    if (Platform.isWindows) installWindowsTextureProbe();
    MediaKit.ensureInitialized();
    final shutdown = PlaybackShutdown();
    final player = Player(
      configuration: const PlayerConfiguration(
        muted: true,
        protocolWhitelist: ['file', 'data'],
      ),
    );
    shutdown.register(name: 'Local episode', close: player.dispose);
    final errors = player.stream.error.listen((_) => error(StateError('mpv')));
    try {
      final controller = createEpisodeVideoController(
        player,
        requireSoftware: simulated,
      );
      display.value = Video(
        controller: controller,
        controls: null,
        wakelock: false,
        pauseUponEnteringBackgroundMode: false,
      );
      final watch = Stopwatch()..start();
      final config = (await controller.platform.future.timeout(
        const Duration(seconds: 15),
      )).configuration;
      if (config.enableHardwareAcceleration || config.hwdec != 'no') {
        throw StateError('hardware');
      }
      // Keep the same audio path even on a VM without an output device.
      final native = player.platform as NativePlayer;
      await native.setProperty('ao', 'null');
      await player.open(Media(clip.uri.toString()), play: false);
      await player.play();
      await controller.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 12),
      );
      details['firstFrameMs'] = watch.elapsedMilliseconds;
      if (player.state.position.inMilliseconds < 1500) {
        await player.stream.position
            .firstWhere((p) => p.inMilliseconds >= 1500)
            .timeout(const Duration(seconds: 10));
      }
      final decoder = await native.getProperty('hwdec');
      final current = await native.getProperty('hwdec-current');
      details['videoMs'] = player.state.position.inMilliseconds;
      details['hwdec'] = decoder == 'no' ? 'no' : 'unexpected';
      details['hwdecCurrent'] = current.isEmpty
          ? 'unreported'
          : current == 'no'
          ? 'no'
          : 'unexpected';
      if (decoder != 'no' || (current.isNotEmpty && current != 'no')) {
        throw StateError('decoder');
      }
    } finally {
      stage = 'shutdown';
      save('running');
      display.value = const SizedBox.shrink();
      await WidgetsBinding.instance.endOfFrame;
      await errors.cancel();
      await timings.measure(
        WindowsOperation.playbackShutdown,
        shutdown.shutdown,
      );
      await timings.measure(
        WindowsOperation.nativeDisposals,
        MediaKit.waitForPendingDisposals,
      );
    }
  }
}

class _Window extends StatelessWidget {
  const _Window(this.display, {required this.simulated});
  final ValueNotifier<Widget> display;
  final bool simulated;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(),
      home: Scaffold(
        backgroundColor: const Color(0xff14172b),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Sameeri · Flutter $sdk · ${simulated ? "Simulación" : "Prueba con Vanguard"}',
                style: const TextStyle(fontSize: 18),
              ),
            ),
            Expanded(
              child: SizedBox.expand(
                child: ValueListenableBuilder<Widget>(
                  valueListenable: display,
                  builder: (context, child, _) => child,
                ),
              ),
            ),
            const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}
