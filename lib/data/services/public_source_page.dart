import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:jiruhub/data/services/discover_request_scheduler.dart';

class SourcePageException implements Exception {
  const SourcePageException(this.code);
  final String code;
  @override
  String toString() => 'SourcePageException: $code';
}

/// A separate, bounded transport for automatically generated web importers.
/// It never uses the app's authenticated cookies or executes a page's scripts.
abstract final class PublicSourcePage {
  static final _invalidAddress = RegExp(r'[\x00-\x20\x7f\\]');
  static const maxBytes = 2 * 1024 * 1024;

  static bool publicAddress(InternetAddress address) {
    final bytes = address.rawAddress;
    if (bytes.length == 16) return bytes[0] & 0xe0 == 0x20;
    final a = bytes[0], b = bytes[1];
    return a != 0 && a != 10 && a != 127 && a < 224 &&
        !(a == 100 && b >= 64 && b <= 127) &&
        !(a == 169 && b == 254) && !(a == 172 && b >= 16 && b <= 31) &&
        !(a == 192 && (b == 0 || b == 168)) && !(a == 198 && (b == 18 || b == 19));
  }

  static bool validUri(Uri uri, {bool allowLoopbackForTests = false}) {
    if (!const {'http', 'https'}.contains(uri.scheme) || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.authority.contains('@') ||
        _invalidAddress.hasMatch(uri.toString())) {
      return false;
    }
    final address = InternetAddress.tryParse(uri.host);
    if (allowLoopbackForTests && address?.isLoopback == true) return true;
    final host = uri.host.toLowerCase();
    return (uri.port == 80 || uri.port == 443) &&
        host != 'localhost' && !host.endsWith('.localhost') &&
        !host.endsWith('.local') && !host.endsWith('.internal') &&
        (address == null || publicAddress(address));
  }

  static Future<ConnectionTask<Socket>> _connect(Uri uri, String? proxyHost,
      int? proxyPort, bool allowLoopbackForTests, void Function() check,
      Future<List<InternetAddress>> Function(String) lookup) async {
    check();
    if (proxyHost != null || !validUri(uri, allowLoopbackForTests: allowLoopbackForTests)) {
      throw const SourcePageException('blocked');
    }
    final resolved = await lookup(uri.host);
    check();
    final addresses = resolved.where((address) =>
        publicAddress(address) || allowLoopbackForTests && address.isLoopback).toList();
    if (addresses.isEmpty) throw const SourcePageException('blocked');
    final address = addresses.firstWhere((value) => value.type == InternetAddressType.IPv4,
        orElse: () => addresses.first);
    final raw = await Socket.startConnect(address, uri.port);
    try { check(); } catch (_) { raw.cancel(); rethrow; }
    if (uri.scheme == 'http') return raw;
    Socket? socket;
    final secure = raw.socket.then<Socket>((connected) {
      try { check(); } catch (_) { connected.destroy(); rethrow; }
      socket = connected;
      return SecureSocket.secure(connected, host: uri.host).then((secure) {
        try { check(); } catch (_) { secure.destroy(); rethrow; }
        return secure;
      });
    });
    return ConnectionTask.fromSocket(secure, () { raw.cancel(); socket?.destroy(); });
  }

  /// A private connection pool for one imported script. Validate and pin
  /// the resolved address on each new connection, including redirects.
  static HttpClient extensionClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 9)
    ..maxConnectionsPerHost = 4
    ..findProxy = ((_) => 'DIRECT')
    ..connectionFactory = (uri, host, port) => _connect(
        uri, host, port, false, () {}, InternetAddress.lookup);

  /// A user-requested script import uses the same public, cookie-free
  /// connection checks as a page, but only HTTPS and strict text decoding.
  static Future<String> readScript(String address) =>
      _read(address, script: true);

  static Future<String> readIndex(String address) =>
      _read(address, script: true, index: true);

  static Future<String> read(String address, {String? referer,
      DiscoverCancellation? cancellation, Duration timeout = const Duration(seconds: 8),
      bool allowLoopbackForTests = false,
      Future<List<InternetAddress>> Function(String)? lookupForTests}) =>
      _read(address, referer: referer, cancellation: cancellation,
          timeout: timeout, allowLoopbackForTests: allowLoopbackForTests,
          lookupForTests: lookupForTests);

  static Future<String> _read(String address, {String? referer, bool script = false,
      bool index = false,
      DiscoverCancellation? cancellation, Duration timeout = const Duration(seconds: 8),
      bool allowLoopbackForTests = false,
      Future<List<InternetAddress>> Function(String)? lookupForTests}) async {
    final root = Uri.tryParse(address);
    if (root == null || script && (root.scheme != 'https' || root.hasFragment) ||
        !validUri(root, allowLoopbackForTests: allowLoopbackForTests)) {
      throw const SourcePageException('blocked');
    }
    cancellation?.throwIfCancelled();
    var closed = false, timedOut = false;
    final clock = Stopwatch()..start();
    void check() {
      cancellation?.throwIfCancelled();
      if (closed || timedOut || clock.elapsed >= timeout) {
        throw TimeoutException('Source page request timed out', timeout);
      }
    }
    final client = HttpClient()..connectionTimeout = timeout;
    client.connectionFactory = (uri, host, port) => _connect(uri, host, port,
          allowLoopbackForTests, check, lookupForTests ?? InternetAddress.lookup);
    client.findProxy = (_) => 'DIRECT';
    final detach = cancellation?.onCancel((_) => client.close(force: true));
    final timer = Timer(timeout, () { timedOut = true; client.close(force: true); });
    Future<String> request() async {
      var current = root;
      for (var redirects = 0; redirects <= 3; redirects++) {
        check();
        final request = await client.getUrl(current);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, index
            ? 'application/json,text/plain'
            : script
            ? 'application/javascript,text/javascript,text/plain'
            : 'text/html,application/xhtml+xml');
        request.headers.set(HttpHeaders.userAgentHeader, 'Sameeri-Source/1.0');
        final previous = referer == null ? null : Uri.tryParse(referer);
        if (previous != null && previous.hasAuthority &&
            const {'http', 'https'}.contains(previous.scheme) && previous.origin == current.origin) {
          request.headers.set(HttpHeaders.refererHeader, previous.removeFragment().toString());
        }
        final response = await request.close();
        final reader = StreamIterator<List<int>>(response);
        try {
          if (response.isRedirect) {
            final location = response.headers.value(HttpHeaders.locationHeader);
            final target = location == null ? null : current.resolve(location);
            // The JS parser uses the requested URL as its relative-link base.
            // Require equivalent paths so a redirect cannot silently change it.
            if (target == null || !validUri(target, allowLoopbackForTests: allowLoopbackForTests) ||
                target.host != root.host ||
                (target.path.isEmpty ? '/' : target.path) != (root.path.isEmpty ? '/' : root.path) ||
                target.query != root.query || current.scheme == 'https' && target.scheme != 'https' ||
                target.port != root.port && !(root.scheme == 'http' && target.scheme == 'https' && target.port == 443)) {
              throw const SourcePageException('unsupported');
            }
            current = target;
            continue;
          }
          if (const {401, 403, 429}.contains(response.statusCode)) {
            throw const SourcePageException('blocked');
          }
          if (response.statusCode != HttpStatus.ok) throw const SourcePageException('network');
          final mime = response.headers.contentType?.mimeType;
          final allowed = index
              ? const {'application/json', 'text/plain'}
              : script
              ? const {'application/javascript', 'text/javascript', 'text/plain'}
              : const {'text/html', 'application/xhtml+xml'};
          if (mime != null && !allowed.contains(mime)) {
            throw const SourcePageException('unsupported');
          }
          if (response.contentLength > maxBytes) throw const SourcePageException('unsupported');
          final bytes = BytesBuilder(copy: false);
          while (await reader.moveNext()) {
            cancellation?.throwIfCancelled();
            if (bytes.length + reader.current.length > maxBytes) {
              throw const SourcePageException('unsupported');
            }
            bytes.add(reader.current);
          }
          final data = bytes.takeBytes();
          // Do not silently remove a script BOM before checking a repository hash.
          if (script && !index && data.length >= 3 &&
              data[0] == 0xef && data[1] == 0xbb && data[2] == 0xbf) {
            return '\ufeff${utf8.decode(data)}';
          }
          return utf8.decode(data, allowMalformed: !script);
        } finally { await reader.cancel(); }
      }
      throw const SourcePageException('unsupported');
    }
    try { return await request().timeout(timeout); }
    catch (_) {
      cancellation?.throwIfCancelled();
      if (timedOut || clock.elapsed >= timeout) {
        throw TimeoutException('Source page request timed out', timeout);
      }
      rethrow;
    } finally { closed = true; timer.cancel(); detach?.call(); client.close(force: true); }
  }
}
