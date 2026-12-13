import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/views/pages/watch/video/watch_party_dialog.dart';

class _Hosting extends Fake implements PartySession {
  @override
  bool get active => true;
  @override
  int get people => 1;
  @override
  bool get following => false;
  @override
  PartyPhase get phase => PartyPhase.hosting;
  @override
  Stream<void> get changes => const Stream<void>.empty();
  @override
  String get invitation => PartyInvite(
    Uri.parse('wss://example.org/party'),
    partyDigest('test-room'),
  ).code;
}

void main() {
  testWidgets(
    'Discord opens a clean inbox and the code stays in the clipboard',
    (tester) async {
      final session = _Hosting();
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? copied;
      String? destination;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(launcher, (call) async {
        destination =
            (call.arguments as Map<Object?, Object?>)['url'] as String;
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(launcher, null);
      });
      await tester.pumpWidget(
        MaterialApp(home: WatchPartyDialog(session: session, es: true)),
      );
      expect(copied, isNull);
      expect(destination, isNull);
      await tester.ensureVisible(find.text('Invitar por Discord'));
      await tester.tap(find.text('Invitar por Discord'));
      await tester.pumpAndSettle();
      expect(PartyInvite.parse(copied!)?.code, session.invitation);
      expect(destination, 'https://discord.com/channels/@me');
      expect(destination, isNot(contains(session.invitation)));
    },
  );
  testWidgets('watch party validates codes and endpoints in a small player', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 340);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bool loaded = false;
    final session = PartySession(
      PartyPlayer(
        read: () =>
            loaded ? PartyFrame(partyDigest('a'), 0, 9000, false, 1) : null,
        select: (_) => false,
        play: () async {},
        pause: () async {},
        seek: (_) async {},
        rate: (_) async {},
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: WatchPartyDialog(session: session, es: true)),
    );
    await tester.tap(find.text('Crear sala'));
    await tester.pumpAndSettle();
    expect(find.textContaining('espera a que cargue'), findsOneWidget);
    loaded = true;
    Future<void> choose(String name, String text) async {
      await tester.ensureVisible(find.text(name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
    }

    await choose('Unirme', 'ERI1.invalid');
    await tester.tap(find.text('Unirme a la sala'));
    await tester.pumpAndSettle();
    expect(find.textContaining('código completo'), findsOneWidget);
    final uri = Uri.parse('wss://example.org/party');
    await tester.enterText(
      find.byType(TextField),
      PartyInvite(uri, partyDigest('b')).message,
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Destino · wss://example.org/party'),
      findsOneWidget,
    );
    tester.view.physicalSize = const Size(320, 600);
    await tester.pumpAndSettle();
    await choose('Servidor WSS', 'http://example.org/party');
    await tester.tap(find.text('Crear sala'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Usa una dirección wss'), findsOneWidget);
    expect(session.active, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await session.dispose();
  });
}
