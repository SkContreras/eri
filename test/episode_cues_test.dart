import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/providers/aniskip_provider.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/services/media/episode_context.dart';
import 'package:jiruhub/services/media/episode_cues.dart';
import 'package:jiruhub/views/pages/watch/video/episode_cue_controls.dart';

const _runtime = Duration(seconds: 1338);
const _response = {
  'found': true,
  'results': [
    {
      'interval': {'startTime': 1.25, 'endTime': 89},
      'skipType': 'op',
      'episodeLength': 1338,
    },
    {
      'interval': {'startTime': 1210, 'endTime': 1303},
      'skipType': 'ed',
      'episodeLength': 1338,
    },
  ],
};

class _Adapter implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  int status = 200;
  int? alternateStatus;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls.add(options);
    return ResponseBody.fromString(
      jsonEncode(_response),
      options.queryParameters['episodeLength'] == 0
          ? alternateStatus ?? status
          : status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        'retry-after': ['120'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Delayed extends AniSkipProvider {
  final reservations =
      <({CancelToken token, Completer<List<EpisodeInterval>> result})>[];
  @override
  Future<List<EpisodeInterval>> load({
    required int malId,
    required int number,
    required Duration duration,
    required CancelToken cancel,
  }) {
    final answer = Completer<List<EpisodeInterval>>();
    reservations.add((token: cancel, result: answer));
    return answer.future;
  }
}

Duration sec(int n) => Duration(seconds: n);

void main() {
  test(
    'maps exact ordinals across reversed lists, gaps, duplicates and editions',
    () {
      final eps = [
        for (final number in [8, 6, 5, 3, 3, 2, 1])
          ExtensionEpisode(name: 'Ep. $number', url: 'e$number'),
      ];
      final info = EpisodeContext(
        detail: ExtensionDetail(title: 'Ejemplo', malId: 21, episodeCount: 6),
        episodes: eps,
        group: 0,
      );
      expect(info.skipTarget(2), (malId: 21, number: 5));
      expect(info.skipTarget(0), isNull);
      expect(info.skipTarget(3), isNull);
      expect(info.neighbor(2, 1), 1);
      expect(info.neighbor(5, -1), 6);
      expect(info.neighbor(1, 1), isNull);
      expect(info.neighbor(5, 1), isNull);
      final special = EpisodeContext(
        detail: ExtensionDetail(
          title: 'Ejemplo',
          malId: 21,
          episodes: [ExtensionEpisodeGroup(title: 'OVA', urls: eps)],
        ),
        episodes: eps,
        group: 0,
      );
      expect(special.skipTarget(1), isNull);
      final release = OfficialInstallment(
        id: 144,
        malId: 76,
        title: 'Second',
        aliases: [],
        format: 'TV',
        count: 12,
        date: '2026-10-01',
        finished: false,
        prequels: {},
        sequels: {},
        related: {},
      );
      final canonical = EpisodeContext(
        detail: ExtensionDetail(title: 'Whole series', malId: 1),
        episodes: eps,
        group: 0,
        structure: OfficialAnimeStructure.build(release, []),
        keys: const {
          1: (releaseId: 144, number: 2),
          2: (releaseId: 142, number: 1),
        },
      );
      expect(canonical.releaseForKey(canonical.keys[1]!), same(release));
      expect(canonical.releaseForKey(canonical.keys[2]!), isNull);
      expect(canonical.skipTarget(1), (malId: 76, number: 2));
      expect(canonical.skipTarget(2), isNull);
      expect(canonical.neighbor(2, 1), isNull);
      expect(canonical.labels(1), contains('2026'));
      expect(canonical.skipTarget(4), isNull);
      expect(
        EpisodeContext(
          detail: ExtensionDetail(title: 'Whole', malId: 1, anilistId: 9),
          boundId: 8,
          episodes: eps,
          group: 0,
        ).skipTarget(2),
        isNull,
      );
    },
  );

  test(
    'late catalog uses the matched release and rejects conflicting season numbers',
    () {
      final episodes = [ExtensionEpisode(name: 'Episodio 1', url: 'episode-1')];
      OfficialAnimeStructure? graph;
      final detail = ExtensionDetail(title: 'Second', anilistId: 44);
      final info = EpisodeContext(
        detail: detail,
        episodes: episodes,
        group: 0,
        latestStructure: () => graph,
      );
      expect(info.skipTarget(0), isNull);
      final release = OfficialInstallment(
        id: 44,
        title: 'Second',
        aliases: ['Second'],
        format: 'TV',
        count: 12,
        date: null,
        finished: false,
        prequels: {},
        sequels: {},
        related: {},
        malId: 85,
      );
      graph = OfficialAnimeStructure.build(release, []);
      expect(info.skipTarget(0), (malId: 85, number: 1));
      final seasons = ExtensionDetail(
        title: 'Show',
        malId: 16,
        episodes: [ExtensionEpisodeGroup(title: 'Temporada 2', urls: episodes)],
      );
      expect(
        EpisodeContext(
          detail: seasons,
          episodes: episodes,
          group: 0,
        ).skipTarget(0),
        isNull,
      );
      final mapped = EpisodeContext(
        detail: seasons,
        episodes: episodes,
        group: 0,
        latestStructure: () => graph,
        latestKey: (_) => (releaseId: 44, number: 2),
      );
      expect(mapped.skipTarget(0), (malId: 85, number: 2));
      expect(mapped.skipTarget(1), isNull);
    },
  );

  test(
    'invalid timestamps and unrelated cuts are not offered to the viewer',
    () {
      final sections = AniSkipProvider.parse(_response, _runtime);
      expect(sections, hasLength(2));
      expect(sections.first.contains(sec(1)), isFalse);
      expect(
        sections.first.contains(const Duration(milliseconds: 1250)),
        isTrue,
      );
      expect(sections.first.contains(sec(89)), isFalse);
      expect(sections.last.end, sec(1303));
      expect(AniSkipProvider.parse(_response, sec(1440)), isEmpty);
      expect(
        AniSkipProvider.parse({
          'found': true,
          'results': [
            {
              'interval': {'startTime': 30, 'endTime': 100},
              'skipType': 'ed',
            },
            {
              'interval': {'startTime': 2, 'endTime': 100},
              'skipType': 'recap',
            },
            {
              'interval': {'startTime': 2, 'endTime': double.infinity},
              'skipType': 'op',
            },
            {
              'interval': {'startTime': -1, 'endTime': 100},
              'skipType': 'op',
            },
            {
              'interval': {'startTime': 200, 'endTime': 100},
              'skipType': 'op',
            },
            {
              'interval': {'startTime': 1200, 'endTime': 1401},
              'skipType': 'ed',
            },
          ],
        }, _runtime),
        isEmpty,
      );
    },
  );

  test(
    'limited public GET, cache separated by runtime, backoff and cancellation',
    () async {
      final adapter = _Adapter();
      var now = DateTime.utc(2026);
      final api = AniSkipProvider(
        dio: Dio()..httpClientAdapter = adapter,
        now: () => now,
      );
      Future<List<EpisodeInterval>> get(
        int episode, [
        int length = 1338,
        CancelToken? token,
      ]) => api.load(
        malId: 1,
        number: episode,
        duration: sec(length),
        cancel: token ?? CancelToken(),
      );
      expect(await get(2), hasLength(2));
      final call = adapter.calls.single;
      expect(call.uri.host, 'api.aniskip.com');
      expect(call.uri.path, '/v2/skip-times/1/2');
      expect(call.uri.queryParametersAll, {
        'types': ['op', 'ed'],
        'episodeLength': ['1338'],
      });
      expect(
        call.headers.keys.map((s) => s.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(call.followRedirects, isFalse);
      await get(2);
      await get(2, 1338, CancelToken()..cancel());
      expect(adapter.calls, hasLength(1));
      adapter.status = 404;
      expect(await get(2, 1460), isEmpty);
      expect(adapter.calls, hasLength(3));
      expect(adapter.calls.last.queryParameters['episodeLength'], 0);
      adapter.status = 429;
      await expectLater(get(3), throwsA(isA<DioException>()));
      await get(4);
      expect(adapter.calls, hasLength(4));
      now = now.add(sec(121));
      adapter.status = 200;
      expect(await get(4), hasLength(2));
      expect(adapter.calls, hasLength(5));
      adapter.status = 404;
      adapter.alternateStatus = 200;
      expect(await get(6, 1340), hasLength(2));
      expect(await get(7, 1350), isEmpty);
    },
  );

  test(
    'late responses never affect another chapter or a closed route',
    () async {
      final api = _Delayed(), cues = EpisodeCues(provider: api);
      var count = 0;
      Future<void> load(int i) => cues.request(
        index: i,
        malId: 1,
        number: i + 1,
        duration: _runtime,
        refresh: () => count++,
      );
      final one = load(0), two = load(1);
      expect(api.reservations.first.token.isCancelled, isTrue);
      api.reservations.first.result.complete(
        AniSkipProvider.parse(_response, _runtime),
      );
      await one;
      expect(cues.status, CueStatus.loading);
      expect(count, 0);
      api.reservations.last.result.complete([]);
      await two;
      expect(cues.status, CueStatus.missing);
      expect(count, 1);
      final late = load(2);
      cues.dispose();
      expect(api.reservations.last.token.isCancelled, isTrue);
      api.reservations.last.result.complete([]);
      await late;
      expect(count, 1);
    },
  );

  test(
    'five seconds of active playback, pause, exit, replay and disabled autoplay',
    () async {
      final cues = EpisodeCues(
        provider: AniSkipProvider(dio: Dio()..httpClientAdapter = _Adapter()),
      );
      addTearDown(cues.dispose);
      await cues.request(
        index: 0,
        malId: 1,
        number: 1,
        duration: _runtime,
        refresh: () {},
      );
      bool sample(
        int now, {
        int pos = 1211,
        bool auto = true,
        bool playing = true,
        bool next = true,
      }) => cues.sample(
        sec(pos),
        advancing: playing,
        hasNext: next,
        autoNext: auto,
        clock: sec(now),
      );
      expect(sample(0, pos: 6), isFalse);
      expect(cues.remaining, 5);
      sample(1, next: false);
      expect(cues.nextAvailable, isFalse);
      sample(2, auto: false);
      expect(cues.nextAvailable, isTrue);
      expect(cues.remaining, isNull);
      sample(3);
      expect(cues.remaining, 5);
      sample(6);
      expect(cues.remaining, 2);
      sample(7, playing: false);
      sample(38);
      expect(cues.remaining, 2);
      sample(39, pos: 1100);
      expect(cues.remaining, isNull);
      sample(40);
      expect(cues.remaining, 5);
      expect(sample(44), isFalse);
      expect(cues.remaining, 1);
      expect(sample(45), isTrue);
      expect(sample(46), isFalse);
    },
  );

  test(
    'intro autoplay is cancellable and independent of the credits',
    () async {
      final cues = EpisodeCues(
        provider: AniSkipProvider(dio: Dio()..httpClientAdapter = _Adapter()),
      );
      addTearDown(cues.dispose);
      Future<void> episode(int i) => cues.request(
        index: i,
        malId: 1,
        number: i + 1,
        duration: _runtime,
        refresh: () {},
      );
      bool tick(
        int time, {
        bool enabled = true,
        bool active = true,
        int pos = 5,
      }) => cues.sample(
        sec(pos),
        advancing: active,
        hasNext: true,
        autoNext: true,
        autoSkipIntro: enabled,
        clock: sec(time),
      );
      await episode(0);
      tick(0, enabled: false);
      expect(cues.remaining, isNull);
      expect(tick(9), isFalse);
      expect(cues.remaining, 5);
      expect(tick(12), isFalse);
      expect(cues.remaining, 2);
      tick(13, active: false);
      expect(tick(50), isFalse);
      expect(tick(52), isTrue);
      expect(tick(53), isFalse);
      expect(cues.active?.kind, SkipKind.opening);
      await episode(1);
      tick(54);
      cues.stay();
      expect(tick(60), isFalse);
      expect(cues.remaining, isNull);
      tick(61, pos: 110);
      expect(tick(62, pos: 6), isFalse);
      expect(cues.remaining, isNull);
      tick(63, pos: 1212);
      expect(cues.remaining, 5);
      expect(tick(68, pos: 1217), isTrue);
      expect(cues.active?.kind, SkipKind.ending);
      expect(cues.cancelled, isFalse);
    },
  );

  testWidgets('the viewer can skip or stay through credits at phone widths', (
    tester,
  ) async {
    final cues = EpisodeCues(
      provider: AniSkipProvider(dio: Dio()..httpClientAdapter = _Adapter()),
    );
    addTearDown(cues.dispose);
    await tester.runAsync(
      () => cues.request(
        index: 0,
        malId: 1,
        number: 1,
        duration: _runtime,
        refresh: () {},
      ),
    );
    var skips = 0, next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 320,
            height: 175,
            child: EpisodeSkipOverlay(
              cues: cues,
              es: true,
              onNext: () => next++,
              onSkip: () => skips++,
            ),
          ),
        ),
      ),
    );
    cues.sample(
      sec(7),
      advancing: true,
      hasNext: true,
      autoNext: true,
      clock: Duration.zero,
    );
    await tester.pump();
    expect(find.text('Saltar introducción · 5 s'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('episode-stay')));
    await tester.pump();
    expect(cues.introCancelled, isTrue);
    expect(cues.cancelled, isFalse);
    await tester.tap(find.text('Saltar introducción'));
    expect(skips, 1);
    cues.sample(
      sec(1210),
      advancing: true,
      hasNext: true,
      autoNext: true,
      clock: sec(12),
    );
    await tester.pump();
    expect(find.text('Capítulo siguiente · 5 s'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('episode-stay')));
    await tester.pump();
    expect(
      cues.sample(
        sec(1220),
        advancing: true,
        hasNext: true,
        autoNext: true,
        clock: sec(22),
      ),
      isFalse,
    );
    expect(cues.cancelled, isTrue);
    expect(next, 0);
    await tester.tap(find.text('Saltar créditos'));
    expect(skips, 2);
    expect(tester.takeException(), isNull);
  });
}
