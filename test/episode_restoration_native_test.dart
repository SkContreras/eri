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
    'native mpv reads frames and safely handles optional temporal filters',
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
        Future<bool> accepts(String key, String filter) async {
          try {
            await native.setProperty('vf', filter);
            return (await native.getProperty('vf')).contains(key);
          } catch (_) {
            return false;
          } finally {
            await native.setProperty('vf', '');
          }
        }

        final supportsVS = await accepts('vapoursynth', option);
        final temporal = await accepts('atadenoise', temporalFilter);
        final version = await native.getProperty('mpv-version');
        // ignore: avoid_print
        print(
          'Sameeri libmpv · $version · vapoursynth=$supportsVS · atadenoise=$temporal',
        );
        // The pinned Windows DLL ships a reduced set of FFmpeg filters.
        // Require real temporal processing on the full Linux build.
        if (Platform.isLinux) expect(temporal, isTrue);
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
        final applied = await filters.apply(
          plan,
          params,
          () async => fail('Unexpected VS'),
        );
        expect(applied, temporal);
        expect(
          await native.getProperty('vf'),
          temporal ? startsWith('@sameeri-restoration:') : isEmpty,
        );
        if (!temporal) {
          // An unsupported filter must leave the original stream intact.
          expect(await native.getProperty('video-out-params/w'), '568');
        }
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
