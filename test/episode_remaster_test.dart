import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/dialogs/remaster_dialog.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/services/media/episode_remaster.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('1080p export preserves display aspect and even dimensions', () {
    expect(EpisodeRemaster.fit1080((width: 320, height: 240)), (
      width: 1440,
      height: 1080,
    ));
    expect(EpisodeRemaster.fit1080((width: 640, height: 360)), (
      width: 1920,
      height: 1080,
    ));
    expect(EpisodeRemaster.fit1080((width: 960, height: 400)), (
      width: 1920,
      height: 800,
    ));
    expect(
      EpisodeRemaster.fit1080((width: 568, height: 320)).width.isEven,
      isTrue,
    );
  });

  testWidgets(
    'the export dialog exposes all engines and its dependencies on compact windows',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(460, 580);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final manager = EpisodeDownloadManager(
        directory: () => Directory.systemTemp,
        resolver: (_, _) async* {},
      );
      addTearDown(manager.dispose);
      final entry = DownloadEntry(
        id: 'test',
        title: 'Prueba',
        group: 'Vídeos',
        episode: '2',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RemasterDialog(entry: entry, manager: manager, spanish: true),
          ),
        ),
      );
      expect(find.text('Guardar copia…'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('export-engine')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ultra SD').last, findsOneWidget);
      expect(find.textContaining('Real-CUGAN').last, findsOneWidget);
      await tester.tap(find.textContaining('Real-ESRGAN').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('BestSource'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  final ffmpeg = EpisodeRemaster.tool('ffmpeg');
  final probe = EpisodeRemaster.tool('ffprobe');
  final canEncode =
      ffmpeg != null &&
      probe != null &&
      (Platform.isLinux || Platform.isWindows);
  group('local FFmpeg integration', skip: !canEncode, () {
    late Directory root, library;
    late File original, output;
    late LocalDownload local;

    Future<void> encode(List<String> args) async {
      final result = await Process.run(ffmpeg!, [
        '-v',
        'error',
        '-nostdin',
        ...args,
      ], workingDirectory: library.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    Future<List<String>> tracks(File file) async {
      final result = await Process.run(probe!, [
        '-v',
        'error',
        '-of',
        'json',
        '-show_entries',
        'stream=codec_type,codec_name,width,height',
        file.path,
      ]);
      expect(result.exitCode, 0);
      final streams =
          jsonDecode(result.stdout as String)['streams'] as List<dynamic>;
      expect(streams.first['width'], 1440);
      expect(streams.first['height'], 1080);
      return [for (final stream in streams) stream['codec_name'] as String];
    }

    Future<File> run(EpisodeRemaster job, [File? destination]) => job.export(
      local: local,
      destination: destination ?? output,
      library: library,
    );

    setUp(() async {
      root = await Directory.systemTemp.createTemp('sameeri prueba ñ ');
      library = await Directory(p.join(root.path, 'library')).create();
      original = File(p.join(library.path, 'episode.mp4'));
      output = File(p.join(root.path, 'Una copia ＆ canción.mkv'));
      await encode([
        '-f',
        'lavfi',
        '-i',
        'testsrc2=size=160x120:rate=24',
        '-frames:v',
        '8',
        '-c:v',
        'libx264',
        '-pix_fmt',
        'yuv420p',
        original.path,
      ]);
      local = LocalDownload(original, const {});
    });
    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test(
      'exports a verified MKV with alternate audio and subtitles, keeping the original intact',
      () async {
        final audio = File(p.join(library.path, 'audio.m4a'));
        await encode([
          '-f',
          'lavfi',
          '-i',
          'anullsrc=r=48000:cl=stereo',
          '-t',
          '0.333',
          '-c:a',
          'aac',
          audio.path,
        ]);
        final sub = await File(
          p.join(library.path, 'sub-0.vtt'),
        ).writeAsString('WEBVTT\n\n00:00:00.000 --> 00:00:00.300\nPrueba\n');
        local = LocalDownload(original, {sub: 'Español'}, audio: audio);
        final before = await original.readAsBytes();
        final job = EpisodeRemaster(engine: RemasterEngine.cpu);
        final saved = await run(job);
        expect(saved.path, await output.resolveSymbolicLinks());
        expect(await tracks(saved), ['h264', 'aac', 'subrip']);
        expect(await original.readAsBytes(), before);
        expect(job.progress.value, 1);
        expect(await root.list().length, 2);
      },
    );

    test(
      'refuses an existing destination or a path in the managed library',
      () async {
        await output.writeAsString('existing');
        for (final file in [output, File(p.join(library.path, 'copy.mkv'))]) {
          await expectLater(
            run(EpisodeRemaster(engine: RemasterEngine.cpu), file),
            throwsA(RemasterFailure.destination),
          );
        }
        expect(await output.readAsString(), 'existing');
        expect(await library.list().length, 1);
      },
    );

    test(
      'cancellation after encoding starts leaves neither a partial output nor a lost source',
      () async {
        final job = EpisodeRemaster(engine: RemasterEngine.cpu);
        job.progress.addListener(job.cancel);
        await expectLater(run(job), throwsA(RemasterFailure.cancelled));
        expect(await root.list().length, 1);
        expect(await original.exists(), isTrue);
      },
    );

    test(
      'remote playlist references are rejected before launching a decoder',
      () async {
        final playlist = await File(p.join(library.path, 'episode.m3u8'))
            .writeAsString(
              '#EXTM3U\n#EXT-X-TARGETDURATION:3\n#EXTINF:3,\nhttps://invalid.example/seg.ts\n#EXT-X-ENDLIST\n',
            );
        local = LocalDownload(playlist, {});
        await expectLater(
          run(EpisodeRemaster(engine: RemasterEngine.cpu)),
          throwsA(RemasterFailure.source),
        );
        expect(await output.exists(), isFalse);
      },
    );

    Future<void> localHls() async {
      await encode([
        '-i',
        original.path,
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=48000:cl=stereo',
        '-t',
        '0.333',
        '-map',
        '0:v:0',
        '-map',
        '1:a:0',
        '-c:v',
        'copy',
        '-c:a',
        'aac',
        '-f',
        'mpegts',
        p.join(library.path, 'seg-00000.ts'),
      ]);
      final playlist = await File(p.join(library.path, 'episode.m3u8'))
          .writeAsString(
            '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:1\n#EXTINF:0.333,\nseg-00000.ts\n#EXT-X-ENDLIST\n',
          );
      local = LocalDownload(playlist, {});
    }

    test(
      'a local HLS rendition retains its original audio and aspect',
      () async {
        await localHls();
        final saved = await run(
          EpisodeRemaster(engine: RemasterEngine.cpu, temporal: false),
        );
        expect(await tracks(saved), ['h264', 'aac']);
      },
    );

    test(
      'NCNN reads a managed local HLS playlist and preserves embedded audio',
      () async {
        await localHls();
        final saved = await run(
          EpisodeRemaster(engine: RemasterEngine.animeVideoV3, temporal: false),
        );
        expect(await tracks(saved), ['h264', 'aac']);
        expect(await library.list().length, 3);
      },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: Platform.environment['ERI_TEST_NCNN_EXPORT'] != '1',
    );

    test(
      'NCNN cancellation stops both processes without publishing a partial file',
      () async {
        final job = EpisodeRemaster(engine: RemasterEngine.animeVideoV3);
        job.progress.addListener(job.cancel);
        await expectLater(run(job), throwsA(RemasterFailure.cancelled));
        expect(await root.list().length, 1);
        expect(await library.list().length, 1);
        expect(await original.exists(), isTrue);
      },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: Platform.environment['ERI_TEST_NCNN_EXPORT'] != '1',
    );

    test(
      'Ultra SD runs the packaged shaders in a Vulkan libplacebo export',
      () async {
        final saved = await run(
          EpisodeRemaster(engine: RemasterEngine.ultraSd),
        );
        expect(await tracks(saved), ['h264']);
      },
      skip: Platform.environment['ERI_TEST_VULKAN_EXPORT'] != '1',
    );

    for (final engine in RemasterEngine.values.where((e) => e.neural)) {
      test(
        'NCNN ${engine.name} exports all frames and a separate audio track',
        () async {
          final audio = File(p.join(library.path, 'audio.m4a'));
          await encode([
            '-f',
            'lavfi',
            '-i',
            'anullsrc=r=48000:cl=stereo',
            '-t',
            '0.333',
            '-c:a',
            'aac',
            audio.path,
          ]);
          local = LocalDownload(original, const {}, audio: audio);
          final job = EpisodeRemaster(engine: engine);
          final saved = await run(job);
          expect(await tracks(saved), ['h264', 'aac']);
          // Muxers may retain a negative AAC priming packet or shift the
          // timeline by 1024/48000 s. Compare against the same muxer without
          // inference, including the audio packets and their relative offset.
          final reference = File(p.join(root.path, 'reference.mkv'));
          await encode([
            '-i',
            original.path,
            '-i',
            audio.path,
            '-map',
            '0:v:0',
            '-map',
            '1:a:0',
            '-c',
            'copy',
            reference.path,
          ]);
          Future<List<double>> timeline(File file, String stream) async {
            final pts = await Process.run(probe!, [
              '-v',
              'error',
              '-select_streams',
              stream,
              '-show_entries',
              'packet=pts_time',
              '-of',
              'json',
              file.path,
            ]);
            expect(pts.exitCode, 0);
            final packets =
                jsonDecode(pts.stdout as String)['packets'] as List<dynamic>;
            return [
              for (final p in packets) double.parse(p['pts_time'] as String),
            ]..sort();
          }

          final frames = await timeline(saved, 'v:0');
          final expected = await timeline(reference, 'v:0');
          expect(frames, hasLength(8));
          expect(expected, hasLength(8));
          expect(
            await timeline(saved, 'a:0'),
            await timeline(reference, 'a:0'),
          );
          for (final (index, time) in frames.indexed) {
            expect(time, closeTo(expected[index], .002));
            expect(time - frames.first, closeTo(index / 24, .002));
          }
          expect(job.progress.value, 1);
          expect(await library.list().length, 2);
        },
        timeout: const Timeout(Duration(minutes: 3)),
        skip: Platform.environment['ERI_TEST_NCNN_EXPORT'] != '1',
      );
    }

    test(
      'missing AI dependencies fail explicitly and never save a substitute',
      () async {
        await expectLater(
          run(EpisodeRemaster(engine: RemasterEngine.cugan)),
          throwsA(RemasterFailure.model),
        );
        expect(await root.list().length, 1);
        expect(await original.exists(), isTrue);
      },
      skip: Platform.environment['ERI_TEST_MISSING_MODEL'] != '1',
    );
  });
}
