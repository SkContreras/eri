import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/mega_playback.dart';
import 'package:jiruhub/services/media/episode_stream_startup.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'native player decodes and seeks through the MEGA session',
    () async {
      MediaKit.ensureInitialized(
        libmpv: Platform.environment['ERI_TEST_LIBMPV'],
      );
      final temp = await Directory.systemTemp.createTemp('mega-test-');
      final file = File(p.join(temp.path, 'video.mp4'));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final player = Player(
        configuration: const PlayerConfiguration(vo: 'null'),
      );
      final bridge = MegaPlayback(
        launch: (cwd) => Process.start(
          p.join(
            Platform.environment['FLUTTER_ROOT']!,
            'bin',
            'cache',
            'dart-sdk',
            'bin',
            Platform.isWindows ? 'dart.exe' : 'dart',
          ),
          [
            p.absolute('test/mega_session_check.dart'),
            'http://127.0.0.1:${server.port}/video.mp4',
          ],
          workingDirectory: cwd,
        ),
      );
      try {
        final result = await Process.run('ffmpeg', [
          '-loglevel',
          'error',
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=160x90:rate=24',
          '-t',
          '8',
          '-c:v',
          'libx264',
          '-g',
          '24',
          '-movflags',
          '+faststart',
          file.path,
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        final bytes = await file.readAsBytes();
        server.listen((r) async {
          final out = r.response;
          final range = r.headers.value('range');
          final start = range == null
              ? 0
              : int.parse(range.split('=').last.split('-').first);
          out.headers.set('content-type', 'video/mp4');
          out.headers.set('accept-ranges', 'bytes');
          if (range != null) {
            out.statusCode = 206;
            out.headers.set(
              'content-range',
              'bytes $start-${bytes.length - 1}/${bytes.length}',
            );
          }
          out.contentLength = bytes.length - start;
          out.add(bytes.sublist(start));
          await out.close();
        });
        final native = player.platform as NativePlayer;
        await native.setProperty('vid', 'auto');
        await native.setProperty('ao', 'null');
        final link = await bridge.open(
          'https://mega.nz/embed/abcdefgh#${'a' * 43}',
        );
        expect(link, isNotNull);
        expect(
          await startEpisodeStream(player, link!, {}, active: () => true),
          isTrue,
        );
        await player.seek(const Duration(seconds: 5));
        await player.stream.position
            .firstWhere((d) => d.inSeconds >= 5)
            .timeout(const Duration(seconds: 5));
        expect(player.state.width, 160);
      } finally {
        await player.dispose();
        bridge.reset();
        await server.close(force: true);
        await temp.delete(recursive: true);
      }
    },
    skip:
        Platform.environment['ERI_NATIVE_OFFLINE_TEST'] != '1' ||
        !Platform.isWindows,
  );
}
