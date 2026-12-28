import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart'
    show LocalDownload;
import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/windows_vanguard.dart';
import 'package:media_kit/media_kit.dart' show VideoParams;
import 'package:path/path.dart' as p;

import 'episode_anime4k_policy.dart';
import 'episode_restoration_filters.dart';
import 'frame_assessment.dart';
import 'restoration_settings.dart';

enum RemasterEngine {
  cpu,
  ultraSd,
  cugan,
  animeVideoV3;

  bool get neural => this == cugan || this == animeVideoV3;
}

enum RemasterFailure implements Exception {
  tools,
  source,
  destination,
  unsupported,
  model,
  gpu,
  encode,
  cancelled,
}

typedef _Media = ({
  VideoSize size,
  double duration,
  double? videoDuration,
  int audio,
  int subs,
  String matrix,
  String range,
});

/// Use only local, verified downloads. Write a separate file, never modify a
/// download or its manifest, and never use shell commands or seek a network URL.
class EpisodeRemaster {
  EpisodeRemaster({required this.engine, this.temporal = true});

  final RemasterEngine engine;
  final bool temporal;
  final progress = ValueNotifier<double?>(null);
  final _children = <Process>{};
  bool _cancelled = false;
  bool _started = false;
  bool _publishing = false;
  bool _interrupted = false;

  void _compatibilityChanged() {
    if (!_publishing && VanguardGuard.shared.protected) {
      _interrupted = true;
      _stop();
    }
  }

  void cancel() {
    if (_publishing) return;
    _cancelled = true;
    _stop();
  }

  void _stop() {
    for (final child in _children) {
      child.kill(ProcessSignal.sigkill);
    }
  }

  void _check() {
    if (_cancelled) throw RemasterFailure.cancelled;
    if (_interrupted ||
        (engine != RemasterEngine.cpu && VanguardGuard.shared.blockNow)) {
      throw RemasterFailure.gpu;
    }
  }

  // Do not search the video directory, the current directory or relative PATH
  // entries for executables. In particular, never run a .cmd or .bat wrapper.
  static String? tool(String name) {
    final path = Platform.environment['PATH'] ?? '';
    for (final entry in path.split(Platform.isWindows ? ';' : ':')) {
      final root = entry.replaceAll('"', '');
      if (!p.isAbsolute(root)) continue;
      final file = File(p.join(root, Platform.isWindows ? '$name.exe' : name));
      if (file.existsSync()) return file.path;
    }
    return null;
  }

  Future<Process> _start(
    String executable,
    List<String> args,
    Directory work,
  ) async {
    _check();
    try {
      final child = await Process.start(
        executable,
        args,
        workingDirectory: work.path,
        environment: const {
          'PYTHONSAFEPATH': '1',
          'PYTHONDONTWRITEBYTECODE': '1',
        },
      );
      _children.add(child);
      unawaited(
        child.exitCode.then((_) {
          _children.remove(child);
        }),
      );
      if (_cancelled || _interrupted) child.kill(ProcessSignal.sigkill);
      return child;
    } on ProcessException {
      throw RemasterFailure.tools;
    }
  }

  Future<Uint8List> _read(
    String exe,
    List<String> args,
    Directory work,
    int limit,
  ) async {
    final child = await _start(exe, args, work);
    final errors = child.stderr.drain<void>();
    final bytes = BytesBuilder(copy: false);
    final timeout = Timer(
      const Duration(seconds: 45),
      () => child.kill(ProcessSignal.sigkill),
    );
    try {
      await for (final chunk in child.stdout) {
        if (bytes.length + chunk.length > limit) {
          child.kill(ProcessSignal.sigkill);
          throw RemasterFailure.source;
        }
        bytes.add(chunk);
      }
      final result = await child.exitCode;
      await errors;
      _check();
      if (result != 0) throw RemasterFailure.source;
      return bytes.takeBytes();
    } finally {
      timeout.cancel();
    }
  }

  List<String> _input(File file, String type) => [
    '-protocol_whitelist',
    'file',
    '-f',
    type,
    '-i',
    file.absolute.path,
  ];

  // MP4 reports seconds. FFmpeg's Matroska muxer records a per-stream
  // DURATION tag. A longer audio or subtitle track can mask truncated video.
  static double? _seconds(Object? value) {
    if (value is! String) return null;
    final parts = value.split(':');
    if (parts.length != 1 && parts.length != 3) return null;
    var total = 0.0;
    for (final part in parts) {
      final n = double.tryParse(part);
      if (n == null || !n.isFinite || n < 0) return null;
      total = total * 60 + n;
    }
    return total.isFinite ? total : null;
  }

  Future<_Media> _probe(
    String exe,
    Directory work,
    File file,
    String format,
  ) async {
    final bytes = await _read(
      exe,
      [
        '-v',
        'error',
        '-show_entries',
        'stream=codec_type,width,height,duration,color_transfer,color_range,color_space,sample_aspect_ratio:'
            'stream_tags=DURATION:stream_side_data=rotation:format=duration',
        '-of',
        'json',
        ..._input(file, format),
      ],
      work,
      256 * 1024,
    );
    final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final streams = (data['streams'] as List<dynamic>)
        .whereType<Map<String, dynamic>>();
    final video = streams.firstWhere(
      (s) => s['codec_type'] == 'video',
      orElse: () => throw RemasterFailure.source,
    );
    final width = video['width'], height = video['height'];
    if (width is! int || height is! int) throw RemasterFailure.source;
    final duration = _seconds(data['format']?['duration']) ?? 0;
    final videoDuration =
        _seconds(video['duration']) ?? _seconds(video['tags']?['DURATION']);
    final sideData = (video['side_data_list'] as List<dynamic>?) ?? const [];
    if (width <= 0 ||
        height <= 0 ||
        width > 1920 ||
        height > 1080 ||
        duration <= 0 ||
        videoDuration == 0 ||
        const {'smpte2084', 'arib-std-b67'}.contains(video['color_transfer']) ||
        const {'bt2020nc', 'bt2020c'}.contains(video['color_space']) ||
        !const {
          null,
          '1:1',
          'N/A',
          '0:1',
        }.contains(video['sample_aspect_ratio']) ||
        sideData.any((item) => (item['rotation'] ?? 0) != 0)) {
      throw RemasterFailure.unsupported;
    }
    return (
      size: (width: width, height: height),
      duration: duration,
      videoDuration: videoDuration,
      audio: streams.where((s) => s['codec_type'] == 'audio').length,
      subs: streams.where((s) => s['codec_type'] == 'subtitle').length,
      matrix: switch (video['color_space']) {
        'bt709' => '709',
        'bt470bg' => '470bg',
        'smpte170m' => '170m',
        _ => height <= 576 ? '170m' : '709',
      },
      range: video['color_range'] == 'pc' ? 'full' : 'limited',
    );
  }

  static VideoSize fit1080(VideoSize input) {
    int even(double n) => 2 * (n / 2).round().clamp(1, 960);
    final ratio = input.width / input.height;
    return ratio >= 16 / 9
        ? (width: 1920, height: even(1920 / ratio))
        : (width: even(1080 * ratio), height: 1080);
  }

  Future<void> _shaders(
    Directory work,
    String ffmpeg,
    List<String> input,
    _Media source,
    VideoSize target,
  ) async {
    final size = source.size;
    if (size.height > 480 || size.width > 960) {
      throw RemasterFailure.unsupported;
    }
    final pixels = await _read(
      ffmpeg,
      [
        '-v',
        'error',
        '-nostdin',
        ...input,
        '-an',
        '-sn',
        '-frames:v',
        '1',
        '-pix_fmt',
        'bgr0',
        '-f',
        'rawvideo',
        'pipe:1',
      ],
      work,
      size.width * size.height * 4,
    );
    final sample = await compute(assessFrame, (
      bgr: pixels,
      width: size.width,
      height: size.height,
    ));
    final plan = planAnime4K(
      input: size,
      output: target,
      params: VideoParams(dw: size.width, dh: size.height),
      level: EpisodeAnime4K.ultraSd,
      effectiveFps: 24,
      compressed: false,
      assessment: sample,
    );
    final glsl = StringBuffer();
    for (final name in anime4KShaders(plan)) {
      final code = await rootBundle.loadString('assets/anime4k/$name');
      glsl.writeln(configureShader(code, plan.restoration!.constants(name)));
    }
    await File(
      p.join(work.path, 'restore.glsl'),
    ).writeAsString(glsl.toString());
  }

  Future<Process> _model(
    Directory work,
    File file,
    _Media source,
    VideoSize target,
  ) async {
    final exe = tool('vspipe');
    if (exe == null) throw RemasterFailure.model;
    final size = source.size;
    if (size.width > 1280 ||
        size.height > 720 ||
        size.width.isOdd ||
        size.height.isOdd) {
      throw RemasterFailure.unsupported;
    }
    final four =
        size.height <= 480 &&
        size.width <= 960 &&
        target.height * 5 > size.height * 12 &&
        target.width * 5 > size.width * 12;
    final script = File(p.join(work.path, 'remaster.vpy'));
    await script.writeAsString(
      await rootBundle.loadString('assets/anime4k/Remaster.vpy'),
    );
    return _start(exe, [
      '-r',
      '1',
      '-c',
      'mkv',
      '-a',
      'local_episode=${file.absolute.path}',
      '-a',
      'name=${engine.name}',
      '-a',
      'factor=${four ? 4 : 2}',
      '-a',
      'coefficients=${source.matrix}',
      '-a',
      'signal=${source.range}',
      script.path,
      '-',
    ], work);
  }

  Future<void> _encode(
    Directory work,
    String ffmpeg,
    LocalDownload local,
    List<String> input,
    _Media source,
    VideoSize target,
    File output,
  ) async {
    final ultra = engine == RemasterEngine.ultraSd;
    if (ultra) await _shaders(work, ffmpeg, input, source, target);
    final audio = local.audio;
    final subtitles = local.subtitles.keys.toList();
    final videoIndex = engine.neural
        ? 1 + (audio == null ? 0 : 1) + subtitles.length
        : 0;
    final filters = [
      if (engine == RemasterEngine.cpu)
        'deblock=filter=weak:block=8:alpha=0.07:beta=0.04:gamma=0.03:delta=0.03',
      if (temporal) temporalFilter,
      if (engine == RemasterEngine.cpu) 'chromanr=thres=22:sizew=2:sizeh=2',
      if (ultra) ...[
        'format=yuv420p',
        'hwupload',
        'libplacebo=w=${target.width}:h=${target.height}:custom_shader_path=restore.glsl:'
            'deband=1:deband_iterations=1:deband_threshold=3:downscaler=spline36',
        'hwdownload',
        'format=yuv420p',
      ] else ...[
        'scale=${target.width}:${target.height}:flags=lanczos',
        'cas=strength=0.18',
      ],
      'setsar=1',
    ];
    final args = [
      '-hide_banner',
      '-nostdin',
      '-n',
      '-loglevel',
      'error',
      '-xerror',
      '-progress',
      'pipe:1',
      '-nostats',
      if (ultra) ...[
        '-init_hw_device',
        'vulkan=vk:0',
        '-filter_hw_device',
        'vk',
      ],
      ...input,
      if (audio != null) ..._input(audio, 'mov'),
      for (final sub in subtitles) ..._input(sub, 'webvtt'),
      if (engine.neural) ...['-f', 'matroska', '-i', 'pipe:0'],
      '-map',
      '$videoIndex:v:0',
      '-map',
      '0:a?',
      '-map',
      '0:s?',
      if (audio != null) ...['-map', '1:a:0'],
      for (var i = 0; i < subtitles.length; i++) ...[
        '-map',
        '${i + (audio == null ? 1 : 2)}:s:0',
      ],
      '-map_metadata',
      '-1',
      '-map_chapters',
      '0',
      for (var i = 0; i < subtitles.length; i++) ...[
        '-metadata:s:s:${i + source.subs}',
        'title=${local.subtitles[subtitles[i]]}',
      ],
      '-vf',
      filters.join(','),
      '-fps_mode:v',
      'passthrough',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-preset',
      'fast',
      '-crf',
      '17',
      '-threads:v',
      '4',
      '-c:a',
      'copy',
      '-c:s',
      'srt',
      '-f',
      'matroska',
      output.path,
    ];
    final model = engine.neural
        ? await _model(work, local.file, source, target)
        : null;
    final diagnostics = model?.stderr.drain<void>();
    final child = await _start(ffmpeg, args, work);
    var filterError = false;
    final errors = child.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          // libplacebo may disable a failed hook while FFmpeg still exits zero.
          if (ultra && line.trim().isNotEmpty) filterError = true;
        });
    final updates = child.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((line) {
          if (_cancelled || !line.startsWith('out_time_us=')) return;
          final us = int.tryParse(line.substring('out_time_us='.length));
          if (us != null) {
            progress.value = (us / 1000000 / source.duration).clamp(0.0, .99);
          }
        });
    Future<void> pipe() async {
      if (model == null) return;
      try {
        await child.stdin.addStream(model.stdout);
        await child.stdin.close();
      } catch (error) {
        // Cancellation or an early encoder exit can close the sink while
        // VSPipe is sending a frame. Drain both processes before cleanup.
        if (error is! IOException && error is! StateError) rethrow;
        model.kill(ProcessSignal.sigkill);
        child.kill(ProcessSignal.sigkill);
      }
    }

    await Future.wait([errors, updates, pipe(), ?diagnostics]);
    final result = await child.exitCode;
    final modelResult = await model?.exitCode;
    _check();
    if (modelResult != null && modelResult != 0) throw RemasterFailure.model;
    if (filterError || (ultra && result != 0)) throw RemasterFailure.gpu;
    if (result != 0) throw RemasterFailure.encode;
  }

  Future<void> _validateLocal(LocalDownload local) async {
    final folder = local.file.parent.absolute;
    final files = [local.file, ?local.audio, ...local.subtitles.keys];
    for (final file in files) {
      if (!p.equals(file.parent.absolute.path, folder.path) ||
          await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file) {
        throw RemasterFailure.source;
      }
    }
    if (p.basename(local.file.path) == 'episode.mp4') {
      if (!await EpisodeDownloadTransport.validMp4(local.file)) {
        throw RemasterFailure.source;
      }
      return;
    }
    if (p.basename(local.file.path) != 'episode.m3u8' ||
        await local.file.length() > 1024 * 1024) {
      throw RemasterFailure.source;
    }
    final names = <String>{};
    await for (final file in folder.list(followLinks: false)) {
      if (file is File) names.add(p.basename(file.path));
    }
    if (!EpisodeDownloadTransport.validLocalPlaylist(
      await local.file.readAsString(),
      names,
    )) {
      throw RemasterFailure.source;
    }
  }

  Future<File> export({
    required LocalDownload local,
    required File destination,
    required Directory library,
  }) async {
    if (_started) throw StateError('One export per job');
    _started = true;
    _check();
    if (isStoreEdition || (!Platform.isWindows && !Platform.isLinux)) {
      throw RemasterFailure.unsupported;
    }
    final ffmpeg = tool('ffmpeg'), ffprobe = tool('ffprobe');
    if (ffmpeg == null || ffprobe == null) throw RemasterFailure.tools;
    Directory? work;
    if (engine != RemasterEngine.cpu) {
      VanguardGuard.shared.addListener(_compatibilityChanged);
    }
    try {
      await _validateLocal(local);
      final sourceRoot = await library.resolveSymbolicLinks();
      if (!p.isWithin(sourceRoot, await local.file.resolveSymbolicLinks())) {
        throw RemasterFailure.source;
      }
      final parent = Directory(await destination.parent.resolveSymbolicLinks());
      final target = File(p.join(parent.path, p.basename(destination.path)));
      if (p.isWithin(sourceRoot, target.path) ||
          p.extension(target.path).toLowerCase() != '.mkv' ||
          await FileSystemEntity.type(target.path, followLinks: false) !=
              FileSystemEntityType.notFound) {
        throw RemasterFailure.destination;
      }
      work = await parent.createTemp('.sameeri-remaster-');
      final output = File(p.join(work.path, 'video.mkv'));
      final format = p.extension(local.file.path) == '.m3u8' ? 'hls' : 'mov';
      final source = await _probe(ffprobe, work, local.file, format);
      final size = fit1080(source.size);
      await _encode(
        work,
        ffmpeg,
        local,
        _input(local.file, format),
        source,
        size,
        output,
      );
      final verified = await _probe(ffprobe, work, output, 'matroska');
      final expectedTime = source.videoDuration ?? source.duration;
      final actualTime = verified.videoDuration ?? verified.duration;
      final tolerance = (expectedTime * .03).clamp(.12, 1.0);
      if (verified.size != size ||
          (source.duration - verified.duration).abs() > 1.0 ||
          (expectedTime - actualTime).abs() > tolerance ||
          verified.audio != source.audio + (local.audio == null ? 0 : 1) ||
          verified.subs != source.subs + local.subtitles.length) {
        throw RemasterFailure.encode;
      }
      _check();
      _publishing = true;
      // Exclusive creation also handles a competing export or a file created
      // during the encode. Rename only over the placeholder we just reserved.
      await target.create(exclusive: true);
      try {
        await output.rename(target.path);
      } on FileSystemException {
        if (await target.exists() && await target.length() == 0) {
          await target.delete();
        }
        rethrow;
      }
      progress.value = 1;
      return target;
    } on RemasterFailure {
      if (_cancelled) throw RemasterFailure.cancelled;
      rethrow;
    } on FileSystemException {
      throw _cancelled
          ? RemasterFailure.cancelled
          : RemasterFailure.destination;
    } on FormatException {
      throw RemasterFailure.source;
    } finally {
      if (engine != RemasterEngine.cpu) {
        VanguardGuard.shared.removeListener(_compatibilityChanged);
      }
      _stop();
      await Future.wait(_children.map((child) => child.exitCode).toList());
      if (work != null && await work.exists()) {
        await work.delete(recursive: true);
      }
    }
  }
}
