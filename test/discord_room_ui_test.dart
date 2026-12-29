import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/services/watch_party/room_lobby.dart';
import 'package:jiruhub/views/pages/watch/video/watch_party_dialog.dart';
import 'lobby_fixture.dart';

void main() {
  testWidgets(
    'the host can change modes, approve and decline on a compact screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final hub = LobbyHub(), room = onlineFixture(hub);
      await room.hostOnline();
      room.discordPlayback(Object(), true);
      await tester.pumpWidget(
        MaterialApp(home: WatchPartyDialog(session: room, es: true)),
      );
      await tester.pumpAndSettle();
      expect(hub.sockets, isEmpty);
      expect(find.text('Oculta'), findsOneWidget);
      await tester.ensureVisible(find.text('Con solicitud'));
      await tester.tap(find.text('Con solicitud'));
      await tester.pumpAndSettle();
      final handle = room.lobby.link!;
      expect(handle.mode, RoomVisibility.request);
      final incoming = RoomVisitor(
        handle,
        connect: hub.connect,
      ).enter('Visitante');
      await tester.pumpAndSettle();
      expect(find.text('Visitante'), findsOneWidget);
      expect(find.textContaining(room.invitation!), findsNothing);
      await tester.ensureVisible(find.byTooltip('Aceptar'));
      await tester.tap(find.byTooltip('Aceptar'));
      await tester.pumpAndSettle();
      expect((await incoming).invite, room.invitation);
      expect(find.text('Visitante'), findsNothing);
      final second = RoomVisitor(handle, connect: hub.connect).enter('Otro');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Rechazar'));
      await tester.tap(find.byTooltip('Rechazar'));
      await tester.pumpAndSettle();
      expect((await second).status, Admission.declined);
      await tester.ensureVisible(find.text('Pública'));
      await tester.tap(find.text('Pública'));
      await tester.pumpAndSettle();
      expect(room.lobby.link?.mode, RoomVisibility.public);
      expect(room.lobby.link?.code, isNot(handle.code));
      await tester.ensureVisible(find.text('Oculta'));
      await tester.tap(find.text('Oculta'));
      await tester.pumpAndSettle();
      expect(hub.sockets, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await room.dispose();
    },
  );

  testWidgets('sharing with approval copies only a current lobby link', (
    tester,
  ) async {
    final hub = LobbyHub(), room = onlineFixture(hub);
    await room.hostOnline();
    final publisher = Object();
    room.discordPlayback(publisher, true);
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copied, opened;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: WatchPartyDialog(
          session: room,
          es: true,
          openExternal: (uri) async {
            opened = uri.toString();
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Con solicitud');
    final link = room.lobby.link!;
    expect(find.text('Copiar invitación'), findsNothing);
    expect(find.text('Copiar invitación privada'), findsNothing);
    await tap('Copiar enlace con solicitud');
    expect(copied, link.url);
    expect(copied, isNot(contains(room.invitation!)));
    expect(opened, isNull);
    copied = null;
    await tap('Invitar por Discord');
    // Opening the chooser must not copy a private code or launch Discord.
    expect(copied, isNull);
    expect(opened, isNull);
    expect(find.textContaining(room.invitation!), findsNothing);
    await tap('Copiar y abrir Discord');
    expect(copied, link.url);
    expect(opened, 'https://discord.com/channels/@me');
    await tap('Mostrar invitación privada');
    expect(find.text('Copiar invitación privada'), findsOneWidget);
    await tap('Pública');
    expect(find.text('Copiar invitación privada'), findsNothing);
    expect(find.text('Enlace copiado'), findsNothing);
    await tap('Copiar enlace público');
    expect(copied, room.lobby.link!.url);
    expect(copied, isNot(link.url));
    room.discordPlayback(publisher, false);
    await tester.pumpAndSettle();
    expect(room.lobby.link, isNull);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Copiar enlace público'),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Invitar por Discord'),
          )
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
    await room.dispose();
  });

  for (final mode in [RoomVisibility.request, RoomVisibility.public]) {
    testWidgets(
      'web hand-off waits for user confirmation in ${mode.name} mode',
      (tester) async {
        final hub = LobbyHub(), room = onlineFixture(hub);
        await room.hostOnline();
        room.discordPlayback(Object(), true);
        room.lobby.select(mode);
        await tester.pump();
        final link = room.lobby.link!;
        String? outcome;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  outcome = await requestRoomAccess(
                    context,
                    link,
                    es: true,
                    connect: hub.connect,
                  );
                },
                child: const Text('Abrir en Eri'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir en Eri'));
        await tester.pumpAndSettle();
        expect(hub.sockets, hasLength(1));
        expect(hub.wire, isEmpty);
        expect(find.textContaining(link.code), findsNothing);
        if (link.approval) {
          await tester.tap(find.text('Solicitar unirse'));
          await tester.pump();
          expect(hub.wire, isEmpty);
          await tester.enterText(find.byType(TextField), 'Visitante');
          await tester.tap(find.text('Solicitar unirse'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 120));
          expect(find.textContaining('Solicitud recibida'), findsOneWidget);
          room.lobby.respond(room.lobby.pending.single, allow: true);
        } else {
          expect(find.byType(TextField), findsNothing);
          await tester.tap(find.text('Unirme a la sala'));
        }
        await tester.pumpAndSettle();
        expect(outcome, room.invitation);
        expect(tester.takeException(), isNull);
        await room.dispose();
      },
    );
  }
}
