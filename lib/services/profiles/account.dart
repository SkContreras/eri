import 'dart:async';
import 'package:flutter/services.dart' show rootBundle;
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'devices.dart';
import 'vault.dart';

/// The system browser handles consent. The callback only listens locally
/// while signing in. No client secret or provider refresh token is bundled.
class AccountLogin {
  AccountLogin(this.slot, {this.storage = const FlutterSecureStorage()});
  final String slot;
  final FlutterSecureStorage storage;
  static const redirect = 'http://127.0.0.1:49327/eri/auth';
  static const providers = ['google', 'discord'];
  Json? _session;
  String? get provider => _session?['provider'] as String?;
  String? get id => _session?['uid'] as String?;
  Completer<String>? _callback;
  bool _cancelled = false;
  void _check() {
    if (_cancelled) throw const SyncFailure('cancelled');
  }

  void cancel() {
    _cancelled = true;
    final callback = _callback;
    if (callback != null && !callback.isCompleted) callback.complete('');
  }

  static Uri authorize(String provider, String verifier) {
    if (!providers.contains(provider)) throw const SyncFailure('invalid');
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    return Uri.https('$profileProject.supabase.co', '/auth/v1/authorize', {
      'provider': provider,
      'redirect_to': redirect,
      'code_challenge': challenge,
      'code_challenge_method': 's256',
    });
  }

  static String? callback(Uri uri) {
    if (uri.path != '/eri/auth' || uri.queryParameters.containsKey('error')) {
      return null;
    }
    final code = uri.queryParameters['code'];
    return code != null && RegExp(r'^[a-zA-Z0-9_-]{16,256}$').hasMatch(code)
        ? code
        : null;
  }

  /// Everything the browser needs is local. Do not echo the callback URL,
  /// provider error or PKCE code into the document.
  static String returnPage(
    bool received, {
    String artwork = '',
    bool es = true,
  }) {
    final heading = received
        ? (es ? 'Vuelve a Eri' : 'Return to Eri')
        : (es ? 'Acceso cancelado' : 'Sign-in canceled');
    final text = received
        ? (es
              ? 'Termina de iniciar sesión en la aplicación. Ya puedes cerrar esta pestaña.'
              : 'Complete sign-in in Eri. You can close this tab.')
        : (es
              ? 'Puedes volver a intentarlo desde la aplicación.'
              : 'You can try again from the app.');
    return '''<!doctype html><html lang="${es ? 'es' : 'en'}">
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>$heading · Sameeri</title>
<style>
*{box-sizing:border-box}body{margin:0;display:grid;min-height:100svh;place-items:center;padding:22px;color:#f9faff;font:17px/1.6 system-ui;background:radial-gradient(ellipse at 80% 15%,#2c3157,#101322 68%)}
main{background:#191f35;border:1px solid #ffffff25;border-radius:28px;overflow:hidden;max-width:520px;text-align:center;box-shadow:0 35px 90px #06091488;animation:enter .55s ease-out}
header{height:clamp(130px,30vh,230px);background:linear-gradient(0deg,#191f35,transparent 50%),url(data:image/webp;base64,$artwork) 80% 36%/cover}
b{background:#fdabcd;display:grid;place-items:center;border:6px solid #191f35;border-radius:50%;color:#23152b;width:68px;height:68px;margin:-39px auto 0;font-size:30px}h1{font-size:clamp(26px,6vw,40px);letter-spacing:-.045em;margin:10px 12px}p{margin:0 8% 34px;color:#d1d6ee}
@keyframes enter{from{opacity:0;transform:translateY(12px)}}@media(prefers-reduced-motion:reduce){main{animation:none}}
</style><main><header></header><b>${received ? '✓' : '!'}</b><h1>$heading</h1><p>$text</p></main></html>''';
  }

  Future<void> login(String provider) async {
    if (_callback != null) throw const SyncFailure('busy');
    _cancelled = false;
    final received = _callback = Completer<String>();
    try {
      await _login(provider, received);
    } finally {
      _callback = null;
    }
  }

  Future<void> _login(String provider, Completer<String> received) async {
    final info = await apiJson('auth/v1/settings', null);
    _check();
    if (info['external']?[provider] != true) {
      throw const SyncFailure('provider');
    }
    final verifier = ManagedVault.random();
    final auth = authorize(provider, verifier);
    final endpoint = Uri.parse(redirect);
    final image = await rootBundle.load('assets/community/welcome.webp');
    _check();
    final art = base64Encode(
      image.buffer.asUint8List(image.offsetInBytes, image.lengthInBytes),
    );
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      endpoint.port,
    );
    try {
      _check();
      server.listen((req) async {
        try {
          final allowed =
              req.method == 'GET' &&
              req.headers.host == endpoint.host &&
              req.headers.port == endpoint.port &&
              req.uri.path == endpoint.path;
          final code = allowed ? callback(req.uri) : null;
          req.response
            ..headers.set('Cache-Control', 'no-store')
            ..headers.set('Referrer-Policy', 'no-referrer')
            ..headers.set(
              'Content-Security-Policy',
              "default-src 'none'; img-src data:; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
            )
            ..headers.contentType = ContentType.html
            ..statusCode = code == null ? 400 : 200
            ..write(
              returnPage(
                code != null,
                artwork: allowed ? art : '',
                es: !(req.headers.value('accept-language') ?? '').startsWith(
                  'en',
                ),
              ),
            );
          await req.response.close();
          if (!received.isCompleted &&
              allowed &&
              (code != null || req.uri.queryParameters.containsKey('error'))) {
            received.complete(code ?? '');
          }
        } catch (_) {
          req.response.close().ignore();
        }
      }, onError: (Object _) => cancel());
      // Some Linux launchers stay alive for the entire browser session.
      unawaited(
        ExternalBrowserService.open(auth).then((opened) {
          if (!opened && !received.isCompleted) {
            received.completeError(const SyncFailure('browser'));
          }
        }),
      );
      final code = await received.future.timeout(
        const Duration(minutes: 4),
        onTimeout: () => '',
      );
      if (code.isEmpty) throw const SyncFailure('cancelled');
      final response = await apiJson(
        'auth/v1/token',
        {'auth_code': code, 'code_verifier': verifier},
        query: {'grant_type': 'pkce'},
      );
      _check();
      await _save(response, provider, signingIn: true);
    } finally {
      await server.close(force: true);
    }
  }

  Future<void> restore() async {
    final value = await storage.read(key: slot);
    if (value == null) throw const SyncFailure('login');
    _session = jsonDecode(value) as Json;
  }

  Future<void> _save(
    Json data,
    String provider, {
    bool signingIn = false,
  }) async {
    final uid = data['user']?['id'];
    if (data['access_token'] is! String ||
        data['refresh_token'] is! String ||
        uid is! String ||
        (_session != null && id != uid)) {
      throw const SyncFailure('login');
    }
    final session = <String, dynamic>{
      'provider': provider,
      'uid': uid,
      'access': data['access_token'],
      'refresh': data['refresh_token'],
      'until':
          DateTime.now().millisecondsSinceEpoch +
          (data['expires_in'] as int) * 1000,
    };
    await storage.write(key: slot, value: jsonEncode(session));
    if (signingIn && _cancelled) {
      if (_session == null) {
        await storage.delete(key: slot);
      } else {
        await storage.write(key: slot, value: jsonEncode(_session));
      }
      _check();
    }
    _session = session;
  }

  Future<String>? _refreshing;
  // Roster images and chat can all request access at the same time. Refresh
  // once so a rotating refresh token is never redeemed by multiple requests.
  Future<String> access() =>
      _refreshing ??= _access().whenComplete(() => _refreshing = null);

  Future<String> _access() async {
    if (_session == null) throw const SyncFailure('login');
    if ((_session!['until'] as int) <
        DateTime.now().millisecondsSinceEpoch + 90000) {
      try {
        final updated = await apiJson(
          'auth/v1/token',
          {'refresh_token': _session!['refresh']},
          query: {'grant_type': 'refresh_token'},
        );
        await _save(updated, provider!);
      } on SyncFailure catch (e) {
        if (e.reason == 'login') _session = null;
        rethrow;
      }
    }
    return _session!['access'] as String;
  }

  void invalidate() => _session = null;

  Future<void> logout() async {
    try {
      if (_session != null) {
        await apiJson(
          'auth/v1/logout',
          {},
          bearer: await access(),
          query: {'scope': 'local'},
        );
      }
    } finally {
      _session = null;
      await storage.delete(key: slot);
    }
  }
}
