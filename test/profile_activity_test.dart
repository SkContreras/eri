import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/anime_theme.dart';
import 'package:jiruhub/services/community/links.dart';
import 'package:jiruhub/services/discord/discord_episode.dart';
import 'package:jiruhub/services/media/episode_activity.dart';
import 'package:jiruhub/services/profiles/profile_activity.dart';
import 'package:jiruhub/views/community/profile_now_playing.dart';
import 'package:jiruhub/views/community/social_panel.dart';
import 'package:media_kit/media_kit.dart';
import '../tools/community/preview_profile.dart';

const _song = AnimeTheme(
  id: '57',
  aniListId: 3,
  slug: 'OP2',
  title: 'Aurora',
  artists: ['Mika', 'Hana'],
  artworkUrl: 'file:///private',
  audioUrl: 'https://a.animethemes.moe/Example-OP1.ogg',
);
final _show = ActivityItem.anime('Río', id: 150, episode: '7', season: 2)!;
const _a = 'AAAAAAAAAAAA', _b = 'BBBBBBBBBBBB';

class _Channel {
  final feed = PlaybackFeed();
  final events = <String>[];
  final arguments = <ActivityJson>[];
  final settings = <String, ActivityJson>{};
  Completer<ActivityJson>? waiting;
  bool error = false, failToSave = false, superseded = false;
  ActivityItem? remote = ActivityItem.song(_song);
  int ttl = 60;
  late final ProfileActivity status = ProfileActivity(
    feed: feed,
    readSettings: (owner) => settings[owner],
    saveSettings: (owner, data) async {
      if (failToSave) throw StateError('full');
      settings[owner] = data;
    },
    request: (op, args) async {
      events.add(op);
      arguments.add(args);
      if (error) throw StateError('offline');
      if (waiting != null) return waiting!.future;
      return {
        'status': 'ok',
        'active': !superseded,
        'superseded': superseded,
        if (op == 'activity_read') ...{'item': remote?.toJson(), 'ttl': ttl},
      };
    },
  );
  void dispose() {
    status.dispose();
    feed.dispose();
  }
}

class _Preview extends PreviewCommunity {
  _Preview(this.channel);
  final _Channel channel;
  @override
  ProfileActivity get activity => channel.status;
}

class _Player extends PlatformPlayer {
  _Player() : super(configuration: const PlayerConfiguration());
  void setPlaying(bool playing) {
    state = state.copyWith(playing: playing);
    playingController.add(playing);
  }

  void buffer(bool buffering) {
    state = state.copyWith(buffering: buffering);
    bufferingController.add(buffering);
  }

  void finish() {
    state = state.copyWith(completed: true);
    completedController.add(true);
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(target), alignment: .45);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'only display metadata survives, untrusted captions and private tracks never reach a profile',
    () {
      final music = ActivityItem.song(_song)!;
      expect(music.toJson(), {
        'kind': 'music',
        'title': 'Aurora',
        'artist': 'Mika, Hana',
        'id': 57,
      });
      expect(music.link?.musicId, 57);
      expect(_show.link?.animeId, 150);
      expect(_show.link?.episode, isNull);
      expect(ActivityItem.parse(_show.toJson())!.toJson(), _show.toJson());
      for (final value in [
        'file:///tmp/secret',
        'C:\\Folder\\private',
        '/home/a',
        '\u202eprivate',
        'https://example.org',
      ]) {
        expect(ActivityItem.anime(value), isNull);
      }
      for (final track in const [
        AnimeTheme(id: '7', aniListId: 1, slug: 'OP', title: 'A', nsfw: true),
        AnimeTheme(
          id: '7',
          aniListId: 1,
          slug: 'OP',
          title: 'A',
          spoiler: true,
        ),
      ]) {
        expect(ActivityItem.song(track), isNull);
      }
      expect(
        ActivityItem.anime(
          'X',
          episode: 'file:///path',
          id: -1,
          season: 0,
        )?.toJson(),
        {'kind': 'anime', 'title': 'X'},
      );
      expect(
        ActivityItem.parse({
          'kind': 'music',
          'title': 'Song',
          'id': '5',
          'artist': '/private',
        })?.toJson(),
        {'kind': 'music', 'title': 'Song'},
      );
      expect(ActivityItem.parse({'kind': 'room', 'title': 'Room'}), isNull);
    },
  );

  test('old sources cannot clear a newer player', () {
    final feed = PlaybackFeed();
    final old = Object(), active = Object();
    feed.report(old, _show);
    feed.report(active, ActivityItem.song(_song));
    feed.report(old, null);
    expect(feed.value?.id, 57);
    feed.report(active, null);
    expect(feed.value, isNull);
    feed.dispose();
  });

  test(
    'the native episode follows pause, buffering, room holds, completion and downloads independently of Discord',
    () async {
      final feed = PlaybackFeed();
      final activity = EpisodeActivity(feed: feed);
      final player = _Player();
      final changes = StreamController<void>.broadcast();
      final media = Player(platformPlayer: player);
      var waiting = false;
      activity.attach(
        media,
        () => const DiscordEpisode(
          title: 'Río',
          episode: '7',
          season: 2,
          cover: 'https://image.tmdb.org/t/p/original/secret.jpg',
        ),
        animeId: 150,
        waiting: () => waiting,
        roomChanges: changes.stream,
      );
      Future<void> settle() => Future<void>.delayed(Duration.zero);
      expect(feed.value, isNull);
      player.setPlaying(true);
      await settle();
      expect(feed.value?.toJson(), _show.toJson());
      player.buffer(true);
      await settle();
      expect(feed.value, isNull);
      player.buffer(false);
      await settle();
      expect(feed.value?.episode, '7');
      waiting = true;
      changes.add(null);
      await settle();
      expect(feed.value, isNull);
      waiting = false;
      changes.add(null);
      await settle();
      expect(feed.value?.season, 2);
      player.setPlaying(false);
      await settle();
      expect(feed.value, isNull);
      player.setPlaying(true);
      await settle();
      expect(feed.value?.id, 150);
      player.finish();
      await settle();
      expect(feed.value, isNull);
      await activity.close();
      final download = _Player()..state = const PlayerState(playing: true);
      activity.attach(
        Player(platformPlayer: download),
        () => DiscordEpisode.download('Aire', '9', 'Season 2'),
        download: true,
      );
      expect(feed.value?.title, 'Aire');
      expect(feed.value?.link, isNull);
      await activity.close();
      expect(feed.value, isNull);
      await changes.close();
      feed.dispose();
    },
  );

  testWidgets(
    'explicit independent switches, one title per session, refresh without playback history',
    (tester) async {
      final c = _Channel();
      addTearDown(c.dispose);
      final a = c.status..bind(_a, visible: false);
      c.feed.report(c, _show);
      expect(a.current, _show);
      expect(await a.setAllowed(ActivityKind.anime, true), false);
      a.bind(_a, visible: true);
      expect(c.events, isEmpty);
      expect(await a.setAllowed(ActivityKind.music, true), true);
      await a.idle;
      expect(c.events, isEmpty);
      expect(await a.setAllowed(ActivityKind.anime, true), true);
      await a.idle;
      expect(c.events, ['activity_start']);
      expect(c.arguments.first['item'], _show.toJson());
      final session = c.arguments.first['session'];
      expect(session, hasLength(32));
      expect(a.shared, true);
      await tester.pump(const Duration(seconds: 25));
      await a.idle;
      expect(c.events.last, 'activity_keep');
      expect(c.arguments.last, {'session': session});
      await a.setAllowed(ActivityKind.anime, false);
      await a.idle;
      expect(c.events.last, 'activity_end');
      expect(c.arguments.last, {'session': session});
      expect(a.current, _show);
      c.feed.report(c, ActivityItem.song(_song));
      await a.idle;
      expect(c.events.last, 'activity_start');
      expect(c.arguments.last['session'], isNot(session));
      a.bind(_a, visible: false);
      await a.idle;
      expect(a.shared, false);
      expect(c.events.last, 'activity_end');
      final n = c.events.length;
      await tester.pump(const Duration(minutes: 2));
      expect(c.events, hasLength(n));
      expect(c.settings[_a], {'anime': false, 'music': true});
    },
  );

  test(
    'switching accounts during a slow response never publishes the old activity on another card',
    () async {
      final c = _Channel();
      addTearDown(c.dispose);
      c.settings[_a] = {'anime': true};
      c.settings[_b] = {'anime': true};
      c.waiting = Completer<ActivityJson>();
      c.status.bind(_a, visible: true);
      c.feed.report(c, _show);
      await Future<void>.delayed(Duration.zero);
      expect(c.events, ['activity_start']);
      c.status.bind(null, visible: false);
      c.status.bind(_b, visible: true);
      c.waiting!.complete({'active': true});
      await c.status.idle;
      expect(c.events, ['activity_start']);
      expect(c.status.current, isNull);
      expect(c.status.shared, false);
      c.feed.report(c, ActivityItem.anime('別の世界', id: 19));
      await c.status.idle;
      expect(c.arguments.last['item']['id'], 19);
      await c.status.withdraw();
    },
  );

  testWidgets(
    'a delayed start is followed by withdrawal, and a superseded session stays stopped',
    (tester) async {
      final c = _Channel();
      addTearDown(c.dispose);
      c.settings[_a] = {'anime': true};
      c.waiting = Completer<ActivityJson>();
      final a = c.status..bind(_a, visible: true);
      c.feed.report(c, _show);
      await tester.pump();
      expect(c.events, ['activity_start']);
      c.feed.report(c, null);
      c.waiting!.complete({'active': true});
      c.waiting = null;
      await a.idle;
      expect(c.events, ['activity_start', 'activity_end']);
      expect(a.shared, false);
      c.feed.report(c, _show);
      await a.idle;
      c.superseded = true;
      await tester.pump(const Duration(seconds: 25));
      await a.idle;
      expect(a.shared, false);
      final n = c.events.length;
      await tester.pump(const Duration(minutes: 2));
      expect(c.events, hasLength(n));
    },
  );

  test(
    'storage failures do not enable publishing or delay withdrawal',
    () async {
      final c = _Channel();
      addTearDown(c.dispose);
      final a = c.status..bind(_a, visible: true);
      c.feed.report(c, _show);
      c.failToSave = true;
      expect(await a.setAllowed(ActivityKind.anime, true), false);
      expect(c.events, isEmpty);
      c.failToSave = false;
      await a.setAllowed(ActivityKind.anime, true);
      await a.idle;
      c.failToSave = true;
      expect(await a.setAllowed(ActivityKind.anime, false), false);
      await a.idle;
      expect(c.events, ['activity_start', 'activity_end']);
      expect(a.allowed(ActivityKind.anime), false);
    },
  );

  for (final es in [true, false]) {
    testWidgets(
      'an owner can see private playback and choose who sees it, es=$es',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 740);
        addTearDown(tester.view.reset);
        final channel = _Channel();
        final c = _Preview(channel);
        c.activity.bind(c.code, visible: true);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SocialPanel(
                community: c,
                es: es,
                initial: SocialPage.me,
                profileBlur: false,
                showcaseStore: c.store,
                bannerCatalog: const PreviewCatalog(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final settings = find.byKey(const Key('profile-activity-settings'));
        expect(find.text(es ? 'Mi actividad' : 'My activity'), findsOneWidget);
        channel.feed.report(c, _show);
        await tester.pumpAndSettle();
        expect(find.text('Río'), findsOneWidget);
        expect(channel.events, isEmpty);
        await _tap(tester, settings);
        expect(
          find.text(es ? 'Mostrarme en línea' : 'Show me online'),
          findsOneWidget,
        );
        await _tap(tester, find.byKey(const ValueKey('share-music')));
        expect(channel.events, isEmpty);
        await _tap(tester, find.byKey(const ValueKey('share-anime')));
        expect(channel.events, ['activity_start']);
        await _tap(tester, find.byKey(const Key('activity-visible')));
        expect(channel.events.last, 'activity_end');
        expect(channel.status.shared, false);
        expect(channel.status.visible, false);
        await _tap(tester, find.byType(CloseButton).last);
        expect(find.text('Río'), findsOneWidget);
        channel.feed.report(c, null);
        await tester.pumpAndSettle();
        expect(find.text('Río'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        channel.dispose();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'a friend sees only the remote title and a tap opens the public song ID',
    (tester) async {
      final channel = _Channel();
      final c = _Preview(channel);
      c.activity.bind(c.code, visible: true);
      channel.feed.report(c, _show);
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final route = showDialog<EriLink>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => Dialog(
          child: ProfileNowPlaying(
            community: c,
            es: true,
            mine: false,
            code: _b,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(channel.events, ['activity_read']);
      expect(channel.arguments.single, {'target': _b});
      expect(find.text('Aurora'), findsOneWidget);
      expect(find.textContaining('Mika, Hana'), findsOneWidget);
      expect(find.text('Río'), findsNothing);
      expect(find.byKey(const Key('profile-activity-settings')), findsNothing);
      await _tap(tester, find.text('Aurora'));
      final link = await route;
      expect(link?.musicId, 57);
      expect(link?.kind, EriDestination.music);
      await tester.pump(const Duration(minutes: 1));
      expect(channel.events, hasLength(1));
      channel.dispose();
    },
  );

  testWidgets(
    'a visitor refreshes an open card, never displays expired data or a delayed result after close',
    (tester) async {
      final channel = _Channel()..ttl = 1;
      final c = _Preview(channel);
      c.activity.bind(c.code, visible: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileNowPlaying(
              community: c,
              es: true,
              mine: false,
              code: _b,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Aurora'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Aurora'), findsNothing);
      channel.remote = _show;
      channel.ttl = 60;
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.text('Río'), findsOneWidget);
      channel.error = true;
      await tester.pump(const Duration(seconds: 13));
      await tester.pumpAndSettle();
      expect(find.text('Río'), findsNothing);
      channel.error = false;
      channel.waiting = Completer<ActivityJson>();
      await tester.pump(const Duration(seconds: 13));
      final n = channel.events.length;
      await tester.pumpWidget(const SizedBox.shrink());
      channel.waiting!.complete({'item': _show.toJson(), 'ttl': 60});
      await tester.pump(const Duration(minutes: 1));
      expect(channel.events.length, n);
      expect(tester.takeException(), isNull);
      channel.dispose();
    },
  );

  testWidgets(
    'a non-friend cannot trigger an activity lookup or see local playback',
    (tester) async {
      final ch = _Channel();
      final c = _Preview(ch);
      c.activity.bind(c.code, visible: true);
      ch.feed.report(c, _show);
      c.contacts.first['kind'] = 'received';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SocialPanel(
              community: c,
              es: true,
              initial: SocialPage.me,
              target: _b,
              bannerCatalog: const PreviewCatalog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Aceptar solicitud'), findsOneWidget);
      expect(find.byType(ProfileNowPlaying), findsNothing);
      expect(ch.events, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      ch.dispose();
    },
  );
  testWidgets(
    'permission changes persist per profile and a failed publish recovers once',
    (tester) async {
      final channel = _Channel();
      final a = channel.status..bind(_a, visible: true);
      channel.error = true;
      channel.feed.report(channel, _show);
      await a.setAllowed(ActivityKind.anime, true);
      await a.idle;
      expect(a.unavailable, isTrue);
      expect(a.shared, isFalse);
      channel.error = false;
      await tester.pump(const Duration(seconds: 25));
      await a.idle;
      expect(a.shared, isTrue);
      expect(channel.events, ['activity_start', 'activity_start']);
      await a.withdraw();
      expect(channel.events.last, 'activity_end');
      a.bind(_b, visible: true);
      expect(a.allowed(ActivityKind.anime), false);
      expect(a.current, isNull);
      a.bind(_a, visible: true);
      expect(a.allowed(ActivityKind.anime), true);
      channel.dispose();
    },
  );

  for (final size in const [Size(320, 568), Size(568, 320)]) {
    testWidgets(
      'activity settings at $size with enlarged text and a long title',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final channel = _Channel();
        final c = _Preview(channel);
        c.activity.bind(c.code, visible: true);
        channel.feed.report(c, ActivityItem.anime('歌' * 120, id: 74));
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.8)),
              child: child!,
            ),
            home: Scaffold(
              body: ProfileNowPlaying(
                community: c,
                code: _a,
                es: true,
                mine: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _tap(tester, find.byKey(const Key('profile-activity-settings')));
        await _tap(tester, find.byKey(const ValueKey('share-anime')));
        expect(c.activity.shared, isTrue);
        await _tap(tester, find.byKey(const ValueKey('share-anime')));
        expect(c.activity.shared, isFalse);
        await _tap(tester, find.byType(CloseButton));
        await tester.pumpWidget(const SizedBox.shrink());
        channel.dispose();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
