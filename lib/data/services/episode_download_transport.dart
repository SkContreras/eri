import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:jiruhub/data/services/download_host_queue.dart';
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';
import 'package:jiruhub/utils/log.dart';

part 'hls_resume.dart';

class DownloadFailure implements Exception {
  const DownloadFailure(this.code, {this.unsupported = false});
  final String code;
  final bool unsupported;
}

class DownloadToken {
  bool cancelled = false;
  final _listeners = <void Function()>{};
  void check() {
    if (cancelled) throw const DownloadFailure('cancelled');
  }
  void Function() onCancel(void Function() callback) {
    if (cancelled) { callback(); return () {}; }
    _listeners.add(callback);
    return () { _listeners.remove(callback); };
  }
  void cancel() {
    if (cancelled) return;
    cancelled = true;
    for (final callback in _listeners.toList()) { callback(); }
    _listeners.clear();
  }

  Future<void> _wait(Duration delay) async {
    check();
    final done = Completer<void>();
    void wake() {
      if (!done.isCompleted) done.complete();
    }
    final timer = Timer(delay, wake);
    final detach = onCancel(wake);
    try {
      await done.future;
      check();
    } finally {
      timer.cancel();
      detach();
    }
  }
}

class DownloadSubtitle {
  const DownloadSubtitle(this.uri, this.title);
  final Uri uri;
  final String title;
}

/// A resolved HTTP download source and its required companion tracks.
class DownloadMedia {
  const DownloadMedia(this.uri, {required this.hls, this.headers = const {},
    this.subtitles = const [], this.audio, this.lowData = false, this.allowed});
  final Uri uri;
  /// Explicit external audio for the same presentation.
  final Uri? audio;
  final bool hls, lowData;
  final Map<String, String> headers;
  final List<DownloadSubtitle> subtitles;
  final bool Function()? allowed;
}

final _downloadHash = RegExp(r'^[a-f0-9]{64}$');
bool validDownloadHash(Object? value) =>
    value is String && _downloadHash.hasMatch(value);

typedef DownloadFileStamp = ({int size, DateTime modified, DateTime changed});

DownloadFileStamp downloadFileStamp(FileStat stat) =>
    (size: stat.size, modified: stat.modified, changed: stat.changed);

class DownloadResult {
  const DownloadResult(this.entry, this.files, this.subtitles, {this.audio, this.verified = const {}});
  final String entry;
  final String? audio;
  final Map<String, DownloadFileStamp> verified;
  /// Name -> (size, SHA-256). Filenames are generated locally.
  final Map<String, ({int size, String digest})> files;
  final Map<String, String> subtitles;
  int get bytes => files.values.fold(0, (int sum, f) => sum + f.size);
}

typedef DownloadProgress = void Function(int received, int? total);

/// Hash-only validator. A partial file can be appended only for the exact
/// same requested/effective representation and a verified strong HTTP ETag.
class Mp4Resume {
  Mp4Resume({required this.mediaHash, required this.effectiveHash,
    required this.etagHash, required this.total});
  final String mediaHash, effectiveHash, etagHash;
  final int total;
  int bytes = 0;
  String? partialDigest;

  Map<String, Object?>? toCheckpoint() {
    if (partialDigest == null || bytes <= 0 || bytes >= total) return null;
    return {'media': mediaHash, 'effective': effectiveHash, 'etag': etagHash,
      'total': total, 'bytes': bytes, 'digest': partialDigest};
  }

  static Mp4Resume? fromCheckpoint(Object? raw) {
    if (raw is! Map) return null;
    final total = raw['total'], bytes = raw['bytes'];
    if (total is! int || bytes is! int || bytes <= 0 || bytes >= total ||
        total > 8 * 1024 * 1024 * 1024 ||
        !validDownloadHash(raw['media']) || !validDownloadHash(raw['effective']) ||
        !validDownloadHash(raw['etag']) || !validDownloadHash(raw['digest'])) return null;
    return Mp4Resume(mediaHash: raw['media'] as String,
      effectiveHash: raw['effective'] as String, etagHash: raw['etag'] as String,
      total: total)
      ..bytes = bytes
      ..partialDigest = raw['digest'] as String;
  }
}

class _Lease {
  DownloadHostQueue? _host;

  Future<void> enter(Uri uri, DownloadToken token) async {
    release();
    token.check();
    final host = DownloadHostQueue.forUri(uri);
    if (!await host.enter(token.onCancel)) {
      token.check();
      throw const DownloadFailure('retryLater');
    }
    _host = host;
    token.check();
  }

  void throttled(Duration delay) => _host!.throttled(delay);

  void release() {
    _host?.leave();
    _host = null;
  }
}

class EpisodeDownloadTransport {
  EpisodeDownloadTransport({this.allowLoopbackForTests = false,
    this.maxBytes = 8 * 1024 * 1024 * 1024, this.securityContextForTests});
  final bool allowLoopbackForTests;
  final int maxBytes;
  /// Local HTTPS fixtures can trust their own CA without disabling validation.
  /// Production connections use the platform's default trusted certificates.
  final SecurityContext? securityContextForTests;
  static const _timeout = Duration(seconds: 25);
  static const _manifestLimit = 1024 * 1024;
  static const _segmentLimit = 128 * 1024 * 1024;
  static const _maxSegments = 12000;

  static bool safeFileName(String name) =>
    RegExp(r'^(episode\.(mp4|m3u8)|init\.mp4|audio\.m4a|seg-[0-9]{5}\.(ts|m4s)|sub-[0-9]{1,2}\.vtt)$').hasMatch(name);

  static bool publicAddress(InternetAddress ip) {
    final b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) {
      return b.length == 4 && b[0] != 0 && b[0] != 10 && b[0] != 127 &&
        b[0] < 224 && !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
        !(b[0] == 169 && b[1] == 254) &&
        !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
        !(b[0] == 192 && (b[1] == 168 || b[1] == 0 ||
          (b[1] == 88 && b[2] == 99))) &&
        !(b[0] == 198 && (b[1] == 18 || b[1] == 19 ||
          (b[1] == 51 && b[2] == 100))) &&
        !(b[0] == 203 && b[1] == 0 && b[2] == 113);
    }
    // Only global unicast; exclude transition and documentation ranges.
    return b.length == 16 && (b[0] & 0xe0) == 0x20 &&
      !(b[0] == 0x20 && b[1] == 0x01 && (b[2] < 2 ||
        (b[2] == 0x0d && b[3] == 0xb8))) &&
      !(b[0] == 0x20 && b[1] == 0x02);
  }

  static bool validUri(Uri uri) => HlsSourceManifest.httpUri(uri) &&
    uri.port != 183 && !uri.hasFragment && uri.host.toLowerCase() != 'localhost' &&
    !uri.host.toLowerCase().endsWith('.local');

  /// Shared by episode downloads and same-origin HLS playback. The caller
  /// owns the client and validates the URL and redirects before each request.
  HttpClient openMediaClient({Duration timeout = _timeout}) {
    final client = HttpClient(context: securityContextForTests)
      ..connectionTimeout = timeout
      ..autoUncompress = false
      ..findProxy = ((_) => 'DIRECT');
    // Connect to the validated address itself, without resolving it again.
    // A custom connection factory must perform TLS itself: HttpClient does
    // not upgrade the socket returned by this callback for an HTTPS URL.
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      final ips = await InternetAddress.lookup(uri.host).timeout(timeout);
      final allowed = ips.where((ip) => publicAddress(ip) ||
          (allowLoopbackForTests && ip.isLoopback)).toList();
      if (allowed.isEmpty || allowed.length != ips.length) {
        throw const DownloadFailure('unsafeAddress');
      }
      final task = await Socket.startConnect(allowed.first, uri.port);
      if (uri.scheme != 'https') return task;
      Socket? connected;
      var cancelled = false;
      final secure = task.socket.then<Socket>((socket) async {
        connected = socket;
        if (cancelled) {
          socket.destroy();
          throw const DownloadFailure('cancelled');
        }
        // Keep the original hostname for SNI and certificate verification.
        // SecureSocket.secure does not perform another DNS lookup.
        final tls = await SecureSocket.secure(socket,
          host: uri.host, context: securityContextForTests);
        connected = tls;
        if (cancelled) {
          tls.destroy();
          throw const DownloadFailure('cancelled');
        }
        return tls;
      });
      return ConnectionTask.fromSocket(secure, () {
        cancelled = true;
        task.cancel();
        connected?.destroy();
      });
    };
    return client;
  }

  void _check(DownloadMedia media, DownloadToken token) {
    token.check();
    if (media.allowed?.call() == false) {
      throw const DownloadFailure('sourceUnavailable');
    }
  }

  static String _digest(String value) => sha256.convert(utf8.encode(value)).toString();
  static String _mediaHash(DownloadMedia media) {
    final rows = media.headers.entries.toList()
      ..sort((a,b) => a.key.compareTo(b.key));
    return _digest(jsonEncode([media.uri.toString(),
      for (final row in rows) [row.key, row.value]]));
  }
  static String? _strongEtag(HttpClientResponse response) {
    final etag = response.headers.value('etag');
    if (etag == null || etag.length > 1024 ||
        !RegExp(r'^"[^"\r\n]+"$').hasMatch(etag)) return null;
    return _digest(etag);
  }
  static Future<void> _discard(HttpClientResponse response) async {
    final subscription = response.listen((_) {});
    await subscription.cancel();
  }

  static String? _contextHeader(String name, String value, Uri target,
      {required bool sameOrigin}) {
    final raw = value.trim();
    if (name == 'origin' && raw == 'null') return raw;
    final source = Uri.tryParse(raw);
    if (source == null || !HlsSourceManifest.httpUri(source)) return null;
    if (name == 'origin') return source.origin;
    // Provider-supplied playback context also applies to its media CDN, but
    // paths, queries and fragments must not follow a cross-origin request.
    if (source.scheme == 'https' && target.scheme != 'https') return null;
    return sameOrigin ? source.removeFragment().toString() : '${source.origin}/';
  }

  Future<({HttpClientResponse response, Uri uri})> _get(HttpClient client,
      DownloadMedia media, Uri uri, DownloadToken token, _Lease lease, {int? rangeStart}) async {
    var retried = false;
    for (var i = 0; i < 6; i++) {
      _check(media, token);
      if (!validUri(uri)) throw const DownloadFailure('unsafeAddress');
      if (media.uri.scheme == 'https' && uri.scheme != 'https') {
        throw const DownloadFailure('unsafeAddress');
      }
      await lease.enter(uri, token);
      _check(media, token);
      final request = await client.getUrl(uri).timeout(_timeout);
      request.followRedirects = false;
      final same = HlsSourceManifest.sameOrigin(media.uri, uri);
      for (final header in media.headers.entries) {
        final name = header.key.toLowerCase();
        if (header.value.contains('\r') || header.value.contains('\n')) continue;
        if (name == 'referer' || name == 'origin') {
          final value = _contextHeader(name, header.value, uri, sameOrigin: same);
          if (value != null) request.headers.set(name, value);
        } else if (name == 'user-agent' || name == 'accept' ||
            (same && uri.scheme == 'https' && const {'cookie', 'authorization'}.contains(name))) {
          request.headers.set(name, header.value);
        }
      }
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (rangeStart != null) request.headers.set('range', 'bytes=' + rangeStart.toString() + '-');
      final response = await request.close().timeout(_timeout, onTimeout: () {
        request.abort();
        throw TimeoutException('HTTP response', _timeout);
      });
      if (response.statusCode >= 400) {
        logger.warning('[EpisodeDownload] HTTP ${response.statusCode} '
            'kind=${media.hls ? "hls" : "file"} resume=${rangeStart != null}');
      }
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        // Never retain a redirect body; close its connection.
        final subscription = response.listen((_) {});
        await subscription.cancel();
        if (location == null) throw const DownloadFailure('httpError');
        uri = uri.resolve(location);
        continue;
      }
      if (response.statusCode == 429 || response.statusCode == 503) {
        final hint = DownloadHostQueue.retryAfter(response.headers['retry-after']?.firstOrNull);
        final delay = hint ?? const Duration(seconds: 1);
        lease.throttled(delay);
        await _discard(response);
        if (retried || delay > const Duration(seconds: 30)) {
          throw const DownloadFailure('retryLater');
        }
        if (hint == null && response.statusCode == 503 && rangeStart == null) {
          throw const DownloadFailure('httpError');
        }
        retried = true;
        i--; // Retrying the same request does not consume a redirect.
        continue;
      }
      if (response.statusCode == 416 && rangeStart != null) {
        await _discard(response);
        throw const DownloadFailure('rangeRejected');
      }
      if (response.statusCode != 200 && !(rangeStart != null && response.statusCode == 206)) {
        final subscription = response.listen((_) {});
        await subscription.cancel();
        throw const DownloadFailure('httpError');
      }
      if (response.headers.value(HttpHeaders.contentEncodingHeader) case final encoding?) {
        if (encoding.toLowerCase() != 'identity') {
          final subscription = response.listen((_) {});
          await subscription.cancel();
          throw const DownloadFailure('invalidMedia');
        }
      }
      return (response: response, uri: uri);
    }
    throw const DownloadFailure('httpError');
  }

  Future<({String body, Uri uri})> _manifest(HttpClient client,
      DownloadMedia media, Uri uri, DownloadToken token) async {
    final lease = _Lease();
    try {
      final opened = await _get(client, media, uri, token, lease);
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in opened.response.timeout(_timeout)) {
        _check(media, token);
        if (bytes.length + chunk.length > _manifestLimit) {
          throw const DownloadFailure('unsupportedHls', unsupported: true);
        }
        bytes.add(chunk);
      }
      final raw = utf8.decode(bytes.takeBytes()).replaceFirst('\uFEFF', '');
      if (!raw.startsWith('#EXTM3U')) throw const DownloadFailure('invalidMedia');
      return (body: raw, uri: opened.uri);
    } finally {
      lease.release();
    }
  }

  static bool _mp4Prefix(List<int> b) => b.length >= 12 &&
    const {'ftyp', 'styp', 'moof', 'sidx', 'moov'}.contains(
      String.fromCharCodes(b.sublist(4, 8)));
  static bool _segmentPrefix(List<int> b) => _mp4Prefix(b) ||
    (b.length >= 188 && b[0] == 0x47);

  static Future<bool> validMp4(File file) async {
    final f = await file.open();
    try {
      final length = await f.length();
      var offset = 0, count = 0;
      var movie = false, data = false;
      while (offset < length && count++ < 100000) {
        await f.setPosition(offset);
        final bytes = await f.read(8);
        if (bytes.length != 8) return false;
        final head = ByteData.sublistView(bytes);
        var size = head.getUint32(0);
        final type = String.fromCharCodes(bytes.sublist(4, 8));
        var header = 8;
        if (size == 1) {
          final more = await f.read(8);
          if (more.length != 8) return false;
          size = ByteData.sublistView(more).getUint64(0);
          header = 16;
        } else if (size == 0) {
          size = length - offset;
        }
        if (size < header || size > length - offset ||
            (offset == 0 && type != 'ftyp')) return false;
        movie |= type == 'moov' && size > header;
        data |= type == 'mdat' && size > header;
        offset += size;
      }
      return offset == length && movie && data;
    } finally { await f.close(); }
  }

  /// Independently validate local playlist syntax before handing it to a
  /// native demuxer, even when the on-disk index has also been modified.
  static bool validLocalPlaylist(String raw, Set<String> files) {
    if (raw.length > _manifestLimit || !raw.startsWith('#EXTM3U\n')) return false;
    var ended = false, pending = false, count = 0, initialized = false;
    final tags = <String>{};
    final used = <String>{};
    for (final line in raw.split('\n').skip(1).where((l) => l.isNotEmpty)) {
      if (ended) return false;
      if (line == '#EXT-X-ENDLIST') { ended = true; if (pending) return false; }
      else if (line == '#EXT-X-MAP:URI="init.mp4"') {
        if (!files.contains('init.mp4') || pending || initialized || count!=0) return false;
        initialized = true; used.add('init.mp4');
      } else if (RegExp(r'^#EXTINF:[0-9]+(?:\.[0-9]+)?,$').hasMatch(line)) {
        final duration = double.tryParse(line.substring(8,line.length-1));
        if (pending || duration==null || !duration.isFinite || duration<=0) return false;
        pending = true;
      } else if (RegExp(r'^seg-[0-9]{5}\.(ts|m4s)$').hasMatch(line)) {
        final expected = 'seg-' + count.toString().padLeft(5,'0') +
          (initialized ? '.m4s' : '.ts');
        if (!pending || line!=expected || !files.contains(line) ||
            !used.add(line) || ++count > _maxSegments) return false;
        pending = false;
      } else if (line == '#EXT-X-DISCONTINUITY') {
        if (pending) return false;
      } else if (line == '#EXT-X-INDEPENDENT-SEGMENTS' ||
          line == '#EXT-X-PLAYLIST-TYPE:VOD' ||
          RegExp(r'^#EXT-X-(VERSION|TARGETDURATION|MEDIA-SEQUENCE|DISCONTINUITY-SEQUENCE):[0-9]+$').hasMatch(line)) {
        final tag = line.split(':').first;
        if (!tags.add(tag)) return false;
        if (tag == '#EXT-X-TARGETDURATION' &&
            (int.tryParse(line.split(':').last) ?? 0) <= 0) return false;
      } else {
        return false;
      }
    }
    final mediaFiles = files.where((f)=>f=='init.mp4'||f.startsWith('seg-')).toSet();
    return ended && count > 0 && !pending && tags.contains('#EXT-X-TARGETDURATION') &&
      used.length==mediaFiles.length && used.containsAll(mediaFiles);
  }

  Future<int> _file(HttpClient client, DownloadMedia media, Uri uri, File file,
      DownloadToken token, int limit, DownloadProgress progress,
      {required String kind, Mp4Resume? resume, void Function(Mp4Resume?)? onResume,
      void Function(int bytes)? reserve, void Function(int, String, DownloadFileStamp)? onSegment}) async {
    final lease = _Lease();
    try {
      var offset = 0;
      final mediaHash = kind == 'mp4' ? _mediaHash(media) : null;
      ({HttpClientResponse response, Uri uri})? opened;
      if (kind == 'mp4' && resume != null && resume.mediaHash == mediaHash &&
          resume.total <= limit && resume.bytes > 0 && resume.bytes < resume.total &&
          resume.partialDigest != null &&
          FileSystemEntity.typeSync(file.path, followLinks: false) == FileSystemEntityType.file &&
          await file.length() == resume.bytes) {
        final digest = (await sha256.bind(file.openRead()).first).toString();
        _check(media, token);
        if (digest == resume.partialDigest) {
          try {
            final partial = await _get(client, media, uri, token, lease, rangeStart: resume.bytes);
            final response = partial.response;
            final expected = 'bytes ' + resume.bytes.toString() + '-' +
              (resume.total - 1).toString() + '/' + resume.total.toString();
            if (response.statusCode == 206 &&
                _strongEtag(response) == resume.etagHash &&
                _digest(partial.uri.toString()) == resume.effectiveHash &&
                response.headers.value('content-range') == expected &&
                response.contentLength == resume.total - resume.bytes) {
              opened = partial;
              offset = resume.bytes;
            } else if (response.statusCode == 200) {
              // Server ignored Range: use its complete new representation.
              opened = partial;
            } else {
              await _discard(response);
            }
          } on DownloadFailure catch (error) {
            _check(media, token);
            // A transient failure must never turn a range into an unconditional GET.
            if (error.code != 'rangeRejected') rethrow;
          }
        }
      }
      final actual = opened ?? await _get(client, media, uri, token, lease);
      final response = actual.response;
      final remaining = response.contentLength;
      final total = remaining < 0 ? -1 : remaining + offset;
      if (total > limit) {
        await _discard(response);
        throw const DownloadFailure('sizeLimit');
      }
      if (remaining == 0 || response.headers.contentType?.mimeType == 'text/html') {
        await _discard(response);
        throw const DownloadFailure('invalidMedia');
      }
      final prefix = <int>[];
      if (offset > 0) {
        final f = await file.open();
        try { prefix.addAll(await f.read(offset < 512 ? offset : 512)); }
        finally { await f.close(); }
      }
      var count = offset;
      // Open/truncate before publishing the validator: an old partial must
      // never be described by the ETag of a replacement response.
      _check(media, token);
      if (kind == 'mp4' && offset == 0) onResume?.call(null);
      String? digest;
      final hasher = onSegment == null ? null : sha256.startChunkedConversion(
        ChunkedConversionSink<Digest>.withCallback((values) => digest = values.single.toString()));
      final sink = await file.open(mode: offset > 0 ? FileMode.append : FileMode.write);
      try {
        if (kind == 'mp4') {
          final etag = _strongEtag(response);
          onResume?.call(etag != null && total > 0 && mediaHash != null
            ? Mp4Resume(mediaHash: mediaHash, effectiveHash: _digest(actual.uri.toString()),
                etagHash: etag, total: total)
            : null);
        }
        _check(media, token);
        progress(count, total > 0 ? total : null);
        await for (final chunk in response.timeout(_timeout)) {
          _check(media, token);
          if (count + chunk.length > limit) throw const DownloadFailure('sizeLimit');
          if (prefix.length < 512) prefix.addAll(chunk.take(512 - prefix.length));
          // A completed write is the only progress eligible for resuming.
          reserve?.call(chunk.length);
          await sink.writeFrom(chunk);
          hasher?.add(chunk);
          count += chunk.length;
          progress(count, total > 0 ? total : null);
        }
      } finally {
        try { await sink.flush(); }
        finally { await sink.close(); }
      }
      _check(media, token);
      if (count == 0 || (total >= 0 && count != total)) {
        throw const DownloadFailure('incomplete');
      }
      final valid = switch (kind) {
        'mp4' || 'audio' => _mp4Prefix(prefix) &&
          String.fromCharCodes(prefix.sublist(4, 8)) == 'ftyp',
        'segment' => _segmentPrefix(prefix),
        'subtitle' => utf8.decode(prefix, allowMalformed: true)
            .replaceFirst('\uFEFF', '').trimLeft().startsWith('WEBVTT'),
        _ => false,
      };
      if (!valid || ((kind == 'mp4' || kind == 'audio') && !await validMp4(file))) {
        throw const DownloadFailure('invalidMedia');
      }
      hasher?.close();
      if (onSegment != null) onSegment(count, digest!, downloadFileStamp(await file.stat()));
      // Completed MP4 cannot be treated as a resumable partial during subtitles.
      if (kind == 'mp4') onResume?.call(null);
      return count;
    } finally {
      lease.release();
    }
  }

  /// Strict single-rendition, finite, clear VOD. Reject unsupported playlist
  /// features before fetching segments. The resulting playlist has only
  /// generated local names; no remote URI or credential reaches disk.
  Future<String> _hls(HttpClient client, DownloadMedia media, Directory dir,
      DownloadToken token, DownloadProgress progress, int byteLimit, HlsResume? resume) async {
    var manifest = await _manifest(client, media, media.uri, token);
    if (manifest.body.contains('#EXT-X-STREAM-INF:')) {
      final master = HlsSourceManifest.parse(manifest.body, manifest.uri,
        allowCrossOriginVariants: true);
      final variant = master?.best(media.lowData ? SourceMode.data : SourceMode.quality,
        independentOnly: true);
      if (variant == null) {
        throw const DownloadFailure('unsupportedHls', unsupported: true);
      }
      manifest = await _manifest(client, media, variant.uri, token);
    }
    final lines = manifest.body.split(RegExp(r'\r?\n')).map((s) => s.trim()).toList();
    if (lines.isEmpty || lines.first != '#EXTM3U') {
      throw const DownloadFailure('invalidMedia');
    }
    final local = <String>[];
    final parts = <({Uri uri, String name})>[];
    var ended = false, pending = false, segments = 0, initialized = false;
    for (final line in lines) {
      if (line.isEmpty) continue;
      if (ended) throw const DownloadFailure('unsupportedHls', unsupported: true);
      if (line == '#EXT-X-ENDLIST') {
        if (pending) throw const DownloadFailure('invalidMedia');
        ended = true; local.add(line); continue;
      }
      if (line.startsWith('#EXT-X-MAP:')) {
        final map = RegExp(r'^#EXT-X-MAP:URI="([^"]+)"$').firstMatch(line);
        if (map == null || pending || initialized || segments > 0) {
          throw const DownloadFailure('unsupportedHls', unsupported: true);
        }
        initialized = true;
        const name = 'init.mp4';
        parts.add((uri: manifest.uri.resolve(map.group(1)!), name: name));
        local.add('#EXT-X-MAP:URI="init.mp4"');
      } else if (line.startsWith('#EXTINF:')) {
        if (pending || !RegExp(r'^#EXTINF:[0-9]+(?:\.[0-9]+)?,').hasMatch(line)) {
          throw const DownloadFailure('invalidMedia');
        }
        pending = true;
        // Discard arbitrary title text; only keep a validated duration.
        local.add(line.substring(0, line.indexOf(',') + 1));
      } else if (line.startsWith('#')) {
        if (!line.startsWith('#EXT')) continue;
        if (line == '#EXTM3U' || line == '#EXT-X-INDEPENDENT-SEGMENTS' ||
            line == '#EXT-X-DISCONTINUITY' || line == '#EXT-X-PLAYLIST-TYPE:VOD' ||
            RegExp(r'^#EXT-X-(VERSION|TARGETDURATION|MEDIA-SEQUENCE|DISCONTINUITY-SEQUENCE):[0-9]+$').hasMatch(line)) {
          local.add(line);
        } else {
          throw const DownloadFailure('unsupportedHls', unsupported: true);
        }
      } else {
        if (!pending || segments >= _maxSegments || line.contains(r'{$')) {
          throw const DownloadFailure('unsupportedHls', unsupported: true);
        }
        pending = false;
        final name = 'seg-' + (segments++).toString().padLeft(5, '0') +
          (initialized ? '.m4s' : '.ts');
        parts.add((uri: manifest.uri.resolve(line), name: name));
        local.add(name);
      }
    }
    if (!ended || segments == 0 || pending) {
      throw const DownloadFailure('unsupportedHls', unsupported: true);
    }
    if (parts.any((part) => !validUri(part.uri))) {
      throw const DownloadFailure('unsafeAddress');
    }
    const entry = 'episode.m3u8';
    final playlist = local.join('\n') + '\n';
    if (!validLocalPlaylist(playlist, parts.map((p) => p.name).toSet())) {
      throw const DownloadFailure('invalidMedia');
    }

    // Two independent files can overlap network waits. Reserve each chunk
    // synchronously before yielding to disk, even for chunked HTTP bodies.
    var remaining = byteLimit - utf8.encode(playlist).length;
    if (resume != null) {
      final identity = _digest(jsonEncode([_mediaHash(media), manifest.uri.toString(), manifest.body]));
      await resume._prepare(dir, identity, parts.map((p) => p.name).toSet(), token);
      if (resume.bytes > remaining) throw const DownloadFailure('sizeLimit');
      remaining -= resume.bytes;
      parts.removeWhere((part) => resume._files.containsKey(part.name));
    }
    var received = resume?.bytes ?? 0, next = 0;
    if (resume != null) progress(received, null);
    var stopped = false;
    void reserve(int bytes) {
      if (stopped) throw const DownloadFailure('cancelled');
      if (bytes > remaining) throw const DownloadFailure('sizeLimit');
      remaining -= bytes;
    }

    final workers = DownloadToken();
    final detach = token.onCancel(workers.cancel);
    Future<void> writePart(({Uri uri, String name}) part) async {
      final file = File(p.join(dir.path, part.name));
      const delays = [Duration(milliseconds: 500), Duration(seconds: 1)];
      for (var attempt = 0; ; attempt++) {
        _check(media, workers);
        if (remaining <= 0) throw const DownloadFailure('sizeLimit');
        var reserved = 0;
        try {
          await _file(client, media, part.uri, file, workers,
            remaining < _segmentLimit ? remaining : _segmentLimit,
            (_, _) {}, kind: 'segment',
            reserve: (bytes) {
              reserve(bytes);
              reserved += bytes;
            },
            onSegment: resume == null ? null : (size, digest, stamp) {
              resume._checked[part.name] = stamp;
              resume._files[part.name] = (size: size, digest: digest);
            },
          );
        } catch (error) {
          _check(media, workers);
          // HTTP refusals, Retry-After, validation and disk failures have
          // their own policies. Only replay an interrupted GET.
          if (error is! SocketException && error is! TimeoutException &&
              error is! HttpException &&
              !(error is DownloadFailure && error.code == 'incomplete')) {
            rethrow;
          }
          // Do not log the exception text: it can contain a signed URL.
          logger.warning('[EpisodeDownload] HLS ${part.name} '
              'attempt=${attempt + 1} error=${error.runtimeType}');
          if (attempt == delays.length) rethrow;
          // _file closed the sink and released the host slot. Reclaim only
          // this writer's bytes, after removing its unfinished segment.
          if (reserved > 0) {
            await file.delete();
            remaining += reserved;
          }
          await workers._wait(delays[attempt]);
          continue;
        }
        // Report only complete parts. Concurrent retries never add bytes
        // twice, and the displayed total matches the resumable checkpoint.
        if (!stopped) {
          received += reserved;
          progress(received, null);
        }
        return;
      }
    }

    Future<void> worker() async {
      try {
        while (!stopped && next < parts.length) {
          await writePart(parts[next++]);
        }
      } catch (_) {
        if (stopped) return;
        stopped = true;
        workers.cancel();
        // The client belongs to this transfer. Leave the job token usable
        // for a different server, and join both writers before clean-up.
        client.close(force: true);
        token.check();
        rethrow;
      }
    }

    try {
      await Future.wait([worker(), if (!media.lowData && parts.length > 1) worker()]);
    } finally {
      detach();
    }
    _check(media, token);
    await File(p.join(dir.path, entry)).writeAsString(playlist, flush: true);
    return entry;
  }

  Future<DownloadResult> transfer(DownloadMedia media, Directory directory,
      DownloadToken token, DownloadProgress progress,
      {void Function()? verifying, Mp4Resume? resume, void Function(Mp4Resume?)? onResume,
      int? byteLimit, HlsResume? hlsResume}) async {
    final limit = byteLimit == null || byteLimit > maxBytes ? maxBytes : byteLimit;
    if (limit <= 0) throw const DownloadFailure('sizeLimit');
    if (!validUri(media.uri) || (media.audio != null && !validUri(media.audio!)) ||
        media.subtitles.any((s) => !validUri(s.uri))) {
      throw const DownloadFailure('unsafeAddress');
    }
    if (media.subtitles.length > 16) {
      throw const DownloadFailure('unsupportedMedia', unsupported: true);
    }
    final client = openMediaClient();
    final detach = token.onCancel(() => client.close(force: true));
    final deadline = Timer(const Duration(hours: 2), () => client.close(force: true));
    try {
      _check(media, token);
      final String entry;
      if (media.hls) {
        entry = await _hls(client, media, directory, token, progress, limit, hlsResume);
      } else {
        entry = 'episode.mp4';
        await _file(client, media, media.uri, File(p.join(directory.path, entry)),
          token, limit, progress, kind: 'mp4', resume: resume, onResume: onResume);
      }
      final subtitles = <String, String>{};
      var received = 0;
      for (final f in directory.listSync().whereType<File>()) {
        received += f.lengthSync();
      }
      // Preserve the selected external audio track, or fail the candidate.
      String? audio;
      if (media.audio != null) {
        audio = 'audio.m4a';
        final remaining = limit - received;
        if (remaining <= 0) throw const DownloadFailure('sizeLimit');
        try {
          received += await _file(client, media, media.audio!,
            File(p.join(directory.path, audio)), token, remaining,
            (n, _) => progress(received + n, null), kind: 'audio');
        } on DownloadFailure catch (err) {
          _check(media, token);
          if (err.code == 'invalidMedia') {
            throw const DownloadFailure('unsupportedAudio', unsupported: true);
          }
          rethrow;
        }
      }
      // Only advertised, clear WebVTT tracks are supported in this version.
      // Failure of a required advertised track fails the candidate.
      for (final subtitle in media.subtitles.take(16)) {
        final name = 'sub-' + subtitles.length.toString() + '.vtt';
        final remaining = limit - received;
        if (remaining <= 0) throw const DownloadFailure('sizeLimit');
        received += await _file(client, media, subtitle.uri,
          File(p.join(directory.path, name)), token,
          remaining < 8 * 1024 * 1024 ? remaining : 8 * 1024 * 1024,
          (n, _) => progress(received + n, null), kind: 'subtitle');
        subtitles[name] = subtitle.title;
      }
      _check(media, token);
      verifying?.call();
      final files = <String, ({int size, String digest})>{};
      final verified = <String, DownloadFileStamp>{};
      await for (final f in directory.list(followLinks: false)) {
        _check(media, token);
        if (f is! File) throw const DownloadFailure('invalidMedia');
        final before = downloadFileStamp(await f.stat());
        final name = p.basename(f.path);
        final expected = hlsResume?._files[name];
        final digest = expected != null && hlsResume?._checked[name] == before
            ? expected.digest : (await sha256.bind(f.openRead()).first).toString();
        if (downloadFileStamp(await f.stat()) != before) {
          throw const DownloadFailure('invalidMedia');
        }
        if (expected != null && (expected.digest != digest || expected.size != before.size)) {
          throw const DownloadFailure('invalidMedia');
        }
        files[name] = (size: before.size, digest: digest);
        verified[name] = before;
      }
      final result = DownloadResult(entry, files, subtitles, audio: audio, verified: verified);
      if (result.bytes > limit) throw const DownloadFailure('sizeLimit');
      _check(media, token);
      return result;
    } finally {
      deadline.cancel();
      detach();
      client.close(force: true);
    }
  }
}
