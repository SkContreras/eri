import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_anime4k_policy.dart';
import 'package:jiruhub/services/media/episode_remaster.dart';
import 'package:jiruhub/services/media/episode_restoration_filters.dart';
import 'package:jiruhub/services/media/frame_assessment.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native mpv returns an analyzable frame and accepts temporal comparison',
    () async {
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['ERI_TEST_LIBMPV'],
      );
      final dir = await Directory.systemTemp.createTemp('sameeri vídeo ');
      final clip = File(p.join(dir.path, 'prueba.mp4'));
      final player = Player(
        configuration: const PlayerConfiguration(vo: 'null', muted: true),
      );
      final native = player.platform as NativePlayer;
      final filters = EpisodeRestorationFilters(native);
      Future<void> advance() async {
        final start = player.state.position;
        await player.stream.position
            .firstWhere((value) => (value - start).inMilliseconds > 120)
            .timeout(const Duration(seconds: 8));
      }

      try {
        final result = await Process.run(EpisodeRemaster.tool('ffmpeg')!, [
          '-v',
          'error',
          '-f',
          'lavfi',
          '-i',
          'testsrc2=s=568x320:r=24',
          '-t',
          '8',
          '-pix_fmt',
          'yuv420p',
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          clip.path,
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        await native.setProperty('vid', 'auto');
        await native.setProperty('ao', 'null');
        await native.setProperty('hwdec', 'no');
        // Check parser support on the library that ships with the app, before
        // opening a stream. This does not execute a script or require models.
        const option =
            'vapoursynth=file=probe.vpy:buffered-frames=3:'
            'concurrent-frames=1:user-data=cugan-2-170m-limited';
        var supportsVS = false;
        try {
          await native.setProperty('vf', option);
          supportsVS = (await native.getProperty('vf')).contains('vapoursynth');
        } catch (_) {
          // A build without VapourSynth must still play and support fallback.
        } finally {
          await native.setProperty('vf', '');
        }
        final version = await native.getProperty('mpv-version');
        // ignore: avoid_print
        print('Sameeri libmpv · $version · vapoursynth filter=$supportsVS');
        expect(await native.getProperty('vf'), isEmpty);
        await player.open(Media(clip.uri.toString()));
        await advance();
        final pixels = await native.screenshot(format: null);
        expect(pixels, isNotNull);
        expect(assessFrame((bgr: pixels!, width: 568, height: 320)), isNotNull);
        final params = player.state.videoParams;
        final plan = planAnime4K(
          input: (width: 568, height: 320),
          output: (width: 1917, height: 1080),
          level: EpisodeAnime4K.classic,
          params: params,
          effectiveFps: 24,
          compressed: true,
          allowTemporal: true,
        );
        expect(plan.restoration?.temporal, isTrue);
        expect(
          await filters.apply(plan, params, () async => fail('Unexpected VS')),
          isTrue,
        );
        expect(
          await native.getProperty('vf'),
          startsWith('@sameeri-restoration:'),
        );
        await advance();
        await filters.clear();
        expect(await native.getProperty('vf'), isEmpty);
        await advance();
      } finally {
        await player.dispose();
        await dir.delete(recursive: true);
      }
    },
    skip: Platform.environment['ERI_NATIVE_RESTORATION_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
