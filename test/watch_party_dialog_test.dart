import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/views/pages/watch/video/watch_party_dialog.dart';

void main() {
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
      PartyInvite(uri, partyDigest('b')).code,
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
