import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/profile_sync.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/profiles/account.dart';
import 'package:jiruhub/services/profiles/devices.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'watch_party_test.dart' as fixture;

class _SwitchingSync extends ProfileSync {
  @override
  String? vaultId = 'a';
  final requests = <Completer<Json>>[];
  @override
  Future<Json> social(String action, [Json args = const {}]) {
    final response = Completer<Json>();
    requests.add(response);
    return response.future;
  }

  void select(String id) {
    vaultId = id;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'An in-flight list cannot replace the new identity or restart a removed card',
    () async {
      final dir = await Directory.systemTemp.createTemp('eri-social-');
      Hive.init(dir.path);
      final prefs = JiruHubStorage.settings = await Hive.openBox<dynamic>(
        'settings',
      );
      final sync = _SwitchingSync();
      final community = Community(sync: sync);
      addTearDown(() async {
        community.stop();
        community.dispose();
        sync.dispose();
        await Hive.close();
        await dir.delete(recursive: true);
      });
      await prefs.put('eri-contacts-v1-b', true);
      await community.start();
      community.didChangeAppLifecycleState(AppLifecycleState.resumed);
      Json sample(String name) => {
        'name': name,
        'code': 'FA1234567890',
        'contacts': <Json>[
          {'kind': 'friend', 'name': name, 'code': 'F10000000001', 'unread': 2},
        ],
      };
      final first = community.refresh();
      sync.requests.single.complete(sample('first'));
      expect(await first, isTrue);
      expect(community.friends.single['name'], 'first');
      final stale = community.refresh();
      sync.busy = true;
      sync.select('b');
      expect(community.contacts, isEmpty);
      expect(community.linked, isFalse);
      sync.requests[1].complete(sample('stale'));
      await stale;
      expect(sync.requests, hasLength(3));
      expect(community.contacts, isEmpty);
      sync.requests[2].complete(sample('second'));
      await Future<void>.delayed(Duration.zero);
      expect(community.friends.single['name'], 'second');
      // A second chat view must not race the first view's read receipt.
      final olderList = community.refresh();
      final readFirst = community.acknowledge('F10000000001', [1]);
      final readSecond = community.acknowledge('F10000000001', [2]);
      await Future<void>.delayed(Duration.zero);
      expect(sync.requests, hasLength(5));
      sync.requests[4].complete({'unread': 1});
      await readFirst;
      await Future<void>.delayed(Duration.zero);
      expect(sync.requests, hasLength(6));
      sync.requests[5].complete({'unread': 0});
      await readSecond;
      expect(community.unread, 0);
      sync.requests[3].complete(sample('old snapshot'));
      await olderList;
      expect(community.unread, 0);

      final removed = community.refresh();
      sync.requests.last.completeError(const SyncFailure('inactive'));
      expect(await removed, isFalse);
      expect(community.linked, isFalse);
      expect(prefs.containsKey('eri-contacts-v1-b'), isFalse);
      expect(prefs.get('eri-contacts-v1-a'), isTrue);
      community.didChangeAppLifecycleState(AppLifecycleState.paused);
      community.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(sync.requests, hasLength(7));
    },
  );
  test(
    'Only an explicitly selected nickname reaches the party roster',
    () async {
      final (host, guest) = await fixture.pair();
      expect(host.session.badges, equals([null, null]));
      await guest.session.leave();
      guest.session.badge = const PartyBadge('Luna', 2);
      await guest.session.join(host.session.invitation!);
      await fixture.until(
        () =>
            guest.session.phase == PartyPhase.synced &&
            host.session.badges.any((b) => b?.name == 'Luna'),
      );
      expect(guest.session.badges.last?.color, 2);
      expect(host.session.badges.first, isNull);
      await guest.session.leave();
      await fixture.until(() => host.session.badges.length == 1);
      expect(guest.session.badge, isNull);
      expect(guest.session.badges, isEmpty);
      expect(PartyBadge.parse(['Bad\nname', 3]), isNull);
      expect(PartyBadge.parse(['A', 6]), isNull);
    },
  );
  test(
    'Private pairing transports a one-use ticket separately from the encryption seed',
    () async {
      final key = await ProfileKey.parse(ProfileKey.generate());
      final sent = <Json>[];
      Future<Json> record(Json arg) async {
        sent.add(arg);
        return {'status': 'ok'};
      }

      final original = ManagedVault(ManagedVault.random(), call: record);
      final second = ManagedVault(ManagedVault.random(), call: record);
      final raw = await original.pair(key);
      final invite = await ManagedVault.parse(raw);
      await second.enroll(invite.key, invite.ticket);
      expect(invite.key.id, key.id);
      expect(sent.first['ticket'], sent.last['ticket']);
      expect(sent.first['device'], isNot(sent.last['device']));
      expect(sent.toString(), isNot(contains(key.code.substring(7))));
      expect(raw, isNot(contains(original.proof)));
      await expectLater(
        ManagedVault.parse(key.code),
        throwsA(isA<SyncFailure>()),
      );
    },
  );
  test(
    'OAuth restricts providers and sends a PKCE challenge to the project',
    () {
      final secret = ManagedVault.random();
      for (final provider in AccountLogin.providers) {
        final auth = AccountLogin.authorize(provider, secret);
        expect(auth.scheme, 'https');
        expect(auth.queryParameters['redirect_to'], AccountLogin.redirect);
        expect(auth.queryParameters['provider'], provider);
        expect(auth.queryParameters['code_challenge'], hasLength(43));
        expect(auth.toString(), isNot(contains(secret)));
      }
      expect(
        () => AccountLogin.authorize('test', secret),
        throwsA(isA<SyncFailure>()),
      );
      expect(
        AccountLogin.callback(
          Uri.parse('${AccountLogin.redirect}?code=0123456789abcdef'),
        ),
        '0123456789abcdef',
      );
      expect(
        AccountLogin.callback(
          Uri.parse('${AccountLogin.redirect}?error=denied'),
        ),
        isNull,
      );
      expect(
        AccountLogin.callback(
          Uri.parse('http://127.0.0.1:49327/not_auth?code=0123456789abcdef'),
        ),
        isNull,
      );
    },
  );
  testWidgets(
    'New local profiles expose sign-in options without publishing status or sending invitations',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: CommunitySettings(es: true)),
          ),
        ),
      );
      expect(find.text('Entrar con Google'), findsOneWidget);
      expect(find.text('Entrar con Discord'), findsOneWidget);
      expect(find.text('Añadir amigo'), findsNothing);
      expect(find.byType(Switch), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
