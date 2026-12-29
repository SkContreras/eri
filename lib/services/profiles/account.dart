import 'dart:async';
import 'package:flutter/services.dart' show rootBundle;
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'devices.dart';
import 'vault.dart';

typedef AccountRequest =
    Future<Json> Function(
      String path,
      Json? body, {
      String? bearer,
      Map<String, String>? query,
    });

/// The system browser handles consent. The callback only listens locally
/// while signing in. No client secret or provider refresh token is bundled.
class AccountLogin {
  AccountLogin(
    this.slot, {
    this.storage = const FlutterSecureStorage(),
    this.request = apiJson,
    this.openBrowser = ExternalBrowserService.open,
  });
  final AccountRequest request;
  final Future<bool> Function(Uri) openBrowser;

  // Report failures of the credential store separately from HTTP errors.
  // Never include platform messages, browser URLs or session data in errors.
  Future<T> _secure<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } catch (_) {
      throw const SyncFailure('secure_storage');
    }
  }

  final String slot;
  final FlutterSecureStorage storage;
  static const redirect = 'http://127.0.0.1:49327/eri/auth';
  static const providers = ['google', 'discord'];
  Json? _session;
  String? get provider => _session?['provider'] as String?;
  String? get id => _session?['uid'] as String?;
  String? get displayName => _session?['name'] as String?;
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

  Future<bool> hasSession() => _secure(() => storage.containsKey(key: slot));

  static String challengeOf(String verifier) => base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll('=', '');

  static Uri authorize(String provider, String verifier) =>
      _authorization(provider, challengeOf(verifier));

  static Uri _authorization(String provider, String challenge) {
    if (!providers.contains(provider) ||
        !RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(challenge)) {
      throw const SyncFailure('invalid');
    }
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
    final values = uri.queryParametersAll['code'];
    if (values == null || values.length != 1) return null;
    final code = values.single;
    return RegExp(r'^[a-zA-Z0-9_-]{16,256}$').hasMatch(code) ? code : null;
  }

  /// Everything the browser needs is local. Do not echo the callback URL,
  /// provider error or PKCE code into the document.
  static String returnPage(
    bool received, {
    String artwork = '',
    bool es = true,
    bool failed = false,
    bool forTv = false,
  }) {
    final heading = received
        ? forTv
              ? (es ? 'TV vinculada' : 'TV linked')
              : (es ? 'Vuelve a Eri' : 'Return to Eri')
        : failed
        ? (es ? 'No se pudo iniciar sesión' : 'Sign-in failed')
        : (es ? 'Acceso cancelado' : 'Sign-in canceled');
    final text = received
        ? (es
              ? 'Sesión iniciada. Ya puedes cerrar esta pestaña.'
              : 'Signed in. You can close this tab.')
        : failed
        ? (es
              ? 'Vuelve a la aplicación para ver cómo solucionarlo.'
              : 'Return to the app for details on how to fix this.')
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

  Future<void> login(
    String provider, {
    void Function(bool)? waitingForBrowser,
  }) async {
    if (_callback != null) throw const SyncFailure('busy');
    _cancelled = false;
    final received = _callback = Completer<String>();
    try {
      if (!providers.contains(provider)) throw const SyncFailure('invalid');
      // libsecret also checks that the desktop keyring can be unlocked on a
      // lookup. Do this before sending the user to Google or Discord.
      await hasSession();
      _check();
      final verifier = ManagedVault.random();
      await _login(
        provider,
        received,
        waitingForBrowser,
        challenge: challengeOf(verifier),
        complete: (code) => _exchange(provider, code, verifier),
      );
    } finally {
      _callback = null;
    }
  }

  /// The browser is on the PC. Only the TV knows the verifier and exchanges
  /// the short-lived authorization code. Never reuse the desktop session.
  Future<void> authorizeTv(
    String provider,
    String challenge,
    Future<void> Function(String code) deliver,
  ) async {
    if (_callback != null) throw const SyncFailure('busy');
    _cancelled = false;
    final received = _callback = Completer<String>();
    try {
      await _login(
        provider,
        received,
        null,
        challenge: challenge,
        complete: deliver,
        forTv: true,
      );
    } finally {
      _callback = null;
    }
  }

  Future<void> redeemTv(
    String provider,
    String code,
    String verifier, {
    required bool Function(String) accepts,
  }) async {
    if (_session != null ||
        !providers.contains(provider) ||
        !RegExp(r'^[a-zA-Z0-9_-]{16,256}$').hasMatch(code)) {
      throw const SyncFailure('invalid');
    }
    _cancelled = false;
    await _exchange(provider, code, verifier, accepts: accepts);
  }

  Future<void> _exchange(
    String provider,
    String code,
    String verifier, {
    bool Function(String)? accepts,
  }) async {
    final response = await request(
      'auth/v1/token',
      {'auth_code': code, 'code_verifier': verifier},
      query: {'grant_type': 'pkce'},
    );
    final user = response['user'];
    try {
      _check();
      if (accepts != null) {
        final uid = user is Json ? user['id'] : null;
        if (uid is! String || !accepts(uid)) {
          throw const SyncFailure('different_account');
        }
      }
      await _save(response, provider, signingIn: true);
    } catch (_) {
      if (accepts != null) {
        final token = response['access_token'];
        if (token is String && token.isNotEmpty) {
          request(
            'auth/v1/logout',
            {},
            bearer: token,
            query: {'scope': 'local'},
          ).ignore();
        }
      }
      rethrow;
    }
  }

  Future<void> _login(
    String provider,
    Completer<String> received,
    void Function(bool)? waitingForBrowser, {
    required String challenge,
    required Future<void> Function(String) complete,
    bool forTv = false,
  }) async {
    final info = await request('auth/v1/settings', null);
    _check();
    if (info['external']?[provider] != true) {
      throw const SyncFailure('provider');
    }
    final auth = _authorization(provider, challenge);
    final endpoint = Uri.parse(redirect);
    final image = await rootBundle.load('assets/community/welcome.webp');
    _check();
    final art = base64Encode(
      image.buffer.asUint8List(image.offsetInBytes, image.lengthInBytes),
    );
    late final HttpServer server;
    try {
      server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        endpoint.port,
      );
    } on SocketException {
      throw const SyncFailure('login_listener');
    }
    final saved = Completer<bool>();
    final delivered = Completer<void>();
    var callbackAccepted = false;
    var denied = false;
    try {
      _check();
      server.listen((req) async {
        var resultPage = false;
        try {
          final allowed =
              req.method == 'GET' &&
              req.headers.host == endpoint.host &&
              req.headers.port == server.port;
          final code = allowed ? callback(req.uri) : null;
          final response = req.response
            ..headers.set('Cache-Control', 'no-store')
            ..headers.set('Referrer-Policy', 'no-referrer')
            ..headers.set(
              'Content-Security-Policy',
              "default-src 'none'; img-src data:; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
            );
          if (allowed &&
              req.uri.path == endpoint.path &&
              !received.isCompleted &&
              (code != null || req.uri.queryParameters.containsKey('error'))) {
            // Only the first valid callback can start an exchange. Keep the
            // one-use code out of the address bar on the final screen.
            callbackAccepted = true;
            denied = code == null;
            response
              ..statusCode = HttpStatus.seeOther
              ..headers.set(HttpHeaders.locationHeader, '/eri/result');
            received.complete(code ?? '');
          } else if (allowed &&
              callbackAccepted &&
              req.uri.path == '/eri/result' &&
              !req.uri.hasQuery) {
            resultPage = true;
            // A callback alone does not imply a usable, saved session.
            final success = await saved.future;
            response
              ..headers.contentType = ContentType.html
              ..write(
                returnPage(
                  success,
                  forTv: forTv,
                  failed: !success && !denied && !_cancelled,
                  artwork: art,
                  es: !(req.headers.value('accept-language') ?? '').startsWith(
                    'en',
                  ),
                ),
              );
          } else {
            response.statusCode = HttpStatus.badRequest;
          }
          await response.close();
        } catch (_) {
          req.response.close().ignore();
        } finally {
          if (resultPage && !delivered.isCompleted) delivered.complete();
        }
      }, onError: (Object _) => cancel());
      waitingForBrowser?.call(true);
      // Some Linux launchers stay alive for the entire browser session.
      unawaited(
        openBrowser(auth).catchError((Object _) => false).then((opened) {
          if (!opened && !received.isCompleted) {
            received.completeError(const SyncFailure('browser'));
          }
        }),
      );
      final code = await received.future.timeout(
        const Duration(minutes: 4),
        onTimeout: () => '',
      );
      waitingForBrowser?.call(false);
      _check();
      if (code.isEmpty) throw const SyncFailure('cancelled');
      await complete(code);
      saved.complete(true);
    } finally {
      if (!saved.isCompleted) saved.complete(false);
      if (callbackAccepted) {
        // Closing the browser early must not block completion in the app.
        await delivered.future.timeout(
          const Duration(seconds: 1),
          onTimeout: () {},
        );
      }
      await server.close(force: true);
    }
  }

  Future<void> restore() async {
    final value = await _secure(() => storage.read(key: slot));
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
        (data['access_token'] as String).isEmpty ||
        data['refresh_token'] is! String ||
        (data['refresh_token'] as String).isEmpty ||
        data['expires_in'] is! int ||
        (data['expires_in'] as int) <= 0 ||
        uid is! String ||
        uid.isEmpty ||
        (_session != null && id != uid)) {
      throw const SyncFailure('login');
    }
    final metadata = data['user']?['user_metadata'];
    final name = metadata is Json
        ? metadata['full_name'] ?? metadata['name'] ?? metadata['user_name']
        : null;
    final session = <String, dynamic>{
      'provider': provider,
      'uid': uid,
      if (name is String && name.trim().isNotEmpty && name.length <= 100)
        'name': name.trim()
      else if (displayName != null)
        'name': displayName,
      'access': data['access_token'],
      'refresh': data['refresh_token'],
      'until':
          DateTime.now().millisecondsSinceEpoch +
          (data['expires_in'] as int) * 1000,
    };
    final encoded = jsonEncode(session);
    await _secure(() => storage.write(key: slot, value: encoded));
    // A platform keystore can acknowledge a write without persisting it.
    // An OAuth browser receipt must mean this exact session can be restored.
    if (signingIn) {
      try {
        if (await _secure(() => storage.read(key: slot)) != encoded) {
          throw const SyncFailure('secure_storage');
        }
        _check();
      } catch (_) {
        if (_session == null) {
          await _secure(() => storage.delete(key: slot));
        } else {
          await _secure(
            () => storage.write(key: slot, value: jsonEncode(_session)),
          );
        }
        rethrow;
      }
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
        final updated = await request(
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
        await request(
          'auth/v1/logout',
          {},
          bearer: await access(),
          query: {'scope': 'local'},
        );
      }
    } finally {
      _session = null;
      await _secure(() => storage.delete(key: slot));
    }
  }
}
