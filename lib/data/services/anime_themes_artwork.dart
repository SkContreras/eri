import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/models/anime_theme.dart';

class _ArtworkRequest {
  final scope = DiscoverCancellation();
  late final Future<Uint8List?> image;
  int listeners = 0;
}

/// Creates a still without starting or seeking the music player. Only a bounded
/// prefix of the public AnimeThemes WebM reaches the local decoder.
class AnimeThemesArtwork {
  static final shared = AnimeThemesArtwork();
  static const _prefixLimit = 2 * 1024 * 1024;
  static const _frameLimit = 256 * 1024;
  static const _timeout = Duration(seconds: 10);

  final _scheduler = DiscoverRequestScheduler(
    concurrency: 2,
    operationTimeout: _timeout,
  );
  final _frames = <Uri, Uint8List>{};
  final _pending = <Uri, _ArtworkRequest>{};
  bool _decoderMissing = false;

  /// Reuse a still already decoded for the queue without opening the video.
  Uint8List? cached(AnimeTheme theme) =>
      theme.spoiler ? null : _frames[AnimeTheme.trustedMediaUri(theme.videoUrl)];

  Future<Uint8List?> load(AnimeTheme theme, DiscoverCancellation scope) async {
    final video = AnimeTheme.trustedMediaUri(theme.videoUrl);
    if (_decoderMissing ||
        !(Platform.isLinux || Platform.isWindows || Platform.isMacOS) ||
        theme.spoiler ||
        video == null ||
        video.host != 'v.animethemes.moe' ||
        !video.path.endsWith('.webm')) {
      return null;
    }
    if (scope.cancelled) return null;
    final cached = _frames.remove(video);
    if (cached != null) {
      _frames[video] = cached;
      return cached;
    }
    // The player, queue and gallery can request the same frame in one build.
    // Share the small capture until its last visible subscriber goes away.
    final job = _pending.putIfAbsent(video, () {
      final request = _ArtworkRequest();
      request.image = _captureOnce(video, request.scope).whenComplete(() {
        if (identical(_pending[video], request)) _pending.remove(video);
      });
      return request;
    });
    job.listeners++;
    final cancelled = Completer<Uint8List?>();
    final detach = scope.onCancel((_) => cancelled.complete(null));
    try {
      return await Future.any([job.image, cancelled.future]);
    } finally {
      detach();
      if (--job.listeners == 0 && identical(_pending[video], job)) {
        _pending.remove(video);
        job.scope.cancel();
      }
    }
  }

  Future<Uint8List?> _captureOnce(Uri video, DiscoverCancellation scope) async {
    try {
      return await _scheduler.schedule<Uint8List?>(video, scope, () async {
        if (_decoderMissing) return null;
        final operation = DiscoverCancellation.current!;
        final bytes = await _capture(video, operation);
        operation.throwIfCancelled();
        if (bytes != null) {
          _frames[video] = bytes;
          if (_frames.length > 40) _frames.remove(_frames.keys.first);
        }
        return bytes;
      });
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _capture(Uri video, DiscoverCancellation operation) async {
    final Process process;
    try {
      process = await Process.start('ffmpeg', [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        '-protocol_whitelist',
        'pipe',
        '-threads',
        '1',
        '-max_pixels',
        '8294400',
        '-f',
        'matroska',
        '-i',
        'pipe:0',
        '-an',
        '-frames:v',
        '1',
        '-vf',
        r'scale=320:180:force_original_aspect_ratio=increase,crop=320:180,setsar=1,select=gte(t\,0.65),thumbnail=36',
        '-threads:v',
        '1',
        '-f',
        'image2pipe',
        '-c:v',
        'png',
        'pipe:1',
      ], runInShell: false);
    } on ProcessException {
      _decoderMissing = true;
      return null;
    }

    final http = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    final detach = operation.onCancel((_) {
      http.close(force: true);
      process.kill();
    });
    final output = _readFrame(process.stdout);
    final errors = process.stderr.drain<void>();
    try {
      try {
        operation.throwIfCancelled();
        final request = await http.getUrl(video);
        request.followRedirects = false;
        request.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=0-${_prefixLimit - 1}',
        );
        final response = await request.close();
        if (response.statusCode != HttpStatus.partialContent &&
            response.statusCode != HttpStatus.ok) {
          return null;
        }
        final prefix = BytesBuilder(copy: false);
        await for (final chunk in response) {
          operation.throwIfCancelled();
          final remaining = _prefixLimit - prefix.length;
          final length = chunk.length.clamp(0, remaining);
          prefix.add(length == chunk.length ? chunk : chunk.sublist(0, length));
          if (prefix.length == _prefixLimit) break;
        }
        operation.throwIfCancelled();
        process.stdin.add(prefix.takeBytes());
      } finally {
        http.close(force: true);
        try {
          await process.stdin.close();
        } on Exception {
          // The decoder can close its input as soon as the first frame is ready.
        }
      }
      await process.exitCode;
      final bytes = await output;
      return bytes.isEmpty ? null : bytes;
    } finally {
      process.kill();
      await errors;
      await output;
      detach();
    }
  }

  Future<Uint8List> _readFrame(Stream<List<int>> stream) async {
    final bytes = BytesBuilder(copy: false);
    var oversized = false;
    await for (final chunk in stream) {
      if (bytes.length + chunk.length > _frameLimit) oversized = true;
      if (!oversized) bytes.add(chunk);
    }
    return oversized ? Uint8List(0) : bytes.takeBytes();
  }
}
