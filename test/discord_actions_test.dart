import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/watch_party/cloud_config.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';

void main() {
  const options = DiscordOptions(enabled: true);
  final time = PresenceTime(
    playing: true,
    seconds: 30,
    duration: 600,
    speed: 1,
    now: 10000,
  );
  DiscordEpisode entry({
    String title = 'Serie de prueba',
    String episode = 'Ep. 3',
    int? id = 123,
    int? season,
    ({int releaseId, int number})? key,
  }) => DiscordEpisode.online(
    title: title,
    animeId: id,
    key: key,
    group: ExtensionEpisodeGroup(title: 'Sub', urls: [], seasonNumber: season),
    source: ExtensionEpisode(
      name: episode,
      url: 'https://source.invalid/watch?auth=personal',
    ),
  );
  RoomActivity room(RoomVisibility mode, [int n = 2]) =>
      (link: RoomLink.forHost(mode, List.filled(32, 9)), people: n);

  test(
    'buttons lead to known links and use canonical episode IDs instead of display numbering',
    () {
      final data = entry(
        key: (releaseId: 456, number: 7),
      ).render(options, time, es: true);
      expect(data.buttons!.map((b) => b.label), ['Ver anime', 'Ver episodio']);
      final links = data.buttons!
          .map((button) => EriLink.parse(button.url)!)
          .toList();
      expect(links.map((l) => l.animeId), [456, 456]);
      expect(links.map((l) => l.episode), [null, 7]);
      expect(links.first.value, 'Serie de prueba');
      for (final button in data.buttons!) {
        expect(button.url, startsWith('$partySite/anime/'));
        expect(button.url, isNot(contains('source.invalid')));
        expect(button.url, isNot(contains('personal')));
        expect(button.url.length, lessThanOrEqualTo(512));
      }
    },
  );
  test(
    'solo, public, approval and full states stay within the Discord button limit',
    () {
      for (final mode in [RoomVisibility.public, RoomVisibility.request]) {
        final access = room(mode);
        final presence = entry().render(options, time, es: true, room: access);
        expect(presence.buttons!.map((b) => b.label), [
          mode == RoomVisibility.request
              ? 'Solicitar unirse'
              : 'Unirse a la sala',
          'Ver episodio',
        ]);
        expect(presence.state, contains('Sala 2/11'));
        expect(presence.secrets, isNull);
        final url = presence.buttons!.first.url;
        expect(url, access.link.url);
        expect(PartyInvite.parse(url), isNull);
        expect(EriLink.parse(url)!.value, access.link.code);
        expect(
          EriLink.parse('sameeri://sala/${access.link.code}')!.kind,
          EriDestination.room,
        );
        expect(EriLink.parseChat(access.link.code)?.value, access.link.code);
        expect(EriLink.parse('$url?other=true'), isNull);
        expect(
          EriLink.parse('https://external.invalid/sala#${access.link.code}'),
          isNull,
        );
        expect(EriLink.parse('sameeri://sala/ERID1.P.${'A' * 43}'), isNull);
        expect(
          entry()
              .render(options, time, es: true, room: room(mode, 11))
              .buttons!
              .first
              .label,
          'Ver anime',
        );
      }
    },
  );
  test('no made-up episodes for specials, gaps, prologues or missing IDs', () {
    for (final item in [
      entry(episode: 'Especial 3'),
      entry(episode: '0'),
      entry(episode: '3.5'),
      entry(episode: '4-5'),
      entry(episode: '3', season: 0),
      entry(key: (releaseId: 22, number: -4500)),
    ]) {
      final data = item.render(options, time, es: true);
      expect(data.buttons!.map((b) => b.label), ['Ver anime', 'Instalar Eri']);
      expect(data.buttons!.last.url, '$partySite/instalar');
    }
    final unknown = entry(
      id: null,
      title: 'Sueño & mar',
    ).render(options, time, es: true);
    expect(unknown.buttons!.first.label, 'Buscar anime');
    expect(Uri.parse(unknown.buttons!.first.url).queryParameters, {
      'q': 'Sueño & mar',
    });
    expect(unknown.buttons!.last.label, 'Instalar Eri');
  });
  test(
    'privacy flags, local paths and private codes disable all interactive data',
    () {
      for (final setting in [
        options.copyWith(details: false),
        options.copyWith(links: false),
        options.copyWith(enabled: false),
      ]) {
        final data = entry().render(
          setting,
          time,
          es: true,
          room: room(RoomVisibility.public),
        );
        expect(data.buttons, isNull);
        expect(data.state, isNot(contains('Sala')));
        expect(data.secrets, isNull);
        expect(DiscordOptions.read(setting.toMap()).links, setting.links);
      }
      for (final item in [
        entry(title: 'https://site.invalid/q'),
        entry(title: '/var/films/one.mp4'),
        entry(title: 'ERI2.${newPartyKey()}'),
        entry(title: 'abc\u202etest'),
        DiscordEpisode.download('Serie', '4', 'Sub'),
      ]) {
        expect(
          item
              .render(
                options,
                time,
                es: true,
                room: room(RoomVisibility.public),
              )
              .buttons,
          isNull,
        );
      }
      final long = entry(title: '春🌙' * 99).render(options, time, es: false);
      expect(utf8.encode(long.details!).length, lessThanOrEqualTo(120));
      expect(long.buttons!, hasLength(2));
      expect(
        long.buttons!.every(
          (b) => b.url.length <= 512 && EriLink.parse(b.url) != null,
        ),
        isTrue,
      );
    },
  );
}
