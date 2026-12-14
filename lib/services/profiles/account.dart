import 'dart:async';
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
  void cancel() {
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

  Future<void> login(String provider) async {
    if (_callback != null) return;
    final info = await apiJson('auth/v1/settings', null);
    if (info['external']?[provider] != true) {
      throw const SyncFailure('provider');
    }
    final verifier = ManagedVault.random();
    final auth = authorize(provider, verifier);
    final endpoint = Uri.parse(redirect);
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      endpoint.port,
    );
    final received = _callback = Completer<String>();
    try {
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
            ..headers.set('Content-Security-Policy', "default-src 'none'")
            ..headers.contentType = ContentType.text
            ..statusCode = code == null ? 400 : 200
            ..write(
              code != null
                  ? 'Eri · Vuelve a la aplicación para terminar.'
                  : 'Eri · Solicitud no válida o cancelada.',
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
      if (!await ExternalBrowserService.open(auth)) {
        throw const SyncFailure('browser');
      }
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
      await _save(response, provider);
    } finally {
      _callback = null;
      await server.close(force: true);
    }
  }

  Future<void> restore() async {
    final value = await storage.read(key: slot);
    if (value == null) throw const SyncFailure('login');
    _session = jsonDecode(value) as Json;
  }

  Future<void> _save(Json data, String provider) async {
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
    _session = session;
  }

  Future<String> access() async {
    if (_session == null) throw const SyncFailure('login');
    if ((_session!['until'] as int) <
        DateTime.now().millisecondsSinceEpoch + 90000) {
      final updated = await apiJson(
        'auth/v1/token',
        {'refresh_token': _session!['refresh']},
        query: {'grant_type': 'refresh_token'},
      );
      await _save(updated, provider!);
    }
    return _session!['access'] as String;
  }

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
      await storage.delete(key: slot);
      _session = null;
    }
  }
}
