import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// One SDK helper per opened file, scoped to the current episode.
class MegaPlayback {
  static final _file = RegExp(
    r'^https://(?:www\.)?mega\.(?:co\.)?nz/(?:#!|embed/!|(?:file|embed)/)([A-Za-z0-9_-]{8})[!#]([A-Za-z0-9_-]{43})$',
  );
  static String? canonical(String url) {
    final match = _file.firstMatch(url);
    if (match == null) return null;
    return 'https://mega.nz/file/${match[1]}#${match[2]}';
  }

  final Future<Process> Function(String cwd)? launch;
  MegaPlayback({this.launch});
  final _sessions = <String, _Session>{};

  Future<String?> open(String address) async {
    final file = canonical(address);
    if (file == null) return null;
    final exe = File(
      Platform.resolvedExecutable,
    ).parent.uri.resolve('eri-mega.exe').toFilePath();
    if (launch == null && (!Platform.isWindows || !File(exe).existsSync())) {
      return null;
    }
    final previous = _sessions[file];
    if (previous != null) return previous.ready;
    if (_sessions.length >= 3) return null;
    final session = _Session(() {
      _sessions.remove(file);
    });
    _sessions[file] = session;
    return session.ready = session.start(
      file,
      launch ?? (cwd) => Process.start(exe, [], workingDirectory: cwd),
    );
  }

  void reset() {
    for (final session in _sessions.values.toList()) {
      unawaited(session.close());
    }
  }
}

class _Session {
  _Session(this.remove);
  final void Function() remove;
  late final Future<String?> ready;
  final client = HttpClient()
    ..autoUncompress = false
    ..findProxy = (_) => 'DIRECT';
  bool closed = false;
  HttpServer? server;
  Process? process;
  final dir = Directory.systemTemp.createTempSync('eri-mega-');

  Future<String?> start(
    String file,
    Future<Process> Function(String) launch,
  ) async {
    try {
      final child = await launch(dir.path);
      process = child;
      unawaited(child.stderr.drain<void>());
      unawaited(child.exitCode.then((_) => close()));
      if (closed) {
        child.kill();
        return null;
      }
      unawaited(child.stdin.done.catchError((Object _) {}));
      child.stdin.writeln(file);
      final line = await child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((s) => s.startsWith('ERI_MEGA '))
          .timeout(const Duration(seconds: 8));
      final sdk = Uri.parse(line.substring(9));
      if (closed ||
          sdk.scheme != 'http' ||
          sdk.host != '127.0.0.1' ||
          sdk.userInfo.isNotEmpty ||
          sdk.port < 49152 ||
          sdk.port > 65535 ||
          sdk.path.length < 2 ||
          sdk.hasFragment) {
        throw const FormatException();
      }
      // Hide SDK tokens from player logs. Forward only byte range requests.
      final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (closed) {
        await local.close(force: true);
        return null;
      }
      server = local;
      final rng = Random.secure();
      final path =
          '/${base64Url.encode(List.generate(24, (_) => rng.nextInt(256)))}';
      local.listen(
        (request) => serve(request, path, sdk),
        onError: (Object _) => unawaited(close()),
      );
      return 'http://127.0.0.1:${local.port}$path';
    } catch (_) {
      await close();
      return null;
    }
  }

  Future<void> serve(HttpRequest request, String path, Uri sdk) async {
    final out = request.response;
    try {
      final range = request.headers.value('range');
      if (request.uri.toString() != path ||
          !{'GET', 'HEAD'}.contains(request.method) ||
          (range != null &&
              !RegExp(r'^bytes=(?:\d+-\d*|-\d+)$').hasMatch(range))) {
        out.statusCode = 404;
        return;
      }
      final upstream = await client.openUrl(request.method, sdk);
      upstream.followRedirects = false;
      if (range != null) upstream.headers.set('range', range);
      final response = await upstream.close().timeout(
        const Duration(seconds: 15),
      );
      if (!{200, 206}.contains(response.statusCode)) {
        out.statusCode = response.statusCode == 416 ? 416 : 502;
        await response.drain<void>();
        return;
      }
      out.statusCode = response.statusCode;
      for (final name in [
        'content-length',
        'content-type',
        'accept-ranges',
        'content-range',
      ]) {
        final value = response.headers.value(name);
        if (value != null) out.headers.set(name, value);
      }
      out.headers.set('cache-control', 'no-store');
      await out.addStream(response);
    } catch (_) {
      try {
        out.statusCode = 502;
      } catch (_) {}
    } finally {
      try {
        await out.close();
      } catch (_) {}
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    remove();
    client.close(force: true);
    await server?.close(force: true);
    final child = process;
    if (child != null) {
      try {
        await child.stdin.close().timeout(const Duration(milliseconds: 500));
        await child.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {
        child.kill();
      }
    }
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}
