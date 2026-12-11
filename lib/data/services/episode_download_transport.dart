import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:jiruhub/data/services/hls_source_manifest.dart';
import 'package:jiruhub/data/services/source_quality.dart';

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
}

class DownloadSubtitle {
  const DownloadSubtitle(this.uri, this.title);
  final Uri uri;
  final String title;
}

/// Created exclusively from a provider's explicit, authorized download result.
class DownloadMedia {
  const DownloadMedia(this.uri, {required this.hls, this.headers = const {},
    this.subtitles = const [], this.lowData = false, this.allowed});
  final Uri uri;
  final bool hls, lowData;
  final Map<String, String> headers;
  final List<DownloadSubtitle> subtitles;
  final bool Function()? allowed;
}

class DownloadResult {
  const DownloadResult(this.entry, this.files, this.subtitles);
  final String entry;
  /// Name -> (size, SHA-256). Filenames are generated locally.
  final Map<String, ({int size, String digest})> files;
  final Map<String, String> subtitles;
  int get bytes => files.values.fold(0, (int sum, f) => sum + f.size);
}

typedef DownloadProgress = void Function(int received, int? total);

class EpisodeDownloadTransport {
  EpisodeDownloadTransport({this.allowLoopbackForTests = false,
    this.maxBytes = 8 * 1024 * 1024 * 1024});
  final bool allowLoopbackForTests;
  final int maxBytes;
  static const _timeout = Duration(seconds: 25);
  static const _manifestLimit = 1024 * 1024;
  static const _segmentLimit = 128 * 1024 * 1024;
  static const _maxSegments = 12000;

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
    !uri.hasFragment && uri.host.toLowerCase() != 'localhost' &&
    !uri.host.toLowerCase().endsWith('.local');

  HttpClient _client() {
    final client = HttpClient()
      ..connectionTimeout = _timeout
      ..autoUncompress = false
      ..findProxy = ((_) => 'DIRECT');
    // Connect to the validated address itself, not to a hostname resolved a
    // second time. HttpClient still performs normal HTTPS certificate checks.
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      final ips = await InternetAddress.lookup(uri.host).timeout(_timeout);
      final allowed = ips.where((ip) => publicAddress(ip) ||
          (allowLoopbackForTests && ip.isLoopback)).toList();
      if (allowed.isEmpty || allowed.length != ips.length) {
        throw const DownloadFailure('unsafeAddress');
      }
      return Socket.startConnect(allowed.first, uri.port);
    };
    return client;
  }

  void _check(DownloadMedia media, DownloadToken token) {
    token.check();
    if (media.allowed?.call() == false) {
      throw const DownloadFailure('sourceUnavailable');
    }
  }

  Future<({HttpClientResponse response, Uri uri})> _get(HttpClient client,
      DownloadMedia media, Uri uri, DownloadToken token) async {
    for (var i = 0; i < 6; i++) {
      _check(media, token);
      if (!validUri(uri)) throw const DownloadFailure('unsafeAddress');
      if (media.uri.scheme == 'https' && uri.scheme != 'https') {
        throw const DownloadFailure('unsafeAddress');
      }
      final request = await client.getUrl(uri).timeout(_timeout);
      request.followRedirects = false;
      final same = HlsSourceManifest.sameOrigin(media.uri, uri);
      for (final header in media.headers.entries) {
        final name = header.key.toLowerCase();
        if (header.value.contains('\r') || header.value.contains('\n')) continue;
        if (name == 'user-agent' || name == 'accept' ||
            (same && const {'referer', 'origin'}.contains(name)) ||
            (same && uri.scheme == 'https' && const {'cookie', 'authorization'}.contains(name))) {
          request.headers.set(name, header.value);
        }
      }
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(_timeout);
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        // Never retain a redirect body; close its connection.
        final subscription = response.listen((_) {});
        await subscription.cancel();
        if (location == null) throw const DownloadFailure('httpError');
        uri = uri.resolve(location);
        continue;
      }
      if (response.statusCode != 200) {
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
    final opened = await _get(client, media, uri, token);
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
    var ended = false, pending = false, count = 0;
    for (final line in raw.split('\n').where((l) => l.isNotEmpty)) {
      if (ended) return false;
      if (line == '#EXT-X-ENDLIST') { ended = true; if (pending) return false; }
      else if (line == '#EXT-X-MAP:URI="init.mp4"') {
        if (!files.contains('init.mp4') || pending) return false;
      } else if (RegExp(r'^#EXTINF:[0-9]+(?:\.[0-9]+)?,

  Future<int> _file(HttpClient client, DownloadMedia media, Uri uri, File file,
      DownloadToken token, int limit, DownloadProgress progress,
      {required String kind}) async {
    final opened = await _get(client, media, uri, token);
    final response = opened.response;
    final total = response.contentLength;
    if (total == 0 || total > limit ||
        response.headers.contentType?.mimeType == 'text/html') {
      final subscription = response.listen((_) {});
      await subscription.cancel();
      throw const DownloadFailure('invalidMedia');
    }
    final prefix = <int>[];
    var count = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in response.timeout(_timeout)) {
        _check(media, token);
        count += chunk.length;
        if (count > limit) throw const DownloadFailure('sizeLimit');
        if (prefix.length < 512) {
          prefix.addAll(chunk.take(512 - prefix.length));
        }
        sink.add(chunk);
        // Bound memory by applying backpressure to the network stream.
        await sink.flush();
        progress(count, total > 0 ? total : null);
      }
    } finally {
      await sink.close();
    }
    if (count == 0 || (total >= 0 && count != total)) {
      throw const DownloadFailure('incomplete');
    }
    final valid = switch (kind) {
      'mp4' => _mp4Prefix(prefix) &&
        String.fromCharCodes(prefix.sublist(4, 8)) == 'ftyp',
      'segment' => _segmentPrefix(prefix),
      'subtitle' => utf8.decode(prefix, allowMalformed: true)
          .replaceFirst('\uFEFF', '').trimLeft().startsWith('WEBVTT'),
      _ => false,
    };
    if (!valid || (kind == 'mp4' && !await validMp4(file))) {
      throw const DownloadFailure('invalidMedia');
    }
    return count;
  }

  /// Strict single-rendition, finite, clear VOD. Reject unsupported playlist
  /// features before fetching segments. The resulting playlist has only
  /// generated local names; no remote URI or credential reaches disk.
  Future<String> _hls(HttpClient client, DownloadMedia media, Directory dir,
      DownloadToken token, DownloadProgress progress) async {
    var manifest = await _manifest(client, media, media.uri, token);
    if (manifest.body.contains('#EXT-X-STREAM-INF:')) {
      final master = HlsSourceManifest.parse(manifest.body, manifest.uri);
      final variant = master?.best(media.lowData ? SourceMode.data : SourceMode.quality,
        independentOnly: true);
      if (variant == null) {
        throw const DownloadFailure('unsupportedHls', unsupported: true);
      }
      manifest = await _manifest(client, media, variant.uri, token);
    }
    final lines = manifest.body.split(RegExp(r'\r?\n')).map((s) => s.trim()).toList();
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
    var received = 0;
    for (final part in parts) {
      _check(media, token);
      final remaining = maxBytes - received;
      if (remaining <= 0) throw const DownloadFailure('sizeLimit');
      received += await _file(client, media, part.uri,
        File(p.join(dir.path, part.name)), token,
        remaining < _segmentLimit ? remaining : _segmentLimit,
        (n, _) => progress(received + n, null), kind: 'segment');
    }
    const entry = 'episode.m3u8';
    await File(p.join(dir.path, entry)).writeAsString(local.join('\n') + '\n', flush: true);
    return entry;
  }

  Future<DownloadResult> transfer(DownloadMedia media, Directory directory,
      DownloadToken token, DownloadProgress progress,
      {void Function()? verifying}) async {
    if (!validUri(media.uri)) throw const DownloadFailure('unsafeAddress');
    final client = _client();
    final detach = token.onCancel(() => client.close(force: true));
    final deadline = Timer(const Duration(hours: 2), () => client.close(force: true));
    try {
      _check(media, token);
      final String entry;
      if (media.hls) {
        entry = await _hls(client, media, directory, token, progress);
      } else {
        entry = 'episode.mp4';
        await _file(client, media, media.uri, File(p.join(directory.path, entry)),
          token, maxBytes, progress, kind: 'mp4');
      }
      final subtitles = <String, String>{};
      var received = 0;
      for (final f in directory.listSync().whereType<File>()) {
        received += f.lengthSync();
      }
      // Only advertised, clear WebVTT tracks are supported in this version.
      // Failure of a required advertised track fails the candidate.
      for (final subtitle in media.subtitles.take(16)) {
        final name = 'sub-' + subtitles.length.toString() + '.vtt';
        final remaining = maxBytes - received;
        if (remaining <= 0) throw const DownloadFailure('sizeLimit');
        received += await _file(client, media, subtitle.uri,
          File(p.join(directory.path, name)), token,
          remaining < 8 * 1024 * 1024 ? remaining : 8 * 1024 * 1024,
          (n, _) => progress(received + n, null), kind: 'subtitle');
        subtitles[name] = subtitle.title;
      }
      if (media.subtitles.length > 16) {
        throw const DownloadFailure('unsupportedMedia', unsupported: true);
      }
      _check(media, token);
      verifying?.call();
      final files = <String, ({int size, String digest})>{};
      await for (final f in directory.list(followLinks: false)) {
        _check(media, token);
        if (f is! File) throw const DownloadFailure('invalidMedia');
        final size = await f.length();
        final digest = (await sha256.bind(f.openRead()).first).toString();
        files[p.basename(f.path)] = (size: size, digest: digest);
      }
      final result = DownloadResult(entry, files, subtitles);
      if (result.bytes > maxBytes) throw const DownloadFailure('sizeLimit');
      _check(media, token);
      return result;
    } finally {
      deadline.cancel();
      detach();
      client.close(force: true);
    }
  }
}
).hasMatch(line)) {
        if (pending) return false;
        pending = true;
      } else if (RegExp(r'^seg-[0-9]{5}\.(ts|m4s)

  Future<int> _file(HttpClient client, DownloadMedia media, Uri uri, File file,
      DownloadToken token, int limit, DownloadProgress progress,
      {required String kind}) async {
    final opened = await _get(client, media, uri, token);
    final response = opened.response;
    final total = response.contentLength;
    if (total == 0 || total > limit ||
        response.headers.contentType?.mimeType == 'text/html') {
      final subscription = response.listen((_) {});
      await subscription.cancel();
      throw const DownloadFailure('invalidMedia');
    }
    final prefix = <int>[];
    var count = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in response.timeout(_timeout)) {
        _check(media, token);
        count += chunk.length;
        if (count > limit) throw const DownloadFailure('sizeLimit');
        if (prefix.length < 512) {
          prefix.addAll(chunk.take(512 - prefix.length));
        }
        sink.add(chunk);
        // Bound memory by applying backpressure to the network stream.
        await sink.flush();
        progress(count, total > 0 ? total : null);
      }
    } finally {
      await sink.close();
    }
    if (count == 0 || (total >= 0 && count != total)) {
      throw const DownloadFailure('incomplete');
    }
    final valid = switch (kind) {
      'mp4' => _mp4Prefix(prefix) &&
        String.fromCharCodes(prefix.sublist(4, 8)) == 'ftyp',
      'segment' => _segmentPrefix(prefix),
      'subtitle' => utf8.decode(prefix, allowMalformed: true)
          .replaceFirst('\uFEFF', '').trimLeft().startsWith('WEBVTT'),
      _ => false,
    };
    if (!valid) throw const DownloadFailure('invalidMedia');
    return count;
  }

  /// Strict single-rendition, finite, clear VOD. Reject unsupported playlist
  /// features before fetching segments. The resulting playlist has only
  /// generated local names; no remote URI or credential reaches disk.
  Future<String> _hls(HttpClient client, DownloadMedia media, Directory dir,
      DownloadToken token, DownloadProgress progress) async {
    var manifest = await _manifest(client, media, media.uri, token);
    if (manifest.body.contains('#EXT-X-STREAM-INF:')) {
      final master = HlsSourceManifest.parse(manifest.body, manifest.uri);
      final variant = master?.best(media.lowData ? SourceMode.data : SourceMode.quality,
        independentOnly: true);
      if (variant == null) {
        throw const DownloadFailure('unsupportedHls', unsupported: true);
      }
      manifest = await _manifest(client, media, variant.uri, token);
    }
    final lines = manifest.body.split(RegExp(r'\r?\n')).map((s) => s.trim()).toList();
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
    var received = 0;
    for (final part in parts) {
      _check(media, token);
      final remaining = maxBytes - received;
      if (remaining <= 0) throw const DownloadFailure('sizeLimit');
      received += await _file(client, media, part.uri,
        File(p.join(dir.path, part.name)), token,
        remaining < _segmentLimit ? remaining : _segmentLimit,
        (n, _) => progress(received + n, null), kind: 'segment');
    }
    const entry = 'episode.m3u8';
    await File(p.join(dir.path, entry)).writeAsString(local.join('\n') + '\n', flush: true);
    return entry;
  }

  Future<DownloadResult> transfer(DownloadMedia media, Directory directory,
      DownloadToken token, DownloadProgress progress,
      {void Function()? verifying}) async {
    if (!validUri(media.uri)) throw const DownloadFailure('unsafeAddress');
    final client = _client();
    final detach = token.onCancel(() => client.close(force: true));
    final deadline = Timer(const Duration(hours: 2), () => client.close(force: true));
    try {
      _check(media, token);
      final String entry;
      if (media.hls) {
        entry = await _hls(client, media, directory, token, progress);
      } else {
        entry = 'episode.mp4';
        await _file(client, media, media.uri, File(p.join(directory.path, entry)),
          token, maxBytes, progress, kind: 'mp4');
      }
      final subtitles = <String, String>{};
      var received = 0;
      for (final f in directory.listSync().whereType<File>()) {
        received += f.lengthSync();
      }
      // Only advertised, clear WebVTT tracks are supported in this version.
      // Failure of a required advertised track fails the candidate.
      for (final subtitle in media.subtitles.take(16)) {
        final name = 'sub-' + subtitles.length.toString() + '.vtt';
        final remaining = maxBytes - received;
        if (remaining <= 0) throw const DownloadFailure('sizeLimit');
        received += await _file(client, media, subtitle.uri,
          File(p.join(directory.path, name)), token,
          remaining < 8 * 1024 * 1024 ? remaining : 8 * 1024 * 1024,
          (n, _) => progress(received + n, null), kind: 'subtitle');
        subtitles[name] = subtitle.title;
      }
      if (media.subtitles.length > 16) {
        throw const DownloadFailure('unsupportedMedia', unsupported: true);
      }
      _check(media, token);
      verifying?.call();
      final files = <String, ({int size, String digest})>{};
      await for (final f in directory.list(followLinks: false)) {
        _check(media, token);
        if (f is! File) throw const DownloadFailure('invalidMedia');
        final size = await f.length();
        final digest = (await sha256.bind(f.openRead()).first).toString();
        files[p.basename(f.path)] = (size: size, digest: digest);
      }
      final result = DownloadResult(entry, files, subtitles);
      if (result.bytes > maxBytes) throw const DownloadFailure('sizeLimit');
      _check(media, token);
      return result;
    } finally {
      deadline.cancel();
      detach();
      client.close(force: true);
    }
  }
}
).hasMatch(line)) {
        if (!pending || !files.contains(line) || ++count > _maxSegments) return false;
        pending = false;
      } else if (line != '#EXTM3U' && line != '#EXT-X-INDEPENDENT-SEGMENTS' &&
          line != '#EXT-X-DISCONTINUITY' && line != '#EXT-X-PLAYLIST-TYPE:VOD' &&
          !RegExp(r'^#EXT-X-(VERSION|TARGETDURATION|MEDIA-SEQUENCE|DISCONTINUITY-SEQUENCE):[0-9]+

  Future<int> _file(HttpClient client, DownloadMedia media, Uri uri, File file,
      DownloadToken token, int limit, DownloadProgress progress,
      {required String kind}) async {
    final opened = await _get(client, media, uri, token);
    final response = opened.response;
    final total = response.contentLength;
    if (total == 0 || total > limit ||
        response.headers.contentType?.mimeType == 'text/html') {
      final subscription = response.listen((_) {});
      await subscription.cancel();
      throw const DownloadFailure('invalidMedia');
    }
    final prefix = <int>[];
    var count = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in response.timeout(_timeout)) {
        _check(media, token);
        count += chunk.length;
        if (count > limit) throw const DownloadFailure('sizeLimit');
        if (prefix.length < 512) {
          prefix.addAll(chunk.take(512 - prefix.length));
        }
        sink.add(chunk);
        // Bound memory by applying backpressure to the network stream.
        await sink.flush();
        progress(count, total > 0 ? total : null);
      }
    } finally {
      await sink.close();
    }
    if (count == 0 || (total >= 0 && count != total)) {
      throw const DownloadFailure('incomplete');
    }
    final valid = switch (kind) {
      'mp4' => _mp4Prefix(prefix) &&
        String.fromCharCodes(prefix.sublist(4, 8)) == 'ftyp',
      'segment' => _segmentPrefix(prefix),
      'subtitle' => utf8.decode(prefix, allowMalformed: true)
          .replaceFirst('\uFEFF', '').trimLeft().startsWith('WEBVTT'),
      _ => false,
    };
    if (!valid) throw const DownloadFailure('invalidMedia');
    return count;
  }

  /// Strict single-rendition, finite, clear VOD. Reject unsupported playlist
  /// features before fetching segments. The resulting playlist has only
  /// generated local names; no remote URI or credential reaches disk.
  Future<String> _hls(HttpClient client, DownloadMedia media, Directory dir,
      DownloadToken token, DownloadProgress progress) async {
    var manifest = await _manifest(client, media, media.uri, token);
    if (manifest.body.contains('#EXT-X-STREAM-INF:')) {
      final master = HlsSourceManifest.parse(manifest.body, manifest.uri);
      final variant = master?.best(media.lowData ? SourceMode.data : SourceMode.quality,
        independentOnly: true);
      if (variant == null) {
        throw const DownloadFailure('unsupportedHls', unsupported: true);
      }
      manifest = await _manifest(client, media, variant.uri, token);
    }
    final lines = manifest.body.split(RegExp(r'\r?\n')).map((s) => s.trim()).toList();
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
    var received = 0;
    for (final part in parts) {
      _check(media, token);
      final remaining = maxBytes - received;
      if (remaining <= 0) throw const DownloadFailure('sizeLimit');
      received += await _file(client, media, part.uri,
        File(p.join(dir.path, part.name)), token,
        remaining < _segmentLimit ? remaining : _segmentLimit,
        (n, _) => progress(received + n, null), kind: 'segment');
    }
    const entry = 'episode.m3u8';
    await File(p.join(dir.path, entry)).writeAsString(local.join('\n') + '\n', flush: true);
    return entry;
  }

  Future<DownloadResult> transfer(DownloadMedia media, Directory directory,
      DownloadToken token, DownloadProgress progress,
      {void Function()? verifying}) async {
    if (!validUri(media.uri)) throw const DownloadFailure('unsafeAddress');
    final client = _client();
    final detach = token.onCancel(() => client.close(force: true));
    final deadline = Timer(const Duration(hours: 2), () => client.close(force: true));
    try {
      _check(media, token);
      final String entry;
      if (media.hls) {
        entry = await _hls(client, media, directory, token, progress);
      } else {
        entry = 'episode.mp4';
        await _file(client, media, media.uri, File(p.join(directory.path, entry)),
          token, maxBytes, progress, kind: 'mp4');
      }
      final subtitles = <String, String>{};
      var received = 0;
      for (final f in directory.listSync().whereType<File>()) {
        received += f.lengthSync();
      }
      // Only advertised, clear WebVTT tracks are supported in this version.
      // Failure of a required advertised track fails the candidate.
      for (final subtitle in media.subtitles.take(16)) {
        final name = 'sub-' + subtitles.length.toString() + '.vtt';
        final remaining = maxBytes - received;
        if (remaining <= 0) throw const DownloadFailure('sizeLimit');
        received += await _file(client, media, subtitle.uri,
          File(p.join(directory.path, name)), token,
          remaining < 8 * 1024 * 1024 ? remaining : 8 * 1024 * 1024,
          (n, _) => progress(received + n, null), kind: 'subtitle');
        subtitles[name] = subtitle.title;
      }
      if (media.subtitles.length > 16) {
        throw const DownloadFailure('unsupportedMedia', unsupported: true);
      }
      _check(media, token);
      verifying?.call();
      final files = <String, ({int size, String digest})>{};
      await for (final f in directory.list(followLinks: false)) {
        _check(media, token);
        if (f is! File) throw const DownloadFailure('invalidMedia');
        final size = await f.length();
        final digest = (await sha256.bind(f.openRead()).first).toString();
        files[p.basename(f.path)] = (size: size, digest: digest);
      }
      final result = DownloadResult(entry, files, subtitles);
      if (result.bytes > maxBytes) throw const DownloadFailure('sizeLimit');
      _check(media, token);
      return result;
    } finally {
      deadline.cancel();
      detach();
      client.close(force: true);
    }
  }
}
).hasMatch(line)) {
        return false;
      }
    }
    return ended && count > 0 && !pending;
  }

  Future<int> _file(HttpClient client, DownloadMedia media, Uri uri, File file,
      DownloadToken token, int limit, DownloadProgress progress,
      {required String kind}) async {
    final opened = await _get(client, media, uri, token);
    final response = opened.response;
    final total = response.contentLength;
    if (total == 0 || total > limit ||
        response.headers.contentType?.mimeType == 'text/html') {
      final subscription = response.listen((_) {});
      await subscription.cancel();
      throw const DownloadFailure('invalidMedia');
    }
    final prefix = <int>[];
    var count = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in response.timeout(_timeout)) {
        _check(media, token);
        count += chunk.length;
        if (count > limit) throw const DownloadFailure('sizeLimit');
        if (prefix.length < 512) {
          prefix.addAll(chunk.take(512 - prefix.length));
        }
        sink.add(chunk);
        // Bound memory by applying backpressure to the network stream.
        await sink.flush();
        progress(count, total > 0 ? total : null);
      }
    } finally {
      await sink.close();
    }
    if (count == 0 || (total >= 0 && count != total)) {
      throw const DownloadFailure('incomplete');
    }
    final valid = switch (kind) {
      'mp4' => _mp4Prefix(prefix) &&
        String.fromCharCodes(prefix.sublist(4, 8)) == 'ftyp',
      'segment' => _segmentPrefix(prefix),
      'subtitle' => utf8.decode(prefix, allowMalformed: true)
          .replaceFirst('\uFEFF', '').trimLeft().startsWith('WEBVTT'),
      _ => false,
    };
    if (!valid) throw const DownloadFailure('invalidMedia');
    return count;
  }

  /// Strict single-rendition, finite, clear VOD. Reject unsupported playlist
  /// features before fetching segments. The resulting playlist has only
  /// generated local names; no remote URI or credential reaches disk.
  Future<String> _hls(HttpClient client, DownloadMedia media, Directory dir,
      DownloadToken token, DownloadProgress progress) async {
    var manifest = await _manifest(client, media, media.uri, token);
    if (manifest.body.contains('#EXT-X-STREAM-INF:')) {
      final master = HlsSourceManifest.parse(manifest.body, manifest.uri);
      final variant = master?.best(media.lowData ? SourceMode.data : SourceMode.quality,
        independentOnly: true);
      if (variant == null) {
        throw const DownloadFailure('unsupportedHls', unsupported: true);
      }
      manifest = await _manifest(client, media, variant.uri, token);
    }
    final lines = manifest.body.split(RegExp(r'\r?\n')).map((s) => s.trim()).toList();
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
    var received = 0;
    for (final part in parts) {
      _check(media, token);
      final remaining = maxBytes - received;
      if (remaining <= 0) throw const DownloadFailure('sizeLimit');
      received += await _file(client, media, part.uri,
        File(p.join(dir.path, part.name)), token,
        remaining < _segmentLimit ? remaining : _segmentLimit,
        (n, _) => progress(received + n, null), kind: 'segment');
    }
    const entry = 'episode.m3u8';
    await File(p.join(dir.path, entry)).writeAsString(local.join('\n') + '\n', flush: true);
    return entry;
  }

  Future<DownloadResult> transfer(DownloadMedia media, Directory directory,
      DownloadToken token, DownloadProgress progress,
      {void Function()? verifying}) async {
    if (!validUri(media.uri)) throw const DownloadFailure('unsafeAddress');
    final client = _client();
    final detach = token.onCancel(() => client.close(force: true));
    final deadline = Timer(const Duration(hours: 2), () => client.close(force: true));
    try {
      _check(media, token);
      final String entry;
      if (media.hls) {
        entry = await _hls(client, media, directory, token, progress);
      } else {
        entry = 'episode.mp4';
        await _file(client, media, media.uri, File(p.join(directory.path, entry)),
          token, maxBytes, progress, kind: 'mp4');
      }
      final subtitles = <String, String>{};
      var received = 0;
      for (final f in directory.listSync().whereType<File>()) {
        received += f.lengthSync();
      }
      // Only advertised, clear WebVTT tracks are supported in this version.
      // Failure of a required advertised track fails the candidate.
      for (final subtitle in media.subtitles.take(16)) {
        final name = 'sub-' + subtitles.length.toString() + '.vtt';
        final remaining = maxBytes - received;
        if (remaining <= 0) throw const DownloadFailure('sizeLimit');
        received += await _file(client, media, subtitle.uri,
          File(p.join(directory.path, name)), token,
          remaining < 8 * 1024 * 1024 ? remaining : 8 * 1024 * 1024,
          (n, _) => progress(received + n, null), kind: 'subtitle');
        subtitles[name] = subtitle.title;
      }
      if (media.subtitles.length > 16) {
        throw const DownloadFailure('unsupportedMedia', unsupported: true);
      }
      _check(media, token);
      verifying?.call();
      final files = <String, ({int size, String digest})>{};
      await for (final f in directory.list(followLinks: false)) {
        _check(media, token);
        if (f is! File) throw const DownloadFailure('invalidMedia');
        final size = await f.length();
        final digest = (await sha256.bind(f.openRead()).first).toString();
        files[p.basename(f.path)] = (size: size, digest: digest);
      }
      final result = DownloadResult(entry, files, subtitles);
      if (result.bytes > maxBytes) throw const DownloadFailure('sizeLimit');
      _check(media, token);
      return result;
    } finally {
      deadline.cancel();
      detach();
      client.close(force: true);
    }
  }
}
