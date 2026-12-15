import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// For a separate public client registered with the exact loopback redirect.
/// The normal client remains available when the provider does not echo state.
class AniListLoopback {
  static const clientId = String.fromEnvironment('SAMEERI_ANILIST_DESKTOP_CLIENT_ID');
  static const redirect = 'http://127.0.0.1:49328/eri/anilist';
  static bool get available => (Platform.isWindows || Platform.isLinux) &&
      RegExp(r'^[1-9]\d+$').hasMatch(clientId);

  final _done = Completer<String?>();
  HttpServer? _server;
  static String _random() {
    final rng = Random.secure();
    return base64Url.encode(List.generate(24, (_) => rng.nextInt(256)));
  }
  final _state = _random();
  final _nonce = _random();
  void cancel() {
    if (!_done.isCompleted) _done.complete(null);
  }

  Future<String?> authorize(Future<bool> Function(Uri) open,
      {String id = clientId, int port = 49328, Duration timeout = const Duration(minutes: 3)}) async {
    try {
      if (id.isEmpty || _done.isCompleted) return null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4,port);
      _server = server;
      if (_done.isCompleted) return null;
      final callback = Uri.parse(redirect).replace(port:server.port);
      server.idleTimeout = const Duration(seconds:5);
      server.listen((request) => unawaited(_handle(request,callback)),onError: (Object _) => cancel());
      final url = Uri.https('anilist.co','/api/v2/oauth/authorize',{
        'client_id':id,'response_type':'token','state':_state,
        'redirect_uri':callback.toString(),
      });
      if (!await open(url)) return null;
      return await _done.future.timeout(timeout,onTimeout:()=>null);
    } catch (_) {
      return null;
    } finally {
      cancel();
      await _server?.close(force:true);
    }
  }

  Future<void> _handle(HttpRequest request,Uri callback) async {
    final out = request.response;
    try {
      out.headers.set('Cache-Control','no-store');
      out.headers.set('Referrer-Policy','no-referrer');
      out.headers.set('X-Content-Type-Options','nosniff');
      out.headers.set('Content-Security-Policy',
          "default-src 'none'; script-src 'nonce-$_nonce'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'");
      out.statusCode = 400;
      if (_done.isCompleted || request.headers.value('host') != callback.authority ||
          request.uri.hasQuery || request.uri.hasAuthority) return;
      if (request.method == 'GET' && request.uri.path == callback.path) {
        out.statusCode = 200;
        out.headers.contentType = ContentType.html;
        out.write('''<!doctype html><meta charset="utf-8"><title>Eri · AniList</title>
<p id="msg">Vuelve a Eri para continuar.</p><script nonce="$_nonce">
const data = location.hash.slice(1);
history.replaceState(null,'',location.pathname);
if (data) fetch('/eri/result',{method:'POST',credentials:'omit',redirect:'error',
  headers:{'Content-Type':'application/x-www-form-urlencoded'},body:data})
  .then(r=>{if(r.ok)window.close()}).catch(()=>{});
</script>''');
        return;
      }
      if (request.uri.path != '/eri/result' || request.method != 'POST' ||
          request.headers.value('origin') != callback.origin ||
          request.headers.contentType?.mimeType != 'application/x-www-form-urlencoded' ||
          request.contentLength < 1 || request.contentLength > 8192) return;
      final body = await utf8.decoder.bind(request).join().timeout(const Duration(seconds:4));
      final data = Uri.splitQueryString(body);
      final token = data['access_token'];
      if (data['state'] != _state || token == null || token.isEmpty || _done.isCompleted) return;
      out.statusCode = 204;
      await out.close();
      if (!_done.isCompleted) _done.complete(token);
      return;
    } catch (_) {
      // Invalid input must not terminate a pending login or expose a token.
    } finally {
      try { await out.close(); } catch (_) {}
    }
  }
}
