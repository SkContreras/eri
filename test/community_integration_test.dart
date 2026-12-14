import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/profiles/account.dart';
import 'package:jiruhub/services/profiles/devices.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/views/pages/settings/community_settings.dart';
import 'watch_party_test.dart' as fixture;

void main() {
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
