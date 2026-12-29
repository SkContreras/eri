import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';
import 'package:jiruhub/services/watch_party/desktop_room.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';
import 'package:jiruhub/services/watch_party/room_lobby.dart';
import 'package:jiruhub/views/pages/watch/video/watch_party_dialog.dart';

class _Hosting extends Fake implements PartySession {
  @override
  final lobby = RoomLobby(invitation: () => null, changed: () {});
  @override
  bool get sharingPlayback => false;
  @override
  bool get active => true;
  @override
  bool get holding => false;
  @override
  bool get navigates => false;
  @override
  List<PartyBadge?> get badges => const [];
  _Hosting({
    this.online = false,
    this.people = 1,
    this.realtimeConnected = false,
  });
  @override
  final bool online;
  @override
  final int people;
  @override
  final bool realtimeConnected;
  @override
  bool get localNetwork => false;
  @override
  bool get recovering => false;
  @override
  bool get following => false;
  @override
  PartyPhase get phase => PartyPhase.hosting;
  @override
  Stream<void> get changes => const Stream<void>.empty();
  @override
  String get invitation => online
      ? PartyInvite.internet(partyDigest('dummy')).code
      : PartyInvite(
          Uri.parse('wss://example.org/party'),
          partyDigest('test-room'),
        ).code;
}

class _Holding extends _Hosting {
  _Holding() : super(online: true, people: 2);

  @override
  bool get holding => true;
  @override
  bool get navigates => true;
  @override
  int get waitingFor => 1;
}

void main() {
  testWidgets(
    'room and nested Discord dialog follow palette and user override',
    (tester) async {
      final controller = Get.put(PaletteController());
      final appearance = Appearance.shared.values;
      final previous = appearance.value;
      addTearDown(() {
        appearance.value = previous;
        Get.reset();
      });
      final blue = SameeriPalette.fromArtwork(
        Colors.lightBlueAccent,
        Colors.cyanAccent,
      );
      controller.palette.value = blue;
      await tester.pumpWidget(
        MaterialApp(
          home: WatchPartyDialog(
            session: _Hosting(online: true, people: 2, realtimeConnected: true),
            es: true,
          ),
        ),
      );
      Color? header() =>
          tester.widget<Icon>(find.byIcon(Icons.groups_rounded)).color;
      Color? live() =>
          tester.widget<Text>(find.text('Tiempo real')).style?.color;
      expect(header(), blue.accent);
      expect(live(), blue.accent);
      final owner = Object();
      final gold = SameeriPalette.fromArtwork(
        Colors.amberAccent,
        Colors.orangeAccent,
      );
      controller.showArtwork(owner, gold);
      await tester.pumpAndSettle();
      expect(header(), gold.accent);
      expect(live(), gold.accent);
      await tester.ensureVisible(find.text('Invitar por Discord'));
      await tester.tap(find.text('Invitar por Discord'));
      await tester.pumpAndSettle();
      Color? discord() => tester
          .widget<Icon>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byIcon(Icons.discord),
            ),
          )
          .color;
      expect(discord(), gold.accent);
      appearance.value = {
        ...previous,
        'palette': 'neutral',
        'accent': '#96FFB0',
      };
      await tester.pumpAndSettle();
      expect(discord(), const Color(0xff96ffb0));
      await tester.tap(find.byTooltip('Cancelar'));
      await tester.pumpAndSettle();
      expect(header(), const Color(0xff96ffb0));
      expect(live(), const Color(0xff96ffb0));
      expect(find.text('2 / 11'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'changing the artwork preserves the join field and recolors focus',
    (tester) async {
      final controller = Get.put(PaletteController());
      addTearDown(() {
        Get.reset();
      });
      final session = PartySession(
        PartyPlayer(
          read: () => null,
          select: (_) => false,
          play: () async {},
          pause: () async {},
          seek: (_) async {},
          rate: (_) async {},
        ),
      );
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WatchPartyDialog(
            session: session,
            es: true,
            startJoining: true,
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'unfinished');
      final next = SameeriPalette.fromArtwork(
        Colors.limeAccent,
        Colors.tealAccent,
      );
      controller.palette.value = next;
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      expect(tester.widget<TextField>(field).controller!.text, 'unfinished');
      final theme = Theme.of(tester.element(field));
      expect(
        theme.inputDecorationTheme.focusedBorder?.borderSide.color,
        next.accent,
      );
      expect(theme.colorScheme.primary, next.accent);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a desktop invitation offers confirmation without displaying or copying a secret',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 650);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final invite = PartyInvite.internet(newPartyKey());
      final session = PartySession(
        PartyPlayer(
          read: () => null,
          select: (_) => false,
          play: () async {},
          pause: () async {},
          seek: (_) async {},
          rate: (_) async {},
        ),
        browse: (_) async {},
      );
      addTearDown(session.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: WatchPartyDialog(
            session: session,
            es: true,
            startJoining: true,
            invitation: invite.code,
          ),
        ),
      );
      expect(find.text('Invitación a una sala privada'), findsOneWidget);
      expect(find.text(invite.endpoint.host), findsOneWidget);
      expect(find.textContaining(invite.room), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Unirme a la sala'), findsOneWidget);
      expect(session.active, isFalse);
      await tester.ensureVisible(find.text('Usar otra invitación'));
      await tester.tap(find.text('Usar otra invitación'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(session.active, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'the room explains compatibility and updates an open source warning',
    (tester) async {
      final issue = DesktopRoom.shared.issue;
      addTearDown(() => issue.value = null);
      await tester.pumpWidget(
        MaterialApp(home: WatchPartyDialog(session: _Holding(), es: true)),
      );
      expect(find.textContaining('Faltan 1'), findsOneWidget);
      expect(find.textContaining('0.1.14'), findsOneWidget);
      issue.value = 'source';
      await tester.pump();
      expect(find.textContaining('extensión activa'), findsOneWidget);
      issue.value = 'episode';
      await tester.pump();
      expect(find.textContaining('misma edición'), findsOneWidget);
      expect(find.textContaining('extensión activa'), findsNothing);
      issue.value = 'unsupported';
      await tester.pump();
      expect(find.textContaining('episodio completo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('private invite, occupancy and fallback on a narrow screen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final host = _Hosting(online: true, people: 11);
    final url = PartyInvite.parse(host.invitation)!.shareable;
    await tester.pumpWidget(
      MaterialApp(home: WatchPartyDialog(session: host, es: true)),
    );
    expect(find.text('11 / 11'), findsOneWidget);
    expect(find.textContaining('Sala llena'), findsOneWidget);
    expect(find.text('Sincronización por HTTPS'), findsOneWidget);
    expect(find.text(url), findsNothing);
    await tester.ensureVisible(find.text('Mostrar código'));
    await tester.tap(find.text('Mostrar código'));
    await tester.pumpAndSettle();
    expect(find.text(url), findsOneWidget);
    await tester.ensureVisible(find.text('Ocultar código'));
    await tester.tap(find.text('Ocultar código'));
    await tester.pumpAndSettle();
    expect(find.text(url), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        home: WatchPartyDialog(
          session: _Hosting(online: true, people: 2, realtimeConnected: true),
          es: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Realtime'), findsOneWidget);
    expect(find.text('2 / 11'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paste accepts only explicit invitations and does not autojoin', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final invitation = PartyInvite.internet(partyDigest('mock'));
    var value = 'unrelated clipboard content';
    int reads = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        reads++;
        return {'text': value};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final session = PartySession(
      PartyPlayer(
        read: () => PartyFrame(partyDigest('episode'), 0, 9000, false, 1),
        select: (_) => false,
        play: () async {},
        pause: () async {},
        seek: (_) async {},
        rate: (_) async {},
      ),
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(home: WatchPartyDialog(session: session, es: true)),
    );
    await tester.tap(find.text('Unirme'));
    await tester.pumpAndSettle();
    expect(reads, 0);
    await tester.tap(find.byTooltip('Pegar invitación'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No encontré'), findsOneWidget);
    expect(find.text(value), findsNothing);
    value = invitation.message;
    await tester.tap(find.byTooltip('Pegar invitación'));
    await tester.pumpAndSettle();
    expect(find.text(invitation.shareable), findsOneWidget);
    expect(find.textContaining('No encontré'), findsNothing);
    expect(reads, 2);
    expect(session.active, isFalse);
  });

  testWidgets(
    'Discord waits for confirmation and keeps the room key out of the URL',
    (tester) async {
      final session = _Hosting();
      final messenger = tester.binding.defaultBinaryMessenger;
      String? copied;
      String? destination;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String;
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: WatchPartyDialog(
            session: session,
            es: true,
            openExternal: (uri) async {
              destination = uri.toString();
              return true;
            },
          ),
        ),
      );
      expect(copied, isNull);
      expect(destination, isNull);
      await tester.ensureVisible(find.text('Invitar por Discord'));
      await tester.tap(find.text('Invitar por Discord'));
      await tester.pumpAndSettle();
      expect(copied, isNull);
      expect(destination, isNull);
      expect(find.textContaining(session.invitation), findsNothing);
      expect(find.textContaining('revisa el mensaje'), findsOneWidget);
      await tester.tap(find.text('Copiar y abrir Discord'));
      await tester.pumpAndSettle();
      expect(PartyInvite.parse(copied!)?.code, session.invitation);
      expect(find.textContaining('Invitación copiada.'), findsOneWidget);
      expect(find.text('Código copiado'), findsNothing);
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
    await tester.ensureVisible(find.text('Crear una sala'));
    await tester.tap(find.text('Crear una sala'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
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
