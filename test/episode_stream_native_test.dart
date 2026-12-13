import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/services/media/episode_media_info.dart';
import 'package:jiruhub/services/media/episode_buffer_policy.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:jiruhub/services/media/episode_subtitles.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

Future<void> _generate(Directory dir, List<String> args) async {
  final result = await Process.run('ffmpeg', [
    '-hide_banner', '-loglevel', 'error', '-y', ...args,
  ], workingDirectory: dir.path).timeout(const Duration(seconds: 30));
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

bool _samePixels(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void main() {
  test('episode player rejects a broken server, then decodes MP4 and HLS over HTTP',
      () async {
    MediaKit.ensureInitialized(libmpv: Platform.environment['ERI_TEST_LIBMPV']);
    final temp = await Directory.systemTemp.createTemp('sameeri-episode-stream-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final base = Uri.parse('http://127.0.0.1:${server.port}/');
    final calls = <String>[];
    final responses = <String>[];
    final failures = <String>[];
    const referer = 'https://catalogue.example/episode/1';
    try {
      await _generate(temp, [
        '-f', 'lavfi', '-i', 'testsrc2=size=160x90:rate=24',
        '-f', 'lavfi', '-i', 'sine=frequency=880:sample_rate=48000',
        '-t', '5', '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p',
        '-g', '24', '-c:a', 'aac', '-b:a', '64k', '-movflags', '+faststart', 'clip.mp4',
      ]);
      await _generate(temp, [
        '-i', 'clip.mp4', '-c', 'copy', '-f', 'hls', '-hls_time', '1',
        '-hls_playlist_type', 'vod', '-hls_segment_filename', 'chunk-%d.ts', 'clip.m3u8',
      ]);
      // Same display aspect and encoded height, different pixel width,
      // frame rate, audio channel count and sample rate.
      await _generate(temp, [
        '-f', 'lavfi', '-i', 'testsrc2=size=240x90:rate=24000/1001',
        '-f', 'lavfi', '-i', 'sine=frequency=660:sample_rate=44100',
        '-vf', 'setsar=2/3', '-t', '5', '-c:v', 'libx264', '-preset', 'ultrafast',
        '-pix_fmt', 'yuv420p', '-g', '24', '-ac', '2', '-c:a', 'aac', '-b:a', '96k',
        '-f', 'hls', '-hls_time', '1', '-hls_playlist_type', 'vod',
        '-hls_segment_filename', 'wide-%d.ts', 'wide.m3u8',
      ]);
      final manifest = HlsSourceManifest.parse('''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=160x90,FRAME-RATE=24
clip.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=240x90,FRAME-RATE=23.976
wide.m3u8
''', base.resolve('master.m3u8'))!;
      server.listen((request) async {
        final name = request.uri.pathSegments.singleOrNull ?? '';
        calls.add(name);
        final response = request.response;
        try {
          if (!RegExp(r'^(clip\.(mp4|m3u8)|wide\.m3u8|(chunk|wide)-\d+\.ts)$').hasMatch(name)) {
            response.statusCode = 404;
          } else if (!name.endsWith('.ts') &&
              request.headers.value('referer') != referer) {
            response.statusCode = 403;
          } else {
            final file = File(p.join(temp.path, name));
            response.headers.set('Content-Type', name.endsWith('.ts') ? 'video/mp2t'
                : name.endsWith('.m3u8') ? 'application/vnd.apple.mpegurl' : 'video/mp4');
            response.contentLength = await file.length();
            await response.addStream(file.openRead());
          }
          responses.add('$name ${response.statusCode}');
          await response.close();
        } on IOException {
          // libmpv closes outstanding reads on stop and on episode changes.
        }
      });
      final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
      final errors = player.stream.error.listen(failures.add);
      try {
        final native = player.platform as NativePlayer;
        // With no Flutter VideoController attached, media_kit defaults to
        // vid=no. Enable decoding just as the production video widget does.
        await native.setProperty('vid', 'auto');
        await native.setProperty('ao', 'null');
        await native.setProperty('network-timeout', '3');
        for (final mode in [SourceMode.data, SourceMode.stability, SourceMode.quality]) {
          final policy = episodeBufferPolicy(mode);
          for (final entry in policy.entries) {
            await native.setProperty(entry.key, entry.value);
          }
          expect(await native.getProperty('cache-on-disk'), 'no');
          expect(int.parse(await native.getProperty('demuxer-max-bytes')),
              int.parse(policy['demuxer-max-bytes']!));
          expect(double.parse(await native.getProperty('cache-secs')),
              double.parse(policy['cache-secs']!));
        }
        // ignore: avoid_print
        print('MPV packet cache verified in memory for data, stability and quality');
        Future<bool> open(String path, {bool active = true}) => startEpisodeStream(
          player, base.resolve(path).toString(), const {'Referer': referer},
          active: () => active,
        );
        expect(await open('cancelled', active: false), isFalse);
        expect(calls, isEmpty);
        expect(await open('broken'), isFalse);
        expect(calls, contains('broken'));
        for (final path in ['clip.mp4', 'clip.m3u8']) {
          failures.clear();
          final openClock = Stopwatch()..start();
          final started = await open(path);
          openClock.stop();
          // ignore: avoid_print
          print('$path startup (video + position): ${openClock.elapsedMilliseconds} ms');
          expect(started, isTrue, reason: '$path requests: $calls, HTTP: $responses, errors: $failures');
          final start = player.state.position;
          final clock = Stopwatch()..start();
          while (player.state.position - start < const Duration(milliseconds: 1200) &&
              clock.elapsed < const Duration(seconds: 5)) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          expect(player.state.position - start, greaterThanOrEqualTo(const Duration(milliseconds: 1200)));
          expect(player.state.width, 160);
          expect(player.state.height, 90);
          expect(await native.getProperty('audio-params/samplerate'), '48000');
          expect(player.state.tracks.audio.map((t) => t.codec), contains('aac'));
          expect(player.state.tracks.video.map((t) => t.codec), contains('h264'));
          expect(calls, contains(path));
          if (path.endsWith('.m3u8')) expect(calls.any((name) => name.endsWith('.ts')), isTrue);
          final info = (await EpisodeMediaInfo.read(player))!;
          expect(info.resolution, '160×90');
          expect(info.decoder, 'CPU');
          expect(info.bufferSeconds, greaterThanOrEqualTo(0));
          expect(info.decoderDrops, greaterThanOrEqualTo(0));
          expect(info.outputDrops, greaterThanOrEqualTo(0));
          expect(info.videoCodec, 'H.264');
          expect(info.fps, closeTo(24, 0.002));
          expect(info.audioCodec, 'AAC');
          expect(info.sampleRate, 48000);
          expect(info.channels, 1);
          // Allow VBR, packet timing and TS overhead. The two estimates
          // must exist and be in bits/s, not swapped or taken from BANDWIDTH.
          expect(info.videoBitrate, inInclusiveRange(150000, 600000));
          expect(info.audioBitrate, inInclusiveRange(40000, 110000));
          // ignore: avoid_print
          print('$path ${info.videoCodec} ${info.resolution} ${info.fps} fps, ${info.audioCodec} '
              '${info.sampleRate} Hz mono, video/audio bps ${info.videoBitrate}/${info.audioBitrate}');
        }

        await player.pause();
        // Exercise the same property writes on a live mpv instance as after
        // an underrun, then verify that another origin starts at defaults.
        final session = EpisodeBufferSession(native, SourceMode.quality);
        await session.prepare(base.resolve('clip.m3u8').toString());
        await session.sample(player.state.copyWith(playing: true, buffering: true), () => true);
        expect(await native.getProperty('cache-pause-initial'), 'yes');
        expect(double.parse(await native.getProperty('cache-pause-wait')), 1.5);
        expect(double.parse(await native.getProperty('cache-secs')), 36);
        await session.prepare('https://different.example/clip.m3u8');
        expect(await native.getProperty('cache-pause-initial'), 'no');
        expect(double.parse(await native.getProperty('cache-secs')), 24);
        final previousPosition = player.state.position;
        final originalDuration = player.state.duration;
        var seeks = 0;
        Future<bool> change(HlsSourceVariant variant, bool resume) => reopenEpisodeStream(
          player, variant.uri.toString(), const {'Referer': referer},
          position: previousPosition, originalDuration: originalDuration,
          resume: resume, onSeek: () { seeks++; }, active: () => true,
        );
        expect(await change(manifest.variants.last, false), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 350));
        expect(player.state.playing, isFalse);
        expect((player.state.position - previousPosition).abs(), lessThan(const Duration(milliseconds: 400)));
        final wide = (await EpisodeMediaInfo.read(player))!;
        expect(wide.resolution, '240×90');
        expect(wide.videoCodec, 'H.264');
        expect(wide.fps, closeTo(24000 / 1001, 0.002));
        expect(wide.audioCodec, 'AAC');
        expect(wide.sampleRate, 44100);
        expect(wide.channels, 2);
        // ignore: avoid_print
        print('wide.m3u8 ${wide.resolution} ${wide.fps} fps, ${wide.sampleRate} Hz stereo, paused');
        final unavailable = HlsSourceVariant(base.resolve('missing.m3u8'),
            const StreamQuality(width: 1920, height: 1080), true);
        expect(await change(unavailable, true), isFalse);
        expect(calls, contains('missing.m3u8'));
        expect(await EpisodeMediaInfo.read(player), isNull);
        expect(seeks, 1);
        expect(await change(manifest.variants.last, false), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 350));
        expect(player.state.playing, isFalse);
        expect((player.state.position - previousPosition).abs(), lessThan(const Duration(milliseconds: 400)));
        expect((await EpisodeMediaInfo.read(player))?.resolution, '240×90');
        // ignore: avoid_print
        print('HTTP 404 → restored 240×90 paused at ${player.state.position.inMilliseconds} ms');
        expect(await change(manifest.preferredVariant(SourceMode.data)!, true), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 450));
        expect(player.state.playing, isTrue);
        expect(player.state.position, greaterThan(previousPosition));
        expect(seeks, 3);
        final restored = (await EpisodeMediaInfo.read(player))!;
        expect(restored.resolution, '160×90');
        expect(restored.sampleRate, 48000);
        expect(restored.channels, 1);
        expect(restored.fps, closeTo(24, 0.002));
      } finally {
        await errors.cancel();
        await player.dispose();
        await MediaKit.waitForPendingDisposals();
      }
    } finally {
      await server.close(force: true);
      await temp.delete(recursive: true);
    }
  }, skip: Platform.environment['ERI_NATIVE_OFFLINE_TEST'] != '1',
      timeout: const Timeout(Duration(minutes: 2)));

  test('native ASS composition, plain text fallback and hardware negotiation', () async {
    MediaKit.ensureInitialized(libmpv: Platform.environment['ERI_TEST_LIBMPV']);
    final temp = await Directory.systemTemp.createTemp('eri-ass-');
    final player = Player(configuration: const PlayerConfiguration(vo: 'null'));
    final native = player.platform as NativePlayer;
    var nativeVisible = false;
    final renderer = EpisodeSubtitleRenderer(native, (value) => nativeVisible = value);
    try {
      final file = File(p.join(temp.path, 'Signs & songs.ass'));
      await file.writeAsString(r'''[Script Info]
Title: Carteles
ScriptType: v4.00+
PlayResX: 320
PlayResY: 180

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,DejaVu Sans,28,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,1,0,2,10,10,10,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:00.00,0:00:04.00,Default,,0,0,0,,{\an5\pos(160,90)}Prueba
''');
      await _generate(temp, [
        '-f','lavfi','-i','color=black:size=320x180:rate=24',
        '-i',p.basename(file.path),'-t','5','-c:v','libx264','-preset','ultrafast',
        '-c:s','ass','-disposition:s:0','default','signs.mkv',
      ]);
      await native.setProperty('vid', 'auto');
      await native.setProperty('ao', 'null');
      await native.setProperty('hwdec', 'auto-copy');
      await renderer.prepare();
      expect(await startEpisodeStream(player, p.join(temp.path,'signs.mkv'),const {},
          active: () => true), isTrue);
      await player.pause();
      expect(await native.getProperty('hwdec'), 'auto-copy');
      expect((await EpisodeMediaInfo.read(player))?.decoder, isNotEmpty);
      final embedded = player.state.tracks.subtitle.firstWhere((t) => t.codec == 'ass');
      final external = await importEpisodeSubtitle(file.path,p.basename(file.path));
      expect(external.title, 'Carteles · Signs & songs.ass');
      final ssa = File(p.join(temp.path, 'classic.ssa'));
      await ssa.writeAsString('''[Script Info]
ScriptType: v4.00
PlayResX: 320
PlayResY: 180

[V4 Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding
Style: Default,DejaVu Sans,28,16777215,255,0,0,0,0,1,1,0,2,10,10,10,0,1

[Events]
Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: Marked=0,0:00:00.00,0:00:04.00,Default,,0,0,0,,Prueba SSA
''');
      final classic = await importEpisodeSubtitle(ssa.path, 'classic.ssa');
      final plain = SubtitleTrack.data('1\n00:00:00,000 --> 00:00:04,000\nTexto\n', title: 'simple.srt');
      for (final track in [embedded, external, classic]) {
        await player.setSubtitleTrack(track);
        await renderer.sync(player.state.track.subtitle);
        expect(nativeVisible, isTrue);
        expect(await native.getProperty('sub-visibility'), 'yes');
        expect(await native.getProperty('sub-ass'), 'yes');
        // Loading an external stream and rasterizing its first cue are
        // asynchronous. Require actual styled pixels while still paused.
        final clean = (await native.screenshot(format: null))!;
        final waiting = Stopwatch()..start();
        Future<bool> composed() async {
          final pixels = (await native.screenshot(
              format: null, includeLibassSubtitles: true))!;
          expect(pixels.length, clean.length);
          return !_samePixels(pixels, clean);
        }
        while (!await composed()) {
          if (waiting.elapsed > const Duration(seconds: 2)) {
            final info = <String, String>{};
            for (final key in ['sid', 'current-tracks/sub/codec', 'sub-text',
              'time-pos', 'pause', 'track-list/count', 'sub-visibility', 'sub-ass']) {
              try { info[key] = await native.getProperty(key); } catch (_) {}
            }
            fail('Missing ${track.title} on a paused frame. $info');
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(player.state.playing, isFalse);
        // Exercise both switching directly to plain text and disabling
        // subtitles entirely, then select another external track in pause.
        final next = track == external ? plain : SubtitleTrack.no();
        await player.setSubtitleTrack(next);
        await renderer.sync(player.state.track.subtitle);
        expect(nativeVisible, isFalse);
        expect(await native.getProperty('sub-visibility'), 'no');
        final hidden = await native.screenshot(format: null, includeLibassSubtitles: true);
        expect(_samePixels(hidden!, clean), isTrue);
      }
    } finally {
      await renderer.close();
      await player.dispose();
      await MediaKit.waitForPendingDisposals();
      await temp.delete(recursive:true);
    }
  }, skip: Platform.environment['ERI_NATIVE_OFFLINE_TEST'] != '1',
      timeout: const Timeout(Duration(minutes: 1)));

  if (Platform.isWindows) {
    test('Windows drains consecutive and overlapping native releases', () async {
      MediaKit.ensureInitialized(libmpv: Platform.environment['ERI_TEST_LIBMPV']);
      for (final count in [1, 1, 2]) {
        final players = List.generate(count, (_) =>
            Player(configuration: const PlayerConfiguration(vo: 'null')));
        try {
          for (final player in players) {
            final native = player.platform as NativePlayer;
            await native.setProperty('ao', 'null');
            expect(await native.getProperty('mpv-version'), isNotEmpty);
          }
        } finally {
          for (final player in players) {
            await player.dispose();
          }
          await MediaKit.waitForPendingDisposals();
        }
      }
    }, skip: Platform.environment['ERI_NATIVE_OFFLINE_TEST'] != '1',
        timeout: const Timeout(Duration(minutes: 1)));
  }
}
