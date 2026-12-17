import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/episode_hls_adaptation.dart';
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

void _checkHlsSwitch({required bool continuous}) {
  test(
    'libmpv moves down and back up as HTTP throughput changes with ${continuous ? "buffered segments" : "native tracks"}',
    () async {
      MediaKit.ensureInitialized(libmpv: Platform.environment['ERI_TEST_LIBMPV']);
      final dir = await Directory.systemTemp.createTemp('eri-hls-');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final url = Uri.parse('http://127.0.0.1:${server.port}/master.m3u8');
      final master = HlsSourceManifest.parse(_playlist, url)!;
      final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
      final calls = <String>[];
      var slow = true, fetchedLow = false;
      final native = player.platform as NativePlayer;
      final buffer = EpisodeBufferSession(native, SourceMode.auto);
      double? reserveAtUpgrade, lastReserve;
      var worstSync = 0.0;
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
          if (continuous && name.startsWith('low') && name.endsWith('.ts')) fetchedLow = true;
          if (continuous && fetchedLow && name.startsWith('high') && name.endsWith('.ts')) {
            reserveAtUpgrade ??= lastReserve;
          }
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

        await native.setProperty('vid', 'auto');
        await native.setProperty('ao', 'null');
        await native.setProperty('network-timeout', '4');
        for (final option in episodeBufferPolicy(SourceMode.auto).entries) {
          await native.setProperty(option.key, option.value);
        }

        await buffer.prepare(url.toString());
        Future<bool> open(String address, Map<String, String> headers) =>
            startEpisodeStream(player, address, headers, active: () => true);
        // Without the loopback exemption the segment proxy rejects our
        // local server. Exercise the same native fallback as a real master.
        final originalEditions = await native.getProperty('flatten-editions');
        final started = await buffer.openAutoHls(
          url.toString(),
          {},
          Future.value(master),
          open: open,
          active: () => true,
          allowLoopbackForTests: continuous,
        );
        expect(started, isTrue, reason: calls.toString());
        expect(player.state.videoParams.h, 180);
        final opens = calls.where((path) => path == 'master.m3u8').length;
        final clock = Stopwatch()..start();
        Duration? down, up;
        var previous = Duration.zero, previousTick = Duration.zero, longest = Duration.zero;
        final position = player.stream.position.listen((time) {
          if (time <= previous) return;
          final tick = clock.elapsed;
          if (tick - previousTick > longest) longest = tick - previousTick;
          previousTick = tick;
          previous = time;
        });
        expect(continuous ? opens == 0 : opens > 0, isTrue);
        while (clock.elapsed < const Duration(seconds: 69)) {
          await Future<void>.delayed(const Duration(seconds: 1));
          final state = player.state;
          final height = state.videoParams.h;
          final ahead = await native.getProperty('demuxer-cache-duration');
          final speed = await native.getProperty('cache-speed');
          lastReserve = double.tryParse(ahead);
          final sync = double.tryParse(await native.getProperty('avsync'));
          if (sync != null) worstSync = math.max(worstSync, sync.abs());
          // ignore: avoid_print
          print(
            '${clock.elapsed.inSeconds}s ${state.position} ${height}p ${speed}B/s buffer=$ahead',
          );
          if (height == 90 && down == null) {
            down = state.position;
            if (continuous) {
              expect(await native.getProperty('current-tracks/audio/codec'), 'aac');
            } else {
              expect(await native.getProperty('current-tracks/audio/hls-bitrate'), '340000');
            }
          }
          if (down != null && state.position > down + const Duration(seconds: 2)) slow = false;
          if (down != null && height == 180) {
            up = state.position;
            if (continuous) {
              expect(await native.getProperty('current-tracks/audio/codec'), 'aac');
            } else {
              expect(await native.getProperty('current-tracks/audio/hls-bitrate'), '1400000');
            }
            break;
          }
          await buffer.sample(state, () => true, autoHls: master);
          if (!continuous &&
              height == 90 &&
              await native.getProperty('current-tracks/video/hls-bitrate') == '1400000') {
            reserveAtUpgrade = double.tryParse(ahead);
          }
        }
        await position.cancel();
        // ignore: avoid_print
        print('continuous=$continuous, max progress gap=$longest, maximum A/V drift=$worstSync');
        if (continuous) {
          expect(longest, lessThan(const Duration(milliseconds: 500)));
          expect(worstSync, lessThan(.2));
          final indexes = calls
              .where((c) => c.endsWith('.ts'))
              .map((c) => int.parse(RegExp(r'\d+').firstMatch(c)![0]!))
              .toList();
          expect(indexes..sort(), orderedEquals(List.generate(indexes.length, (i) => i)));
        }
        expect(down, isNotNull, reason: calls.toString());
        expect(up, greaterThan(down!), reason: calls.toString());
        expect(reserveAtUpgrade, greaterThanOrEqualTo(15));
        expect(double.parse(await native.getProperty('cache-secs')), greaterThanOrEqualTo(25));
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
        expect(await native.getProperty('flatten-editions'), originalEditions);
      } finally {
        buffer.cancel();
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

void main() {
  _checkHlsSwitch(continuous: true);
  _checkHlsSwitch(continuous: false);

  test(
    'fMP4 masters retain the active HEVC or AV1 decoder and its audio',
    () async {
      final encoders = (await Process.run('ffmpeg', [
        '-hide_banner',
        '-encoders',
      ])).stdout.toString();
      final codecs = [
        if (encoders.contains('libx265')) ('libx265', 'hvc1', 'hevc'),
        if (encoders.contains('libaom-av1')) ('libaom-av1', 'av01', 'av1'),
      ];
      if (codecs.isEmpty) {
        markTestSkipped('FFmpeg build does not have x265 or libaom');
        return;
      }
      MediaKit.ensureInitialized(libmpv: Platform.environment['ERI_TEST_LIBMPV']);
      final dir = await Directory.systemTemp.createTemp('eri-fmp4-');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
      final native = player.platform as NativePlayer;
      final reads = <String>{};
      try {
        server.listen((request) async {
          final name = request.uri.pathSegments.single;
          final response = request.response;
          try {
            if (!RegExp(r'^[a-z0-9]+\.(m3u8|mp4|m4s)$').hasMatch(name)) {
              response.statusCode = 404;
            } else {
              reads.add(name);
              final data = await File('${dir.path}/$name').readAsBytes();
              response.headers.contentType = ContentType.parse(
                name.endsWith('m3u8') ? 'application/vnd.apple.mpegurl' : 'video/mp4',
              );
              response.contentLength = data.length;
              response.add(data);
            }
            await response.close();
          } on IOException {
            // A switch cancels pending reads.
          }
        });
        await native.setProperty('vid', 'auto');
        await native.setProperty('ao', 'null');

        Future<void> encode(String name, String size, String encoder) async {
          final result = await Process.run('ffmpeg', [
            '-loglevel',
            'error',
            '-f',
            'lavfi',
            '-i',
            'testsrc2=size=$size:rate=12',
            '-f',
            'lavfi',
            '-i',
            'sine=frequency=440:sample_rate=48000',
            '-t',
            '16',
            '-c:v',
            encoder,
            '-g',
            '24',
            '-threads',
            '2',
            if (encoder == 'libaom-av1') ...[
              '-cpu-used',
              '8',
              '-usage',
              'realtime',
            ] else ...[
              '-preset',
              'ultrafast',
            ],
            if (encoder == 'libx265') ...[
              '-tag:v',
              'hvc1',
              '-x265-params',
              'pools=1:log-level=error',
            ],
            '-c:a',
            'aac',
            '-f',
            'hls',
            '-hls_time',
            '2',
            '-hls_playlist_type',
            'vod',
            '-hls_segment_type',
            'fmp4',
            '-hls_fmp4_init_filename',
            '${name}init.mp4',
            '$name.m3u8',
          ], workingDirectory: dir.path);
          expect(result.exitCode, 0, reason: result.stderr.toString());
        }

        await encode('avc', '128x72', 'libx264');
        for (final (encoder, tag, codec) in codecs) {
          await encode('${codec}low', '160x90', encoder);
          await encode('${codec}high', '256x144', encoder);
          final text =
              '''#EXTM3U
#EXT-X-VERSION:7
#EXT-X-STREAM-INF:BANDWIDTH=300000,RESOLUTION=128x72,CODECS="avc1.42c01e,mp4a.40.2"
avc.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=450000,RESOLUTION=160x90,CODECS="$tag,mp4a.40.2"
${codec}low.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=256x144,CODECS="$tag,mp4a.40.2"
${codec}high.m3u8
''';
          final url = Uri.parse('http://127.0.0.1:${server.port}/$codec.m3u8');
          await File('${dir.path}/$codec.m3u8').writeAsString(text);
          final master = HlsSourceManifest.parse(text, url)!;
          final buffer = EpisodeBufferSession(native, SourceMode.auto);
          final started = await buffer.openAutoHls(
            url.toString(),
            {},
            Future.value(master),
            active: () => true,
            open: (address, headers) =>
                startEpisodeStream(player, address, headers, active: () => true),
          );
          expect(started, isTrue);
          expect(player.state.videoParams.h, 144);
          final session = EpisodeHlsAdaptation.create(native, master, SourceMode.auto)!;
          // Inject a reproducible drop, keeping track discovery, switching,
          // HTTP segment delivery, decoding and presentation on real libmpv.
          for (final ahead in [6.5, 5.6]) {
            await session.sample(
              player.state,
              bytesPerSecond: 70000,
              ahead: ahead,
              mediaBitrate: 1000000,
              active: () => true,
            );
          }
          final start = player.state.position;
          final wait = Stopwatch()..start();
          while ((player.state.videoParams.h != 90 ||
                  player.state.position <= start + const Duration(milliseconds: 300)) &&
              wait.elapsed < const Duration(seconds: 5)) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          expect(player.state.videoParams.h, 90, reason: '$codec $reads');
          expect(player.state.position, greaterThan(start));
          expect(await native.getProperty('current-tracks/video/codec'), codec);
          expect(await native.getProperty('current-tracks/audio/hls-bitrate'), '450000');
          expect(reads, contains('${codec}lowinit.mp4'));
          expect(reads.any((r) => r.startsWith('${codec}low') && r.endsWith('.m4s')), isTrue);
          // ignore: avoid_print
          print('$codec fMP4 144p -> 90p, AAC, 2s segments');
        }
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
