import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/services/media/hls_segment_timeline.dart';

/// A single local VOD playlist. Only the source of *future* segment requests
/// changes. The demuxer keeps the packets already queued for video and audio.
class HlsSegmentSession {
  HlsSegmentSession._(this.master, this._headers, this._client, this._active);
  final HlsSourceManifest master;
  final Map<String, String> _headers;
  final HttpClient _client;
  final bool Function() _active;
  final _tracks = <int, HlsSegmentTimeline>{};
  final _failed = <int>{};
  final _random = Random.secure();
  late final _key = base64Url.encode(List.generate(24, (_) => _random.nextInt(256)));
  HttpServer? _server;
  bool _closed = false;
  int _pending = 0;
  int _received = 0;
  HlsTsBoundary? _reference;
  int? _verified;
  late int _target;
  late final Uri url;
  late final String _playlist;
  int get current => _target;
  List<int> get rates => _tracks.keys.where((b) => !_failed.contains(b)).toList()..sort();

  static const _timeout = Duration(seconds: 4);
  static const _maxSegment = 8 * 1024 * 1024;
  static const _allowedHeaders = {
    'accept',
    'user-agent',
    'referer',
    'origin',
    'authorization',
    'cookie',
    'accept-language',
  };
  bool get _alive => !_closed && _active();

  static Future<HlsSegmentSession?> open(
    HlsSourceManifest master,
    Map<String, String> headers, {
    required bool Function() active,
    bool allowLoopbackForTests = false,
    Duration budget = const Duration(milliseconds: 1200),
  }) async {
    final variants = master.variants;
    if (!active() ||
        variants.length < 2 ||
        variants.length > 6 ||
        !EpisodeDownloadTransport.validUri(master.master) ||
        headers.keys.any((k) => !_allowedHeaders.contains(k.toLowerCase()))) {
      return null;
    }
    final peaks = <int>{};
    for (final variant in variants) {
      final q = variant.quality, peak = q.bandwidth;
      if (!variant.independent ||
          peak == null ||
          !peaks.add(peak) ||
          !EpisodeDownloadTransport.validUri(variant.uri) ||
          !HlsSourceManifest.sameOrigin(master.master, variant.uri) ||
          (q.codec != null && q.codec != 'H.264') ||
          (q.videoRange ?? 'SDR') != 'SDR') {
        return null;
      }
    }
    final transport = EpisodeDownloadTransport(allowLoopbackForTests: allowLoopbackForTests);
    final session = HlsSegmentSession._(
      master,
      Map.unmodifiable(headers),
      transport.openMediaClient(timeout: _timeout)..maxConnectionsPerHost = 3,
      active,
    );
    try {
      await session._prepare().timeout(budget);
      if (!session._alive) throw const FormatException();
      return session;
    } catch (_) {
      await session.close();
      return null;
    }
  }

  Future<void> _prepare() async {
    final tracks = await Future.wait(
      master.variants.map((variant) async {
        final bytes = await _fetch(variant.uri, HlsSourceManifest.maxBytes);
        final timeline = HlsSegmentTimeline.parse(variant.uri, utf8.decode(bytes));
        if (timeline == null) throw const FormatException();
        return (variant.quality.bandwidth!, timeline);
      }),
      eagerError: true,
    );
    for (final (peak, timeline) in tracks) {
      if (!timeline.alignedWith(tracks.first.$2) || peak * timeline.target > _maxSegment * 8) {
        throw const FormatException();
      }
      _tracks[peak] = timeline;
    }
    if (!_alive) throw const FormatException();
    _target = rates.last;
    _playlist = tracks.first.$2.playlist();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (!_alive) {
      await server.close(force: true);
      throw const FormatException();
    }
    _server = server;
    server.idleTimeout = const Duration(seconds: 8);
    url = Uri.parse('http://127.0.0.1:${server.port}/$_key/video.m3u8');
    server.listen(_serve, onError: (Object _) => unawaited(close()));
  }

  Future<Uint8List> _fetch(Uri uri, int limit, {int? requestedPeak}) async {
    if (!_alive ||
        !HlsSourceManifest.sameOrigin(master.master, uri) ||
        !EpisodeDownloadTransport.validUri(uri)) {
      throw const FormatException();
    }
    final request = await _client.getUrl(uri).timeout(_timeout);
    if (!_alive) {
      request.abort();
      throw const FormatException();
    }
    request.followRedirects = false;
    _headers.forEach(request.headers.set);
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final response = await request.close().timeout(
      _timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('HLS response');
      },
    );
    final length = response.contentLength;
    final bytes = BytesBuilder(copy: false);
    // Enter the stream even on bad status so rejecting it cancels the body.
    await for (final chunk in response.timeout(_timeout)) {
      if (!_alive ||
          response.statusCode != 200 ||
          length > limit ||
          bytes.length + chunk.length > limit) {
        throw const FormatException();
      }
      bytes.add(chunk);
      if (requestedPeak != null) {
        _received += chunk.length;
        // A nearly complete fragment is cheaper to finish. If a large high
        // rendition is still in flight when the reserve drops, replace it at
        // the same index before any of its bytes enter the player's queue.
        if (current < requestedPeak && length - bytes.length > 256 * 1024) {
          throw const FormatException('Rendition changed');
        }
      }
    }
    if (bytes.isEmpty || length >= 0 && bytes.length != length) throw const FormatException();
    return bytes.takeBytes();
  }

  // Count upstream bytes, not transfers from loopback into mpv.
  int takeReceived() {
    final n = _received;
    _received = 0;
    return n;
  }

  void select(int peak) {
    if (_tracks.containsKey(peak) && !_failed.contains(peak)) _target = peak;
  }

  Future<Uint8List> _segment(int index) async {
    var peak = current;
    for (var attempt = 0; attempt < 2; attempt++) {
      final track = _tracks[peak]!;
      try {
        final data = await _fetch(track.urls[index], _maxSegment, requestedPeak: peak);
        final boundary = HlsTsBoundary.read(data, track.starts[index]);
        if (boundary == null || _reference?.matches(boundary) == false) {
          throw const FormatException();
        }
        _reference ??= boundary;
        if (peak == current) _verified = peak;
        return data;
      } catch (_) {
        if (!_alive || attempt > 0) rethrow;
        if (peak == current) {
          final fallback = _verified != peak
              ? _verified
              : rates.reversed.where((b) => b < peak).firstOrNull;
          if (fallback == null) rethrow;
          _failed.add(peak);
          _target = fallback;
        }
        peak = current;
      }
    }
    throw const FormatException();
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.path;
    final token = '/$_key/';
    var counted = false;
    try {
      // No arbitrary URL, local path, request headers or query parameters
      // can be supplied by a client. This endpoint is private to this play.
      if (!_alive ||
          request.method != 'GET' ||
          request.headers.host != '127.0.0.1' ||
          request.headers.port != url.port ||
          request.headers['origin'] != null ||
          !path.startsWith(token) ||
          request.uri.hasQuery) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      response.headers.set('Cache-Control', 'no-store');
      if (path == url.path) {
        response.headers.contentType = ContentType.parse('application/vnd.apple.mpegurl');
        response.add(utf8.encode(_playlist));
        return;
      }
      final match = RegExp(r'^(\d{1,4})\.ts$').firstMatch(path.substring(token.length));
      final index = int.tryParse(match?.group(1) ?? '');
      if (index == null || index >= _tracks.values.first.urls.length) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (_pending >= 3) {
        response.statusCode = HttpStatus.serviceUnavailable;
        return;
      }
      _pending++;
      counted = true;
      final data = await _segment(index);
      response.headers.contentType = ContentType('video', 'mp2t');
      response.contentLength = data.length;
      response.add(data);
    } catch (_) {
      if (!_closed) response.statusCode = HttpStatus.badGateway;
      // Fail fast on disguised media instead of trying every segment of
      // an incompatible playlist during the initial decoder probe.
      if (_reference == null) unawaited(close());
    } finally {
      try {
        await response.close();
      } catch (_) {
        /* Cancelled read or player shutdown. */
      }
      if (counted) _pending--;
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    await _server?.close(force: true);
  }
}
