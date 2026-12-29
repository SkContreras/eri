import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/services/watch_party/guild_directory.dart';
import 'package:jiruhub/services/watch_party/lobby_socket.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/community/link_discord_guild.dart';

import 'lobby_fixture.dart';

final token = 'ERIG1.3721.1800000000.${'a' * 43}.${'b' * 43}';
final secret = List.filled(32, 9);
String encode(List<int> value) => base64Url.encode(value).replaceAll('=', '');
final ticket = GuildTicket.parse(token)!;
GuildBinding binding([String name = 'Casa']) =>
    ticket.accept({'suffix': '3721', 'key': encode(secret)}, name);
Map<String, String> query(int i) {
  final id = encode(List.filled(16, i));
  return {
    'id': id,
    'proof': encode(
      Hmac(sha256, secret).convert(ascii.encode('query:$id')).bytes,
    ),
  };
}

class _Indexed extends LobbyEndpoint implements DirectorySocket {
  _Indexed(super.hub, super.topic, super.receive, super.lost);
  GuildDirectory? index;
  @override
  void listenForRooms(GuildDirectory directory) {
    index = directory;
    directory.changed(GuildStatus.listed);
  }
}

class _Hub extends LobbyHub {
  @override
  Future<LobbySocket> connect(
    RoomLink link,
    LobbyReceiver receive,
    void Function() lost,
  ) async {
    final endpoint = _Indexed(this, link.code, receive, lost);
    sockets.add(endpoint);
    return endpoint;
  }
}

Future<void> _indexed(_Hub hub) async {
  final clock = Stopwatch()..start();
  while (hub.sockets.isEmpty ||
      (hub.sockets.single as _Indexed).index == null) {
    if (clock.elapsed.inSeconds > 3) fail('Directory not ready');
    await Future<void>.delayed(const Duration(milliseconds: 8));
  }
}

void main() {
  test(
    'Only a desktop guild route opens pairing. Browser launch flags never enter titles or native URLs',
    () {
      final app = 'sameeri://discord/$token';
      expect(EriLink.parse(app)!.kind, EriDestination.discordGuild);
      expect(EriLink.parseChat(app), isNull);
      expect(EriLink.parseChat('$partySite/sala#$token'), isNull);
      for (final bad in [
        '$app?x=2',
        '$app#frag',
        app.substring(1),
        'sameeri://sala/$token',
        'sameeri://discord/ERI2.${'x' * 32}',
        app.replaceFirst('3721', '372a'),
      ]) {
        expect(EriLink.parse(bad), isNull);
      }
      const link = '$partySite/anime/1234/4?q=Hola%20mundo&abrir=1';
      expect(EriLink.parse(link)!.value, 'Hola mundo');
      expect(EriLink.parse(link)!.episode, 4);
      expect(EriLink.parse('$link&abrir=1'), isNull);
      expect(EriLink.parse('sameeri://anime/3?q=X&abrir=1'), isNull);
      expect(EriLink.parse('$partySite/post/4?abrir=1'), isNull);
    },
  );

  test(
    'Credentials are profile-scoped and require matching suffix, key and label',
    () {
      final record = binding();
      expect(record.label, 'Casa · •3721');
      expect(record.credential, isNot(contains(token)));
      expect(GuildBinding.read(record.credential)!.topic, record.topic);
      expect(record.topic, isNot(contains(encode(secret))));
      for (final value in [
        '',
        '{}',
        'bad',
        '["3721","invalid",""]',
        '["3721","${encode(secret)}",null]',
      ]) {
        expect(GuildBinding.read(value), isNull);
      }
      expect(
        () => ticket.accept({'suffix': '3722', 'key': encode(secret)}, ''),
        throwsFormatException,
      );
      expect(() => binding('https://example.com'), throwsFormatException);
      expect(() => binding('a' * 41), throwsFormatException);
    },
  );

  test(
    'Active rooms answer a signed query once, without exposing the bearer code. Hidden and full are silent',
    () async {
      final hub = _Hub();
      final room = onlineFixture(hub);
      addTearDown(room.dispose);
      await room.hostOnline();
      final owner = Object(), guild = binding();
      room.discordPlayback(
        owner,
        true,
        guild: guild,
        title: 'Noche de anime',
        episode: 6,
      );
      expect(room.lobby.mode, RoomVisibility.hidden);
      expect(hub.sockets, isEmpty);
      room.lobby.select(RoomVisibility.request);
      await _indexed(hub);
      GuildDirectory directory() => (hub.sockets.single as _Indexed).index!;
      final first = directory();
      expect(room.lobby.directoryStatus, GuildStatus.listed);
      expect(first.answer({'id': query(1)['id'], 'proof': 'a' * 43}), isNull);
      final packet = first.answer(query(1))!;
      expect(first.answer(query(1)), isNull);
      final raw = utf8.decode(
        base64Url.decode(base64Url.normalize(packet['entry']!)),
      );
      expect(raw, isNot(contains(room.invitation!)));
      expect(raw, isNot(contains(encode(secret))));
      expect(jsonDecode(raw), [
        room.discordActivity!.link.code,
        'Noche de anime',
        6,
        room.people,
      ]);
      final gated = room.discordActivity!.link.code;
      room.lobby.select(RoomVisibility.public);
      expect(first.answer(query(2)), isNull);
      await _indexed(hub);
      expect(room.discordActivity!.link.code, isNot(gated));
      expect(directory().current()!.link.approval, false);
      final second = directory();
      room.discordPlayback(Object(), false);
      expect(second.answer(query(3)), isNotNull);
      room.discordPlayback(owner, false);
      expect(second.answer(query(4)), isNull);
      expect(room.lobby.directoryStatus, GuildStatus.offline);
      expect(hub.sockets, isEmpty);
      room.discordPlayback(owner, true, guild: guild, title: 'Noche de anime');
      await _indexed(hub);
      final last = directory();
      room.lobby.select(RoomVisibility.hidden);
      expect(last.answer(query(5)), isNull);
      expect(hub.sockets, isEmpty);
      for (final entry in [
        (title: 'Noche', people: 11),
        (title: 'https://example.org', people: 1),
        (title: 'ERI2.test', people: 2),
        (title: '', people: 1),
        (title: token, people: 1),
      ]) {
        final blocked = GuildDirectory(
          guild,
          () => (
            link: RoomLink.forHost(RoomVisibility.public, secret),
            title: entry.title,
            episode: 1,
            people: entry.people,
          ),
          (_) {},
        );
        expect(blocked.answer(query(6)), isNull);
      }
    },
  );

  for (final expired in [true, false]) {
    testWidgets('No network or change before confirmation · expired=$expired', (
      tester,
    ) async {
      final previous = binding('Anterior');
      JiruHubStorage.discordGuild.value = previous;
      addTearDown(() => JiruHubStorage.discordGuild.value = null);
      var exchanges = 0, saves = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LinkDiscordGuild(
              ticket: ticket,
              es: true,
              exchange: (name) async {
                exchanges++;
                if (expired) throw const FormatException();
                return binding(name);
              },
              save: (server) async {
                saves++;
                expect(server.name, 'Prueba');
                JiruHubStorage.discordGuild.value = server;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(exchanges, 0);
      expect(find.textContaining('Anterior'), findsOneWidget);
      expect(find.textContaining(token), findsNothing);
      await tester.enterText(find.byType(TextField), 'Prueba');
      await tester.tap(find.text('Vincular servidor'));
      await tester.pumpAndSettle();
      expect(exchanges, 1);
      expect(saves, expired ? 0 : 1);
      expect(
        JiruHubStorage.discordGuild.value!.name,
        expired ? 'Anterior' : 'Prueba',
      );
      expect(
        find.textContaining(expired ? 'caducó' : 'Servidor vinculado'),
        findsOneWidget,
      );
    });
  }
}
