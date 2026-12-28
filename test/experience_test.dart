import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/episode_download_manager.dart';
import 'package:jiruhub/data/services/offline_anime_index.dart';
import 'package:jiruhub/services/achievements/catalog.dart';
import 'package:jiruhub/services/achievements/experience.dart';
import 'package:jiruhub/services/achievements/medal_book.dart';
import 'package:jiruhub/services/achievements/medal_sync.dart';
import 'package:jiruhub/services/profiles/profile_showcase.dart';
import 'package:jiruhub/views/achievements/experience_sheet.dart';
import 'package:jiruhub/views/achievements/showcase.dart';
import 'package:jiruhub/views/community/social_panel.dart';

import '../tools/community/preview_profile.dart';
import '../tools/community/xp_catalog.dart' show finishedAnime;

String stamp(int release, int number) => episodeStamp(
  package: 'source',
  detail: 'private',
  group: 0,
  locator: 'private',
  canonical: (releaseId: release, number: number),
);

final _day = DateTime(2026, 12, 28, 15);

void _watch(
  MedalBook book,
  int id,
  int number, {
  int? count,
  bool offline = false,
  int seconds = 80,
}) {
  var ms = 0;
  final player = MedalPlayback(book, milliseconds: () => ms, now: () => _day);
  final episode = stamp(id, number);
  final release = FinishedRelease.fromCatalog(id, count, finished: true);
  for (var n = 0; n <= seconds; n++) {
    ms += 1000;
    player.sample(episode, n, 100, release: release, offline: offline);
  }
  player.reset();
}

Map<String, dynamic> _snapshot({bool visible = false, bool legacy = false}) => {
  'status': 'ok',
  'book': <String, dynamic>{
    'counts': {'days': 1, 'episodes': 1},
    'dates': {'premiere': 20261228, 'pilot': 20261228},
    'pins': ['premiere'],
    'sky': 'tide',
    'parts': <String, dynamic>{},
    'version': 1,
    'share': false,
    'shareLevel': visible,
    if (!legacy)
      'experience': {
        'episodes': 1,
        'anime': 0,
        'achievements': 100,
        'total': 110,
        'xp': 10,
        'number': 2,
        'nextXp': 150,
      },
  },
};

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'a level-up survives a restart and is acknowledged in the showcase',
    (tester) async {
      Map<String, Object>? disk;
      MedalBook load() =>
          MedalBook(clock: () => _day)..start(disk, (data) async {
            disk = data;
          });
      final b = load()..markSeen();
      expect(b.leveledUp, isFalse);
      _watch(b, 1, 1);
      expect(b.leveledUp, isTrue);
      await b.flush();
      final restored = load();
      expect(restored.leveledUp, isTrue);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MedalShowcase(book: restored, es: true)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('¡Subiste al nivel 2!'), findsOneWidget);
      expect(restored.hasNew, isFalse);
      await restored.flush();
      expect(load().leveledUp, isFalse);
    },
  );

  test(
    'a first verified snapshot and switching accounts never announce a fake promotion',
    () {
      final book = MedalBook.verified((_, _) {});
      final data = _snapshot()['book'] as Map<String, dynamic>;
      book.installVerified(data);
      expect(book.leveledUp, isFalse);
      final advanced = {
        ...data,
        'experience': {
          'episodes': 15,
          'anime': 0,
          'achievements': 100,
          'total': 250,
          'xp': 0,
          'number': 3,
          'nextXp': 200,
        },
      };
      book.installVerified(advanced);
      expect(book.leveledUp, isTrue);
      book.clearVerified();
      book.installVerified(advanced);
      expect(book.leveledUp, isFalse);
    },
  );

  test('thresholds, overflow into later levels and tier values', () {
    expect(PrizeRarity.values.map((r) => r.xp), [50, 150, 350, 750]);
    expect(
      Prize.values.map((p) => p.rarity).toSet(),
      PrizeRarity.values.toSet(),
    );
    var start = 0;
    for (var level = 1; level <= 500; level++) {
      final needed = 100 + (level - 1) * 50;
      expect(Experience.threshold(level), start);
      for (final extra in [0, needed - 10]) {
        final xp = Experience.local(
          episodes: (start + extra) ~/ 10,
          anime: 0,
          earned: const [],
        );
        expect((xp.number, xp.xp, xp.nextXp), (level, extra, needed));
        expect(xp.remaining, needed - extra);
        expect(xp.fraction, inInclusiveRange(0, 1));
      }
      start += needed;
    }
    final xp = Experience.local(
      episodes: 3,
      anime: 1,
      earned: const [Prize.legend, Prize.legend],
    );
    expect((xp.total, xp.achievements, xp.number, xp.xp), (880, 750, 5, 180));
  });

  test(
    'per-device XP survives restarts without storing a writable XP total',
    () async {
      Map<String, Object>? disk;
      MedalBook load() =>
          MedalBook(clock: () => _day)..start(disk, (data) async {
            disk = data;
          });
      final book = load();
      expect(book.experience!.total, 50); // First visit only.
      _watch(book, 5, 1, seconds: 79);
      expect(book.experience!.total, 50);
      _watch(book, 5, 1);
      expect(book.experience!.total, 110);
      _watch(book, 5, 1, offline: true);
      expect(book.experience!.total, 110);
      await book.flush();
      for (final name in ['xp', 'experience', 'level', 'total']) {
        expect(disk, isNot(contains(name)));
        disk![name] = 900000;
      }
      final restored = load();
      expect(restored.experience!.number, 2);
      expect(restored.experience!.total, 110);
      restored.pin(Prize.pilot);
      restored.feature(Prize.pilot);
      restored.markSeen();
      _watch(restored, 5, 1);
      expect(restored.experience!.total, 110);
      expect(restored.experience!.xp, 10);
      expect(restored.experience!.remaining, 140);
    },
  );

  test(
    'an old book immediately earns episode and medal XP with no guessed anime',
    () {
      final b = MedalBook(clock: () => _day)
        ..start({
          'counts': {'episodes': 12, 'series': 6},
          'days': [20261228],
        }, (_) async {});
      final expected = Prize.values
          .where(b.owns)
          .fold<int>(0, (sum, p) => sum + p.rarity.xp);
      expect(b.experience!.achievements, expected);
      expect(b.experience!.anime, 0);
      expect(b.experience!.total, 120 + expected);
    },
  );

  test(
    'a finished installment needs every regular episode and pays once across sources',
    () async {
      Map<String, Object>? disk;
      MedalBook load() =>
          MedalBook(clock: () => _day)..start(disk, (data) async {
            disk = data;
          });
      final b = load();
      _watch(b, 11, 3, count: 3); // The finale is insufficient.
      _watch(b, 11, 1, count: 3);
      _watch(b, 11, 0, count: 3);
      _watch(b, 12, 2, count: 3);
      expect(b.experience!.anime, 0);
      _watch(b, 11, 2, count: 3, offline: true);
      expect(b.experience!.anime, 1);
      expect(b.experience!.animeXp, 100);
      await b.flush();
      expect(disk!['anime'], [stamp(11, 1)]);
      final restored = load();
      final total = restored.experience!.total;
      _watch(restored, 11, 2, count: 3);
      expect(restored.experience!.total, total);
      _watch(restored, 12, 1, count: 3);
      _watch(restored, 12, 3, count: 3);
      expect(restored.experience!.anime, 2);
    },
  );

  test(
    'a release that finishes later can be reconciled on replay without another episode',
    () {
      final b = MedalBook(clock: () => _day)..start(null, (_) async {});
      _watch(b, 15, 1);
      expect(b.experience!.anime, 0);
      final total = b.experience!.total;
      _watch(b, 15, 1, count: 1);
      expect(b.experience!.total, total + 100);
      expect(b.experience!.episodes, 1);
      expect(FinishedRelease.fromCatalog(15, 1, finished: false), isNull);
      expect(FinishedRelease.fromCatalog(15, 0, finished: true), isNull);
      expect(FinishedRelease.fromCatalog(15, 20001, finished: true), isNull);
      expect(FinishedRelease.fromCatalog(-4, 1, finished: true), isNull);
    },
  );

  test(
    'finished release metadata round-trips in a download, separate from presence',
    () {
      final entry = DownloadEntry(
        id: stamp(1, 1),
        title: 'Title',
        group: '1',
        episode: '1',
        medalId: stamp(1, 1),
        finishedRelease: FinishedRelease.fromCatalog(1, 12, finished: true),
      );
      final json = entry.toJson();
      final restored = DownloadEntry.fromJson(json, entry.id);
      expect(restored.finishedRelease!.toJson(), {'id': 1, 'episodes': 12});
      expect(restored.allowPresence, isFalse);
      for (final data in [
        null,
        1,
        <String, Object>{},
        {'id': '3', 'episodes': 2},
        {'id': 3, 'episodes': 30000},
      ]) {
        json['finishedRelease'] = data;
        expect(DownloadEntry.fromJson(json, entry.id).finishedRelease, isNull);
      }
    },
  );

  test('retains previously completed stamps past 4096', () async {
    final b = MedalBook(clock: () => _day)
      ..start({
        'counts': {'episodes': 4097},
        'finished': [for (var i = 1; i <= 4097; i++) stamp(1, i)],
      }, (_) async {});
    _watch(b, 1, 4097);
    _watch(b, 1, 4098);
    _watch(b, 1, 1);
    expect(b.experience!.episodes, 4098);
  });

  test(
    'trusted catalog excludes ongoing, unknown, ambiguous and conflicting records',
    () async {
      OfflineAnimeIdentity row(
        List<int> ids,
        int n, [
        String status = 'FINISHED',
      ]) => OfflineAnimeIdentity(
        title: 'Example',
        aliases: const [],
        ids: {'anilist': ids},
        type: 'TV',
        episodes: n,
        status: status,
      );
      final list = await finishedAnime(
        Stream.fromIterable([
          row([1], 2),
          row([1], 2),
          row([2], 4),
          row([2], 3),
          row([3, 4], 2),
          row([5], 0),
          row([6], 6, 'ONGOING'),
          row([7], 1),
          row([7], 1, 'ONGOING'),
          row([8], 1),
          row([9], 20001),
          row([], 1),
        ]),
      );
      expect(list, {1: 2, 8: 1});
    },
  );

  test(
    'a verified snapshot is authoritative and never populated by the local book',
    () async {
      final calls = <Map<String, dynamic>>[];
      final sync = MedalSync((owner, op, args) async {
        calls.add(args);
        return _snapshot(visible: args['shareLevel'] == true);
      }, local: previewMedals())..bind('a', allowed: true, card: true);
      await sync.idle;
      expect(sync.local.experience!.total, greaterThan(110));
      expect(sync.verified.experience!.total, 110);
      expect(sync.sharingLevel, isFalse);
      await sync.style(
        sync.verified.pins,
        sync.verified.backdrop,
        false,
        shareLevel: true,
      );
      expect(calls.last, {
        'pins': ['premiere'],
        'sky': 'tide',
        'share': false,
        'version': 1,
        'shareLevel': true,
      });
      expect(sync.sharingLevel, isTrue);
      expect(sync.sharing, isFalse);
      sync.bind(null, allowed: false, card: false);
      expect(sync.verified.experience, isNull);
      expect(sync.sharingLevel, isFalse);
    },
  );

  test(
    'malformed snapshots cannot unlock items and pre-XP servers keep their pins',
    () {
      final b = MedalBook.verified((_, _) {});
      final data = _snapshot()['book'] as Map<String, dynamic>;
      final xp = data['experience'] as Map;
      for (final key in [
        'total',
        'episodes',
        'anime',
        'achievements',
        'number',
        'xp',
        'nextXp',
      ]) {
        b.installVerified({
          ...data,
          'experience': {...xp, key: 999999},
        });
        expect(b.experience, isNull);
      }
      b.installVerified(
        _snapshot(legacy: true)['book'] as Map<String, dynamic>,
      );
      expect(b.owns(Prize.premiere), true);
      expect(b.experience, isNull);
    },
  );

  test(
    'level rewards cannot be minted with a public look or a fabricated level',
    () {
      const item = LevelReward.jade;
      final forged = ProfileShowcase.parse({
        'level': {'number': 1000},
        'look': {'frame': item.id},
        'items': [
          {'id': item.id, 'kind': 'frame', 'name': 'Fake'},
        ],
      });
      expect(forged.items, isEmpty);
      final b = MedalBook(clock: () => _day)..start(null, (_) async {});
      final low = forged.withMedals(b, true);
      expect(low.level!.number, 1);
      expect(low.look.worn, isEmpty);
      _watch(b, 1, 1);
      final newLevel = forged.withMedals(b, true);
      expect(newLevel.items[item.id]!.name, 'Halo de jade');
      expect(newLevel.items.containsKey(LevelReward.narrator.id), isFalse);
      expect(low.resolve(newLevel.look.toJson()).worn, isEmpty);
      expect(newLevel.look.toJson().keys, isNot(contains('experience')));
    },
  );

  testWidgets(
    'only a verified level number is displayed on a friend, with or without pins',
    (tester) async {
      final sync = MedalSync(
        (owner, op, args) async => {
          'status': 'ok',
          'level': 13,
          'pins': <String>[],
          'xp': 9999,
        },
        local: previewMedals(),
      )..bind('a', allowed: false, card: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VerifiedProfilePins(code: 'friend', source: sync, es: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Nivel 13'), findsOneWidget);
      expect(find.textContaining('9999'), findsNothing);
      expect(find.text('Logros verificados'), findsNothing);
      sync.bind(null, allowed: false, card: false);
      await tester.pumpAndSettle();
      expect(find.text('Nivel 13'), findsNothing);
    },
  );

  testWidgets(
    'the XP sheet previews an unlocked reward and saves only its ID',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1140, 900);
      addTearDown(tester.view.reset);
      final c = PreviewCommunity();
      final xp = c.medals.experience!;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SocialPanel(
              community: c,
              es: true,
              initial: SocialPage.me,
              medalBook: c.medals,
              showcaseStore: c.store,
              profileBlur: false,
              bannerCatalog: const PreviewCatalog(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Nivel ${xp.number}'), findsOneWidget);
      expect(find.text('${xp.xp} / ${xp.nextXp} XP'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('profile-progress')));
      expect(find.text('Mi experiencia'), findsOneWidget);
      expect(find.text('${xp.total} XP'), findsOneWidget);
      expect(find.text('Animes completos · 2 × 100'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('xp-rewards')));
      expect(find.text('Recompensas'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('reward-nova')));
      expect(find.text('Recompensas'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('reward-jade')));
      expect(find.text('Personalizar perfil'), findsOneWidget);
      expect(c.store.readLocal!(c.code!), isNull);
      await _tap(tester, find.text('Guardar cambios'));
      final saved = c.store.readLocal!(c.code!) as Map;
      expect(saved['frame'], LevelReward.jade.id);
      expect(saved.keys, isNot(contains('xp')));
      expect(find.byTooltip('Halo de jade'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final es in [false, true]) {
    testWidgets(
      'compact XP view, large text, scroll and back navigation, es=$es',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        addTearDown(tester.view.reset);
        final b = previewMedals();
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: Scaffold(
              body: MedalShowcase(book: b, es: es),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _tap(tester, find.byKey(const Key('showcase-progress')));
        expect(
          find.text(es ? 'Mi experiencia' : 'My experience'),
          findsOneWidget,
        );
        await _tap(tester, find.byKey(const Key('xp-rewards')));
        expect(find.text(es ? 'Recompensas' : 'Rewards'), findsOneWidget);
        await _tap(tester, find.byType(BackButton));
        expect(
          find.text(es ? 'Mi experiencia' : 'My experience'),
          findsOneWidget,
        );
        await _tap(tester, find.byType(CloseButton).last);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'after the last cosmetic milestone progress and all rewards remain accessible',
    (tester) async {
      final xp = Experience.local(episodes: 11000, anime: 0, earned: const []);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showExperience(context, xp: xp, verified: true, es: true),
              child: const Text('XP'),
            ),
          ),
        ),
      );
      await _tap(tester, find.text('XP'));
      expect(find.text('Progreso verificado'), findsOneWidget);
      expect(find.text('Colección completa'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('xp-rewards')));
      expect(find.text('Constelación áurea'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
