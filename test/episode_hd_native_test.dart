import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/episode_media_info.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  test(
    '1080p60 playback over loopback with native decoder and packet cache',
    () async {
      MediaKit.ensureInitialized(libmpv: Platform.environment['ERI_TEST_LIBMPV']);
      final dir = await Directory.systemTemp.createTemp('eri-1080-');
      final file = File('${dir.path}/motion.mp4');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final url = 'http://127.0.0.1:${server.port}/motion.mp4';
      final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
      final native = player.platform as NativePlayer;
      try {
        final gen = await Process.run('ffmpeg', [
          '-hide_banner',
          '-loglevel',
          'error',
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=1920x1080:rate=60',
          '-t',
          '8',
          '-c:v',
          'libx264',
          '-threads',
          '4',
          '-preset',
          'ultrafast',
          '-pix_fmt',
          'yuv420p',
          '-b:v',
          '8M',
          '-g',
          '60',
          '-movflags',
          '+faststart',
          file.path,
        ]);
        expect(gen.exitCode, 0, reason: gen.stderr.toString());
        server.listen((request) async {
          try {
            request.response.headers.contentType = ContentType('video', 'mp4');
            request.response.contentLength = await file.length();
            await request.response.addStream(file.openRead());
            await request.response.close();
          } on IOException {
            // The player can close the read when the test stops playback.
          }
        });
        await native.setProperty('ao', 'null');
        await native.setProperty('vid', 'auto');
        await native.setProperty('hwdec', 'auto-copy');
        const mode = SourceMode.auto;
        for (final entry in episodeBufferPolicy(mode).entries) {
          await native.setProperty(entry.key, entry.value);
        }
        final buffer = EpisodeBufferSession(native, mode);
        await buffer.prepare(url);
        final start = Stopwatch()..start();
        expect(await startEpisodeStream(player, url, const {}, active: () => true), isTrue);
        final startup = start.elapsedMilliseconds;
        for (var i = 1; i <= 5; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          await buffer.sample(player.state, () => true);
          final info = (await EpisodeMediaInfo.read(player))!;
          expect(info.resolution, '1920×1080');
          expect(info.fps, closeTo(60, .1));
          expect(info.decoder, isNotEmpty);
          expect(info.decoderDrops, greaterThanOrEqualTo(0));
          expect(info.outputDrops, greaterThanOrEqualTo(0));
          // ignore: avoid_print
          print(
            'HD t=$i startup=$startup ms play=${player.state.position.inMilliseconds} ms '
            '${info.resolution} ${info.fps} fps decoder=${info.decoder} drops=${info.decoderDrops}/${info.outputDrops} '
            'buffer=${info.bufferSeconds} s cache-speed=${await native.getProperty('cache-speed')} B/s '
            'limit=${await native.getProperty('demuxer-max-bytes')} bytes',
          );
        }
        expect(player.state.position, greaterThan(const Duration(seconds: 3)));
      } finally {
        await player.dispose();
        await MediaKit.waitForPendingDisposals();
        await server.close(force: true);
        await dir.delete(recursive: true);
      }
    },
    skip: Platform.environment['ERI_NATIVE_OFFLINE_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
