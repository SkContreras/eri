import 'dart:async';
import 'dart:convert';

import 'package:dart_discord_presence/dart_discord_presence.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/services/unified_episode_catalog.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/discord/discord_playback.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:media_kit/media_kit.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'lobby_fixture.dart';

const options = DiscordOptions(
  applicationId: '123456789012345678',
  enabled: true,
);
const cover =
    'https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/test.jpg';
const first = DiscordEpisode(
  title: 'River',
  season: 2,
  episode: '7',
  cover: cover,
);

PresenceTime time(
  int position, {
  int now = 10000,
  bool playing = true,
  double rate = 1,
}) => PresenceTime(
  playing: playing,
  seconds: position,
  duration: 1200,
  speed: rate,
  now: now,
);

class _Rpc extends Fake implements DiscordRPC {
  final sent = <DiscordPresence>[];
  bool online = false, disposed = false;
  int clears = 0, connections = 0;
  Completer<void>? connecting;
  bool unavailable = false;

  @override
  bool get isConnected => online;
  @override
  Stream<DiscordDisconnectedEvent> get onDisconnected => disconnected.stream;
  final disconnected = StreamController<DiscordDisconnectedEvent>.broadcast();
  final errors = StreamController<DiscordErrorEvent>.broadcast();
  @override
  Stream<DiscordErrorEvent> get onError => errors.stream;
  @override
  Future<void> initialize(String applicationId) async {
    connections++;
    if (unavailable) throw StateError('Discord is closed');
    await connecting?.future;
    online = !disposed;
  }

  @override
  Future<void> setPresence(DiscordPresence presence) async {
    sent.add(presence);
  }

  @override
  Future<void> clearPresence() async {
    clears++;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    online = false;
    await disconnected.close();
    await errors.close();
  }
}

class _Settings extends Fake implements Box<dynamic> {
  final changes = StreamController<BoxEvent>.broadcast(sync: true);
  DiscordOptions current = const DiscordOptions();

  @override
  dynamic get(dynamic key, {dynamic defaultValue}) =>
      key == SettingKey.discordPresence ? current.toMap() : 'es';
  @override
  Stream<BoxEvent> watch({dynamic key}) => changes.stream;
  void change(DiscordOptions value) {
    current = value;
    changes.add(BoxEvent(SettingKey.discordPresence, value.toMap(), false));
  }
}

class _Player extends PlatformPlayer {
  _Player() : super(configuration: const PlayerConfiguration());

  void finish() {
    state = state.copyWith(completed: true);
    completedController.add(true);
  }
}

void main() {
  test('waiting and buffering do not report a user pause', () {
    final loading = PresenceTime(
      playing: false,
      buffering: true,
      seconds: 4,
      duration: 30,
      speed: 1,
      now: 100,
    );
    final waiting = PresenceTime(
      playing: false,
      waiting: true,
      seconds: 4,
      duration: 30,
      speed: 1,
      now: 100,
    );
    expect(
      first.render(options, loading, es: true).state,
      contains('Cargando'),
    );
    expect(
      first.render(options, waiting, es: true).state,
      contains('Esperando'),
    );
    expect(loading.sameDisplay(waiting, details: false), isFalse);
    expect(first.render(options, waiting, es: true).timestamps, isNull);
  });
  final settings = _Settings();
  setUpAll(() => JiruHubStorage.settings = settings);
  tearDownAll(() => settings.changes.close());

  test(
    'missing ID, invalid IDs and new application IDs never opt a user in',
    () {
      final defaults = DiscordOptions.read(null);
      expect(defaults.active, isFalse);
      expect(defaults.applicationId, DiscordOptions.buildId);
      expect(
        defaults.copyWith(enabled: true).active,
        DiscordOptions.validId(DiscordOptions.buildId),
      );
      for (final value in [
        '',
        'abc',
        '1',
        '000000000000000000',
        '99999999999999999999',
      ]) {
        expect(
          DiscordOptions.read({'id': value, 'enabled': true}).active,
          isFalse,
        );
      }
      expect(DiscordOptions.read(options.toMap()).active, isTrue);
      expect(
        options.copyWith(applicationId: '987654321098765432').active,
        isFalse,
      );
      expect(options.downloads, isFalse);
    },
  );

  test(
    'playing, seeking, pause and playback speed have consistent timestamps',
    () {
      final playing = first.render(options, time(300), es: true);
      expect(playing.type, DiscordActivityType.watching);
      expect(playing.details, 'River');
      expect(playing.state, 'T2 · Ep. 7 · Reproduciendo');
      expect(playing.largeAsset?.effectiveKey, cover);
      expect(playing.timestamps?.start, 9700);
      expect(playing.timestamps?.end, 10900);
      final paused = first.render(options, time(300, playing: false), es: true);
      expect(paused.state, 'T2 · Ep. 7 · En pausa · 5:00 / 20:00');
      expect(paused.timestamps, isNull);
      final fast = first.render(options, time(600, rate: 2), es: false);
      expect(fast.timestamps?.end, 10300);
      expect(
        first
            .render(options.copyWith(artwork: false), time(300), es: true)
            .largeAsset,
        isNull,
      );
    },
  );

  test(
    'private mode hides identity and progress and never forwards a private address',
    () {
      final hidden = first.render(
        options.copyWith(details: false),
        time(44),
        es: true,
      );
      expect(hidden.details, 'Viendo un episodio');
      expect(hidden.state, 'Reproduciendo');
      expect(hidden.largeAsset, isNull);
      expect(hidden.timestamps, isNull);
      for (final address in [
        'file:///tmp/cover.png',
        '/home/me/cover.jpg',
        'http://127.0.0.1/cover.jpg',
        'https://s4.anilist.co.other.example/secret.png',
        '$cover?sig=test',
        '$cover#fragment',
        'https://user@s4.anilist.co/file.jpg',
        'https://s4.anilist.co/video.m3u8',
      ]) {
        expect(DiscordEpisode.publicCover(address), isNull, reason: address);
      }
      const invalid = DiscordEpisode(
        title: '/home/me/title.mp4',
        episode: cover,
      );
      expect(
        invalid.render(options, time(40), es: true).state,
        'Reproduciendo',
      );
      final long = DiscordEpisode(
        title: '星' * 90,
        episode: '8',
      ).render(options, time(0), es: true);
      expect(utf8.encode(long.details!).length, lessThanOrEqualTo(120));
    },
  );

  test(
    'verified timelines use canonical time and ordinal, never the physical file number',
    () {
      final binding = EpisodeTimelineBinding(
        package: 'test',
        version: '1',
        detailUrl: '/river',
        key: (releaseId: 4, number: 7),
        canonicalDuration: 1200,
        edition: EpisodeEdition.television,
        segments: const [
          EpisodeSegment(
            group: 0,
            index: 0,
            url: '/first',
            mediaDuration: 700,
            start: 100,
            end: 700,
            canonicalStart: 0,
          ),
          EpisodeSegment(
            group: 0,
            index: 1,
            url: '/second',
            mediaDuration: 900,
            start: 200,
            end: 800,
            canonicalStart: 600,
          ),
        ],
      );
      final item = DiscordEpisode.online(
        title: 'River',
        group: ExtensionEpisodeGroup(title: 'Sub', seasonNumber: 2, urls: []),
        source: ExtensionEpisode(name: 'Episode 99', url: '/second'),
        window: EpisodePlaybackWindow(binding, 1),
      );
      expect(item.season, 2);
      expect(item.episode, '7');
      expect(item.seconds(const Duration(seconds: 250)), 650);
      expect(item.duration(const Duration(seconds: 900)), 1200);
      expect(
        DiscordEpisode.download('River', 'Episodio 5', 'Season 2').season,
        2,
      );
      expect(
        DiscordEpisode.download('River', 'Episodio 5', 'Sub').season,
        isNull,
      );
    },
  );

  test(
    'normal progress does not resend, bursts coalesce, close clears once',
    () async {
      final rpc = _Rpc();
      final sender = DiscordSender(options, first, es: true, create: () => rpc);
      sender.update(time(0));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      for (var i = 1; i <= 600; i++) {
        sender.update(time(i, now: 10000 + i));
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(rpc.sent, hasLength(1));
      for (var i = 1; i <= 20; i++) {
        sender.update(time(600 + i, playing: false));
      }
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(rpc.sent, hasLength(2));
      expect(rpc.sent.last.state, contains('10:20'));
      sender.update(time(950));
      await sender.close();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(rpc.sent, hasLength(2));
      expect(rpc.clears, 1);
      expect(rpc.disposed, isTrue);
      // ignore: avoid_print
      print(
        'ERI_DISCORD normal_samples=600 initial_writes=1 pause_samples=20 total_writes=2 clears=1',
      );
    },
    timeout: const Timeout(Duration(seconds: 25)),
  );

  testWidgets(
    'a disconnected client retries slowly and a late connection cannot publish',
    (tester) async {
      final missing = _Rpc()..unavailable = true;
      final late = _Rpc()..connecting = Completer<void>();
      final clients = [missing, late];
      final sender = DiscordSender(
        options,
        first,
        es: true,
        create: () => clients.removeAt(0),
      );
      sender.update(time(100));
      await tester.pump(const Duration(seconds: 1));
      expect(missing.disposed, isTrue);
      sender.update(time(120));
      await tester.pump(const Duration(seconds: 30));
      expect(late.connections, 0);
      await tester.pump(const Duration(seconds: 15));
      expect(late.connections, 1);
      final closing = sender.close();
      await tester.pump(const Duration(seconds: 1));
      await closing;
      late.connecting!.complete();
      await tester.pump(const Duration(minutes: 2));
      expect(late.sent, isEmpty);
      expect(late.disposed, isTrue);
    },
    timeout: const Timeout(Duration(seconds: 25)),
  );

  test(
    'room changes replace buttons even while playback stays paused',
    () async {
      Future<void> settled(bool Function() ready) async {
        final clock = Stopwatch()..start();
        while (!ready()) {
          if (clock.elapsed.inSeconds >= 9) {
            fail('Timed out waiting for a Discord write');
          }
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      }

      final hub = LobbyHub(), room = onlineFixture(hub);
      await room.hostOnline();
      const episode = DiscordEpisode(
        title: 'Serie',
        episode: '4',
        animeId: 123,
        episodeNumber: 4,
      );
      final rpc = _Rpc();
      final states = <DiscordActivity>[];
      final sender = DiscordSender(
        options,
        episode,
        es: true,
        room: room,
        create: () => rpc,
        notify: states.add,
      );
      final paused = time(10, playing: false);
      final subscription = room.changes.listen((_) => sender.update(paused));
      // The fake records the write when setPresence starts. DiscordSender
      // notifies the UI only after that future has completed.
      Future<void> confirmed(int count) => settled(() =>
          rpc.sent.length >= count &&
          states.where((state) => state.link == DiscordLink.sent).length >= count);
      sender.update(paused);
      await confirmed(1);
      expect(rpc.sent.last.buttons!.first.label, 'Ver anime');
      expect(hub.sockets, isEmpty);
      room.lobby.select(RoomVisibility.request);
      await confirmed(2);
      expect(hub.sockets, hasLength(1));
      expect(rpc.sent.last.buttons!.first.label, 'Solicitar unirse');
      expect(states.last.buttons, ['Solicitar unirse', 'Ver episodio']);
      final old = rpc.sent.last.buttons!.first.url;
      room.lobby.select(RoomVisibility.public);
      await confirmed(3);
      expect(rpc.sent.last.buttons!.first.label, 'Unirse a la sala');
      expect(states.last.buttons, ['Unirse a la sala', 'Ver episodio']);
      expect(rpc.sent.last.buttons!.first.url, isNot(old));
      expect(
        rpc.sent.last.buttons!.first.url,
        isNot(contains(room.invitation!)),
      );
      room.lobby.select(RoomVisibility.hidden);
      expect(hub.sockets, isEmpty);
      await confirmed(4);
      expect(rpc.sent.last.buttons!.first.label, 'Ver anime');
      expect(states.last.buttons, ['Ver anime', 'Ver episodio']);
      room.lobby.select(RoomVisibility.public);
      await settled(() => hub.sockets.isNotEmpty);
      expect(hub.sockets, hasLength(1));
      await sender.close().timeout(const Duration(seconds: 2));
      expect(hub.sockets, isEmpty);
      await subscription.cancel();
      await room.dispose().timeout(const Duration(seconds: 5));
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets('Discord IPC rejection stops retries for this activity', (
    tester,
  ) async {
    final rpc = _Rpc();
    final events = <DiscordActivity>[];
    final sender = DiscordSender(
      options,
      first,
      es: true,
      create: () => rpc,
      notify: events.add,
    );
    sender.update(time(90));
    await tester.pump(const Duration(seconds: 1));
    expect(events.last.title, 'River');
    rpc.errors.add(
      const DiscordErrorEvent(errorCode: 4000, message: 'Bad activity'),
    );
    await tester.pump();
    expect(events.last.link, DiscordLink.rejected);
    expect(events.last.title, isNull);
    sender.update(time(109));
    await tester.pump(const Duration(minutes: 1));
    expect(rpc.connections, 1);
    await sender.close();
  });

  test(
    'player integration observes consent, episode ownership, completion and download opt-in',
    () async {
      Future<void> until(bool Function() ready) async {
        final limit = Stopwatch()..start();
        while (!ready()) {
          if (limit.elapsed > const Duration(seconds: 4)) {
            fail('Playback state did not settle');
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }

      final sessions = <_Rpc>[];
      _Rpc create() {
        final rpc = _Rpc();
        sessions.add(rpc);
        return rpc;
      }

      final player = _Player()
        ..state = const PlayerState(
          playing: true,
          position: Duration(seconds: 83),
          duration: Duration(seconds: 1200),
        );
      final media = Player(platformPlayer: player);
      final session = DiscordPlayback(create: create);
      var reads = 0;
      settings.change(const DiscordOptions());
      session.attach(media, () {
        reads++;
        return first;
      });
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(reads, 0);
      expect(sessions, isEmpty);
      settings.change(options);
      await until(() => sessions.isNotEmpty && sessions.first.sent.isNotEmpty);
      expect(sessions.single.sent.single.details, 'River');
      await until(() => session.activity.value.link == DiscordLink.sent);
      expect(session.activity.value.title, 'River');
      expect(session.activity.value.state, contains('Ep. 7'));
      settings.change(options.copyWith(details: false));
      await until(() => sessions.length == 2 && sessions.last.sent.isNotEmpty);
      expect(sessions.first.clears, 1);
      expect(sessions.last.sent.single.details, 'Viendo un episodio');
      settings.change(options.copyWith(enabled: false));
      await until(() => sessions.last.disposed);
      expect(sessions.last.disposed, isTrue);
      expect(session.activity.value.title, isNull);
      expect(session.activity.value.link, DiscordLink.idle);
      settings.change(options);
      final offline = DiscordPlayback(create: create);
      offline.attach(
        media,
        () => const DiscordEpisode(title: 'Lake', episode: '8'),
        download: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(sessions, hasLength(2));
      settings.change(options.copyWith(downloads: true));
      await until(() => sessions.length == 3 && sessions.last.sent.isNotEmpty);
      expect(sessions.last.sent.single.state, contains('Ep. 8'));
      await session.close();
      expect(sessions.last.disposed, isFalse);
      player.finish();
      await until(() => sessions.last.disposed);
      expect(sessions.last.clears, 1);
      await offline.close();
      await player.dispose();
      expect(settings.changes.hasListener, isFalse);
    },
    skip: !DiscordPlayback.supported,
  );
}
