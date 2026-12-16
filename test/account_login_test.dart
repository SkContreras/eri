import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/profiles/account.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';

class _Storage extends Fake implements FlutterSecureStorage {
  String? saved;
  bool locked = false;
  bool failOnWrite = false;
  bool dropWrite = false;
  int writes = 0;

  @override
  dynamic noSuchMethod(Invocation call) {
    if (locked || (failOnWrite && call.memberName == #write)) {
      throw PlatformException(
        code: 'Libsecret error',
        message: 'private diagnostic',
      );
    }
    switch (call.memberName) {
      case #containsKey:
        return Future.value(saved != null);
      case #read:
        return Future<String?>.value(saved);
      case #write:
        writes++;
        if (!dropWrite) saved = call.namedArguments[#value] as String;
        return Future<void>.value();
      case #delete:
        saved = null;
        return Future<void>.value();
      default:
        return super.noSuchMethod(call);
    }
  }
}

const _code = 'test_login_callback_1234';
Matcher _fails(String reason) =>
    throwsA(isA<SyncFailure>().having((e) => e.reason, 'reason', reason));

class _LocalHttp extends HttpOverrides {}

// Exercise the actual loopback handler on a private, ephemeral port. Never
// open a browser, listen on Eri's real OAuth port or use real credentials.
class _LoginFixture {
  final storage = _Storage();
  final phases = <bool>[];
  int requests = 0, opened = 0, exchanges = 0;
  int? port;
  bool deny = false, rejectExchange = false, occupied = false;
  late Uri authorization;
  late Future<String> result;
  late final account = AccountLogin(
    'fixture',
    storage: storage,
    request: _api,
    openBrowser: (uri) async {
      opened++;
      authorization = uri;
      result = _browser();
      return true;
    },
  );

  Future<void> login([String provider = 'google']) {
    final zone = Zone.current;
    return IOOverrides.runZoned(
      () => account.login(provider, waitingForBrowser: phases.add),
      serverSocketBind:
          (
            address,
            requested, {
            backlog = 0,
            v6Only = false,
            shared = false,
          }) async {
            expect(address, InternetAddress.loopbackIPv4);
            expect(requested, Uri.parse(AccountLogin.redirect).port);
            if (occupied) throw const SocketException('busy');
            final socket = await zone.run(() => ServerSocket.bind(address, 0));
            port = socket.port;
            return socket;
          },
    ).timeout(const Duration(seconds: 10));
  }

  Future<Json> _api(
    String path,
    Json? data, {
    String? bearer,
    Map<String, String>? query,
  }) async {
    requests++;
    if (path == 'auth/v1/settings') {
      return {
        'external': {'google': true, 'discord': true},
      };
    }
    exchanges++;
    expect(path, 'auth/v1/token');
    expect(query, {'grant_type': 'pkce'});
    expect(data!['auth_code'], _code);
    expect(
      authorization,
      AccountLogin.authorize(
        authorization.queryParameters['provider']!,
        data['code_verifier'] as String,
      ),
    );
    if (rejectExchange) throw const SyncFailure('login');
    return {
      'user': {'id': 'example-id'},
      'expires_in': 3600,
      'access_token': 'sample-bearer',
      'refresh_token': 'sample-refresh',
    };
  }

  Future<String> _browser() async {
    final http = _LocalHttp().createHttpClient(null)
      ..findProxy = (_) => 'DIRECT';
    try {
      final target = Uri.parse(AccountLogin.redirect).replace(port: port);
      final first = await http.getUrl(
        target.replace(
          queryParameters: deny ? {'error': 'denied'} : {'code': _code},
        ),
      );
      first.followRedirects = false;
      final callback = await first.close();
      await callback.drain<void>();
      expect(callback.statusCode, HttpStatus.seeOther);
      expect(callback.headers.value('referrer-policy'), 'no-referrer');
      final location = callback.headers.value(HttpHeaders.locationHeader);
      expect(location, '/eri/result');
      final receipt = await http.getUrl(target.resolve(location!));
      final response = await receipt.close();
      expect(response.headers.value('cache-control'), 'no-store');
      final html = await utf8.decodeStream(response);
      expect(html, isNot(contains(_code)));
      expect(html, isNot(contains('sample-bearer')));
      expect(html, isNot(contains('sample-refresh')));
      return html;
    } finally {
      http.close(force: true);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'an unavailable desktop keyring stops sign-in before network or browser',
    () async {
      final f = _LoginFixture();
      f.storage.locked = true;
      await expectLater(f.login(), _fails('secure_storage'));
      await expectLater(f.account.restore(), _fails('secure_storage'));
      expect(f.requests, 0);
      expect(f.opened, 0);
      expect(f.account.id, isNull);
      expect(contactProblem('secure_storage', true), contains('llavero'));
      expect(contactProblem('secure_storage', false), contains('keyring'));
      expect(
        contactProblem('secure_storage', true),
        isNot(contains('private diagnostic')),
      );
    },
  );

  for (final provider in AccountLogin.providers) {
    test(
      '$provider confirms the browser handoff only after secure persistence',
      () async {
        final f = _LoginFixture();
        await f.login(provider);
        expect(await f.result, contains('Sesión iniciada'));
        expect(f.phases, [true, false]);
        expect(f.exchanges, 1);
        expect(f.storage.writes, 1);
        expect(f.account.provider, provider);
        final next = AccountLogin('fixture', storage: f.storage);
        await next.restore();
        expect(next.provider, provider);
        expect(next.id, 'example-id');
        expect(await next.access(), 'sample-bearer');
      },
    );
  }

  test(
    'a failed write never displays success and a retry can sign in',
    () async {
      final f = _LoginFixture();
      f.storage.failOnWrite = true;
      await expectLater(f.login(), _fails('secure_storage'));
      expect(await f.result, contains('No se pudo iniciar sesión'));
      expect(f.account.id, isNull);
      expect(f.storage.saved, isNull);
      f.storage.failOnWrite = false;
      f.storage.dropWrite = true;
      await expectLater(f.login(), _fails('secure_storage'));
      expect(await f.result, contains('No se pudo iniciar sesión'));
      expect(f.account.id, isNull);
      f.storage.dropWrite = false;
      await f.login();
      expect(await f.result, contains('Sesión iniciada'));
      expect(f.storage.writes, 2);
    },
  );

  test(
    'an occupied callback port reports the conflict without opening a browser',
    () async {
      final f = _LoginFixture()..occupied = true;
      await expectLater(f.login(), _fails('login_listener'));
      expect(f.opened, 0);
    },
  );

  test(
    'cancelled consent and rejected codes do not create a session',
    () async {
      final f = _LoginFixture()..deny = true;
      await expectLater(f.login(), _fails('cancelled'));
      expect(await f.result, contains('Acceso cancelado'));
      expect(f.exchanges, 0);
      f.deny = false;
      f.rejectExchange = true;
      await expectLater(f.login(), _fails('login'));
      expect(await f.result, contains('No se pudo iniciar sesión'));
      expect(f.storage.writes, 0);
      expect(
        AccountLogin.callback(
          Uri.parse('${AccountLogin.redirect}?code=$_code&code=$_code'),
        ),
        isNull,
      );
    },
  );
}
