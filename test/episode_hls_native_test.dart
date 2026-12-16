import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:media_kit/media_kit.dart';

const _playlist = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=340000,RESOLUTION=160x90
low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1400000,RESOLUTION=320x180
high.m3u8
''';

Future<void> _rendition(Directory dir, String name, String size, String rate) async {
  final result = await Process.run('ffmpeg', [
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'testsrc2=size=$size:rate=24',
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=880:sample_rate=48000',
    '-t',
    '72',
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-g',
    '24',
    '-b:v',
    rate,
    '-minrate',
    rate,
    '-maxrate',
    rate,
    '-bufsize',
    rate,
    '-x264-params',
    'nal-hrd=cbr',
    '-c:a',
    'aac',
    '-b:a',
    '64k',
    '-f',
    'hls',
    '-hls_time',
    '1',
    '-hls_playlist_type',
    'vod',
    '$name.m3u8',
  ], workingDirectory: dir.path);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

void main() {
  test(
    'libmpv moves down and back up on one HLS master as HTTP throughput changes',
    () async {
      MediaKit.ensureInitialized(libmpv: Platform.environment['ERI_TEST_LIBMPV']);
      final dir = await Directory.systemTemp.createTemp('eri-hls-');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final url = Uri.parse('http://127.0.0.1:${server.port}/master.m3u8');
      final master = HlsSourceManifest.parse(_playlist, url)!;
      final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
      final calls = <String>[];
      var slow = true;
      final network = Stopwatch()..start();
      var availableAt = 0;
      try {
        await File('${dir.path}/master.m3u8').writeAsString(_playlist);
        await _rendition(dir, 'low', '160x90', '210k');
        await _rendition(dir, 'high', '320x180', '1100k');
        server.listen((request) async {
          final response = request.response;
          final name = request.uri.pathSegments.single;
          calls.add(name);
          try {
            if (!RegExp(r'^(master\.m3u8|(low|high)(\.m3u8|\d+\.ts))$').hasMatch(name)) {
              response.statusCode = 404;
            } else {
              final data = await File('${dir.path}/$name').readAsBytes();
              response.headers.contentType = ContentType.parse(
                name.endsWith('.ts') ? 'video/mp2t' : 'application/vnd.apple.mpegurl',
              );
              response.contentLength = data.length;
              // Prime the decoder. Share ~640 kb/s between all outstanding
              // segment reads until progress is confirmed at the lower quality.
              if (slow &&
                  name.endsWith('.ts') &&
                  !RegExp(r'^high[0-8]\.ts$').hasMatch(name) &&
                  name != 'low0.ts') {
                for (var i = 0; i < data.length; i += 8000) {
                  if (slow) {
                    final now = network.elapsedMilliseconds;
                    availableAt = math.max(availableAt, now) + 100;
                    await Future<void>.delayed(Duration(milliseconds: availableAt - now));
                  }
                  response.add(data.sublist(i, math.min(data.length, i + 8000)));
                  await response.flush();
                }
              } else {
                response.add(data);
              }
            }
            await response.close();
          } on IOException {
            // mpv cancels outstanding reads during a track switch.
          }
        });
        final native = player.platform as NativePlayer;
        await native.setProperty('vid', 'auto');
        await native.setProperty('ao', 'null');
        await native.setProperty('network-timeout', '4');
        for (final option in episodeBufferPolicy(SourceMode.auto).entries) {
          await native.setProperty(option.key, option.value);
        }
        final buffer = EpisodeBufferSession(native, SourceMode.auto);
        await buffer.prepare(url.toString());
        expect(await startEpisodeStream(player, url.toString(), {}, active: () => true), isTrue);
        expect(player.state.videoParams.h, 180);
        final opens = calls.where((path) => path == 'master.m3u8').length;
        final clock = Stopwatch()..start();
        Duration? down, up;
        while (clock.elapsed < const Duration(seconds: 55)) {
          await Future<void>.delayed(const Duration(seconds: 1));
          final state = player.state;
          final height = state.videoParams.h;
          final ahead = await native.getProperty('demuxer-cache-duration');
          final speed = await native.getProperty('cache-speed');
          // ignore: avoid_print
          print(
            '${clock.elapsed.inSeconds}s ${state.position} ${height}p ${speed}B/s buffer=$ahead',
          );
          if (height == 90 && down == null) {
            down = state.position;
            expect(await native.getProperty('current-tracks/audio/hls-bitrate'), '340000');
          }
          if (down != null && state.position > down + const Duration(seconds: 2)) slow = false;
          if (down != null && height == 180) {
            up = state.position;
            expect(await native.getProperty('current-tracks/audio/hls-bitrate'), '1400000');
            break;
          }
          await buffer.sample(state, () => true, autoHls: master);
        }
        expect(down, isNotNull, reason: calls.toString());
        expect(up, greaterThan(down!), reason: calls.toString());
        expect(calls.where((path) => path == 'master.m3u8').length, opens);
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(player.state.position, greaterThan(up!));
        expect(player.state.playing, isTrue);
        expect(slow, isFalse);
        // The next episode only has one track. A leaked numeric vid=2
        // would leave it without a decoder.
        final single = url.resolve('low.m3u8').toString();
        await buffer.prepare(single);
        expect(await startEpisodeStream(player, single, {}, active: () => true), isTrue);
        expect(player.state.videoParams.h, 90);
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
