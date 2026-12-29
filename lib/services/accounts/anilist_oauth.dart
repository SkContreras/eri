import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// For a separate public client registered with the exact loopback redirect.
/// The normal client remains available when the provider does not echo state.
class AniListLoopback {
  // Public AniList registration for Sameeri Desktop. Never ship a client secret.
  static const clientId = String.fromEnvironment(
    'SAMEERI_ANILIST_DESKTOP_CLIENT_ID',
    defaultValue: '62151',
  );
  static const redirect = 'http://127.0.0.1:49328/eri/anilist';
  static bool get available =>
      (Platform.isWindows || Platform.isLinux) &&
      RegExp(r'^[1-9]\d+$').hasMatch(clientId);

  final _done = Completer<String?>();
  bool _started = false;
  HttpServer? _server;

  Uri? get callbackUri {
    final server = _server;
    return server == null
        ? null
        : Uri.parse(redirect).replace(port: server.port);
  }

  static String _random() {
    final rng = Random.secure();
    return base64Url.encode(List.generate(24, (_) => rng.nextInt(256)));
  }

  final _state = _random();
  final _nonce = _random();
  void cancel() {
    if (!_done.isCompleted) _done.complete(null);
  }

  Future<String?> authorize(
    Future<bool> Function(Uri) open, {
    String id = clientId,
    int port = 49328,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    if (_started || _done.isCompleted || !RegExp(r'^[1-9]\d*$').hasMatch(id)) {
      return null;
    }
    _started = true;
    final deadline = Timer(timeout, cancel);
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      _server = server;
      if (_done.isCompleted) return null;
      final callback = callbackUri!;
      server.idleTimeout = const Duration(seconds: 5);
      server.listen(
        (request) => unawaited(_handle(request, callback)),
        onError: (Object _) => cancel(),
      );
      // AniList uses the callback registered for this client. Passing
      // redirect_uri here causes unsupported_grant_type after sign-in.
      final url = Uri.https('anilist.co', '/api/v2/oauth/authorize', {
        'client_id': id,
        'response_type': 'token',
        'state': _state,
      });
      final opened = await Future.any([
        open(url),
        _done.future.then((token) => token != null),
      ]);
      if (!opened) return null;
      return await _done.future;
    } catch (_) {
      return null;
    } finally {
      deadline.cancel();
      cancel();
      await _server?.close(force: true);
      _server = null;
    }
  }

  Future<void> _handle(HttpRequest request, Uri callback) async {
    final out = request.response;
    try {
      out.headers.set('Cache-Control', 'no-store');
      out.headers.set('Referrer-Policy', 'no-referrer');
      out.headers.set('X-Content-Type-Options', 'nosniff');
      out.headers.set(
        'Content-Security-Policy',
        "default-src 'none'; script-src 'nonce-$_nonce'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'",
      );
      out.statusCode = 400;
      if (_done.isCompleted ||
          request.headers.value('host') != callback.authority ||
          request.uri.hasQuery ||
          request.uri.hasAuthority) {
        return;
      }
      if (request.method == 'GET' && request.uri.path == callback.path) {
        out.statusCode = 200;
        out.headers.contentType = ContentType.html;
        out.write('''<!doctype html><html lang="es"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Sameeri · AniList</title>
<h1>Sameeri · AniList</h1>
<p id="msg" role="status">Recibiendo la autorización…</p><script nonce="$_nonce">
const data = location.hash.slice(1);
history.replaceState(null, '', location.pathname);
const message = document.getElementById('msg');
const retry = () => {
  message.textContent = 'No se pudo completar la autorización. Vuelve a Sameeri y pulsa Reintentar.';
};
if (!data) {
  retry();
} else {
  fetch('/eri/result', {method: 'POST', credentials: 'omit', redirect: 'error',
    headers: {'Content-Type': 'application/x-www-form-urlencoded'}, body: data})
    .then(response => {
      if (response.status !== 204) return retry();
      message.textContent = 'Autorización recibida. Puedes cerrar esta pestaña y volver a Sameeri.';
      window.close();
    }).catch(retry);
}
</script></html>''');
        return;
      }
      if (request.uri.path != '/eri/result' ||
          request.method != 'POST' ||
          request.headers.value('origin') != callback.origin ||
          request.headers.contentType?.mimeType !=
              'application/x-www-form-urlencoded' ||
          request.contentLength < 1 ||
          request.contentLength > 8192) {
        return;
      }
      final body = await utf8.decoder
          .bind(request)
          .join()
          .timeout(const Duration(seconds: 4));
      final data = Uri(query: body).queryParametersAll;
      if (_done.isCompleted ||
          data['state']?.length != 1 ||
          data['state']!.single != _state) {
        return;
      }
      if (data.containsKey('error')) {
        out.statusCode = 403;
        await out.close();
        cancel();
        return;
      }
      final tokens = data['access_token'];
      if (tokens == null || tokens.length != 1 || tokens.single.isEmpty) return;
      final token = tokens.single;
      out.statusCode = 204;
      await out.close();
      if (!_done.isCompleted) _done.complete(token);
      return;
    } catch (_) {
      // Invalid input must not terminate a pending login or expose a token.
    } finally {
      try {
        await out.close();
      } catch (_) {}
    }
  }
}
