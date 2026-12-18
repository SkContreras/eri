import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:jiruhub/data/services/episode_download_transport.dart';
import 'package:jiruhub/data/services/episode_playback_options.dart';
import 'package:jiruhub/data/services/public_source_page.dart';

/// Give the native decoder a single temporary loopback URL. The upstream
/// client pins each connection to a checked public address and verifies TLS.
/// No extension-supplied credentials, playlists or redirects reach the player.
final class GuardedMp4Session {
  GuardedMp4Session._(this._server, this._client, this._media, this._referer) {
    final random = Random.secure();
    final id = base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
    url = Uri(
      scheme: 'http',
      host: _server.address.address,
      port: _server.port,
      path: '/$id/video.mp4',
    );
    _server.listen(_serve);
  }

  static const _timeout = Duration(seconds: 10);
  static final _range = RegExp(r'^bytes=(\d{1,18})-(\d{0,18})$');
  static final _contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');
  final HttpServer _server;
  final HttpClient _client;
  final Uri _media;
  final String? _referer;
  late final Uri url;
  var _busy = 0;
  var _closed = false;
  var _verified = false;

  static Future<GuardedMp4Session> bind(
    String address,
    Map<String, String> headers, {
    EpisodeDownloadTransport? transport,
  }) async {
    if (!EpisodePlaybackOptions.alternateMp4(address)) {
      throw const FormatException('Unsupported media address');
    }
    final raw = headers.entries
        .where((e) => e.key.toLowerCase() == 'referer')
        .firstOrNull
        ?.value;
    final ref = raw == null ? null : Uri.tryParse(raw);
    final referer =
        ref != null &&
            ref.scheme == 'https' &&
            ref.port == 443 &&
            PublicSourcePage.validUri(ref)
        ? '${ref.origin}/'
        : null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.idleTimeout = _timeout;
    try {
      final client = (transport ?? EpisodeDownloadTransport()).openMediaClient(
        timeout: _timeout,
      );
      return GuardedMp4Session._(server, client, Uri.parse(address), referer);
    } catch (_) {
      await server.close(force: true);
      rethrow;
    }
  }

  Future<void> _serve(HttpRequest request) async {
    final out = request.response;
    HttpClientRequest? upstream;
    var started = false;
    _busy++;
    try {
      if (_closed ||
          request.uri.toString() != url.path ||
          request.headers.value(HttpHeaders.hostHeader) != url.authority) {
        out.statusCode = HttpStatus.notFound;
        return;
      }
      if (!const {'GET', 'HEAD'}.contains(request.method)) {
        out.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      if (_busy > 4) {
        out.statusCode = HttpStatus.serviceUnavailable;
        return;
      }
      final range = request.headers.value(HttpHeaders.rangeHeader);
      final match = range == null ? null : _range.firstMatch(range);
      final start = int.tryParse(match?[1] ?? '') ?? 0;
      final end = int.tryParse(match?[2] ?? '');
      if ((range != null && match == null) ||
          (end != null && end < start) ||
          (start != 0 && !_verified)) {
        out.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        return;
      }
      upstream = await _client
          .openUrl(request.method, _media)
          .timeout(_timeout);
      upstream.followRedirects = false;
      upstream.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (range != null) upstream.headers.set(HttpHeaders.rangeHeader, range);
      if (_referer != null) {
        upstream.headers.set(HttpHeaders.refererHeader, _referer);
      }
      final response = await upstream.close().timeout(_timeout);
      final type = response.headers.contentType?.mimeType;
      final partial = response.statusCode == HttpStatus.partialContent;
      if ((!partial && (response.statusCode != HttpStatus.ok || start != 0)) ||
          !const {'video/mp4', 'application/octet-stream'}.contains(type) ||
          response.contentLength <= 0) {
        throw const FormatException('Expected progressive video');
      }
      if (partial) {
        final value =
            response.headers.value(HttpHeaders.contentRangeHeader) ?? '';
        final parts = _contentRange.firstMatch(value);
        if (parts == null ||
            int.parse(parts[1]!) != start ||
            int.parse(parts[2]!) != start + response.contentLength - 1 ||
            int.parse(parts[2]!) >= int.parse(parts[3]!) ||
            (end != null && int.parse(parts[2]!) > end)) {
          throw const FormatException('Invalid byte range');
        }
        out.headers.set(HttpHeaders.contentRangeHeader, value);
      }
      out.statusCode = response.statusCode;
      out.headers.contentType = ContentType('video', 'mp4');
      out.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      out.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      out.contentLength = response.contentLength;
      if (request.method == 'HEAD') {
        await response.drain<void>().timeout(_timeout);
        return;
      }
      // Hold at most the first eight bytes, including across packet boundaries.
      final prefix = <int>[];
      await for (final packet in response.timeout(_timeout)) {
        if (!started && start == 0) {
          final n = min(8 - prefix.length, packet.length);
          prefix.addAll(packet.take(n));
          if (prefix.length < 8) continue;
          if (ascii.decode(prefix.sublist(4)) != 'ftyp') {
            throw const FormatException('Missing MP4 signature');
          }
          _verified = true;
          started = true;
          out.add(prefix);
          out.add(packet.sublist(n));
        } else {
          started = true;
          out.add(packet);
        }
        // Backpressure while paused is normal. Session cancellation closes
        // both sockets, including a pending flush.
        await out.flush();
      }
      if (!started) throw const FormatException('Empty media');
    } catch (_) {
      upstream?.abort();
      if (!started) {
        out.headers.clear();
        out.statusCode = HttpStatus.badGateway;
        out.contentLength = 0;
      }
    } finally {
      _busy--;
      try {
        await out.close();
      } catch (_) {
        /* The decoder cancelled a read or seek. */
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    await _server.close(force: true);
  }
}
