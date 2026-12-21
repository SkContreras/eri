import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/profiles/account.dart';
import 'package:jiruhub/services/profiles/tv_link.dart';
import 'package:jiruhub/services/profiles/tv_link_channel.dart';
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

  Future<void> login([String provider = 'google']) =>
      withBrowser(() => account.login(provider, waitingForBrowser: phases.add));

  Future<void> withBrowser(Future<void> Function() run) {
    final zone = Zone.current;
    return IOOverrides.runZoned(
      run,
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
    if (path == 'auth/v1/logout') {
      expect(query, {'scope': 'local'});
      return {};
    }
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

/// Keep the browser callback and both account objects real, replacing only
/// Realtime, the provider API, and the device keyring.
class _End implements LinkChannel {
  late _End peer;
  final sent = <Json>[];
  bool closed = false;
  void Function(Json)? receive;
  @override
  Future<void> open(void Function(Json) onMessage, void Function() lost) async {
    receive = onMessage;
  }

  @override
  Future<void> send(Json value) async {
    sent.add(value);
    scheduleMicrotask(() {
      if (!peer.closed) peer.receive?.call(value);
    });
  }

  @override
  void close() => closed = true;
}

class _Pair {
  final browser = _LoginFixture();
  final storage = _Storage();
  final left = _End(), right = _End();
  String? owner = 'example-id';
  int saved = 0;
  late final account = AccountLogin(
    'television',
    storage: storage,
    request: browser._api,
  );
  late final tv = TvLink.tv(account, () => saved++, channel: channel);
  late final TvLink pc;
  LinkChannel channel(String code, bool isTv) {
    expect(code, TvLink.normalize(tv.code));
    return isTv ? left : right;
  }

  Future<void> start(String provider) async {
    left.peer = right;
    right.peer = left;
    addTearDown(tv.dispose);
    await tv.start();
    expect(tv.phase, LinkPhase.code);
    pc = TvLink.pc(
      tv.code.toLowerCase(),
      provider,
      () => owner,
      browser: browser.account,
      channel: channel,
    );
    addTearDown(pc.dispose);
    await pc.start();
    await Future<void>.delayed(Duration.zero);
    expect(tv.phase, LinkPhase.confirm);
    expect(pc.phase, LinkPhase.confirm);
    expect(pc.comparison, tv.comparison);
    await pc.authorize();
    expect(browser.opened, 0);
    tv.allow();
    await Future<void>.delayed(Duration.zero);
    expect(pc.phase, LinkPhase.ready);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final provider in AccountLogin.providers) {
    test('TV approves $provider, redeems once, stores only on TV', () async {
      final pair = _Pair();
      if (provider == 'discord') pair.owner = null;
      await pair.start(provider);
      await pair.browser.withBrowser(pair.pc.authorize);
      expect(await pair.browser.result, contains('TV vinculada'));
      expect(pair.pc.phase, LinkPhase.linked);
      expect(pair.tv.phase, LinkPhase.linked);
      expect(pair.saved, 1);
      expect(pair.account.id, 'example-id');
      expect(pair.account.provider, provider);
      expect(pair.browser.storage.writes, 0);
      expect(pair.storage.writes, 1);
      expect(pair.browser.exchanges, 1);
      final messages = jsonEncode([...pair.left.sent, ...pair.right.sent]);
      for (final secret in [
        'code_verifier',
        'example-id',
        'sample-bearer',
        'sample-refresh',
      ]) {
        expect(messages, isNot(contains(secret)));
      }
      expect(pair.left.closed && pair.right.closed, isTrue);
      final restored = AccountLogin(
        'television',
        storage: pair.storage,
        request: pair.browser._api,
      );
      await restored.restore();
      expect(restored.id, pair.account.id);
      await restored.logout();
      expect(pair.storage.saved, isNull);
    });
  }

  test(
    'Wrong identity is rejected before saving even after TV approval',
    () async {
      final pair = _Pair()..owner = 'another-id';
      await pair.start('google');
      await pair.browser.withBrowser(pair.pc.authorize);
      expect(pair.tv.problem, 'different_account');
      expect(pair.pc.problem, 'different_account');
      expect(pair.storage.saved, isNull);
      expect(pair.browser.storage.saved, isNull);
      expect(await pair.browser.result, isNot(contains('TV vinculada')));
    },
  );

  test('Changing desktop accounts cancels before the browser opens', () async {
    final pair = _Pair();
    await pair.start('google');
    pair.owner = null;
    await pair.pc.authorize();
    expect(pair.browser.opened, 0);
    expect(pair.tv.problem, 'different_account');
    expect(pair.storage.saved, isNull);
  });

  test(
    'TV storage failure never produces a successful browser receipt',
    () async {
      final pair = _Pair();
      await pair.start('google');
      pair.storage.dropWrite = true;
      await pair.browser.withBrowser(pair.pc.authorize);
      expect(pair.tv.problem, 'secure_storage');
      expect(pair.pc.problem, 'secure_storage');
      expect(pair.saved, 0);
      expect(await pair.browser.result, isNot(contains('TV vinculada')));
    },
  );

  test(
    'Both screens stop on cancellation and cannot reuse the attempt',
    () async {
      final pair = _Pair();
      await pair.start('discord');
      pair.tv.cancel();
      await Future<void>.delayed(Duration.zero);
      await pair.pc.authorize();
      expect(pair.pc.problem, 'cancelled');
      expect(pair.browser.opened, 0);
      expect(pair.saved, 0);
    },
  );

  testWidgets('Short codes expire, invalid codes never reach the network', (
    tester,
  ) async {
    final pair = _Pair();
    await pair.tv.start();
    expect(pair.tv.phase, LinkPhase.code);
    await tester.pump(TvLink.duration);
    expect(pair.tv.problem, 'expired');
    expect(pair.left.closed, isTrue);
    final pc = TvLink.pc(
      'not-a-code',
      'google',
      () => null,
      channel: pair.channel,
    );
    await pc.start();
    expect(pc.problem, 'invalid');
    expect(pair.right.receive, isNull);
    pc.dispose();
    pair.tv.dispose();
  });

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
