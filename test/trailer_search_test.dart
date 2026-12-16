import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';
import 'package:jiruhub/data/providers/trailers/trailer_provider.dart';
import 'package:jiruhub/data/providers/trailers/trailer_resolver.dart';
import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';
import 'package:jiruhub/data/services/detail_trailer.dart';
import 'package:jiruhub/models/featured.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_candidate.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/services/media/playback_isolation.dart';
import 'package:jiruhub/services/media/preview_circuit_breaker.dart';
import 'package:jiruhub/services/media/preview_player.dart';
import 'package:jiruhub/services/media/preview_session.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
import 'package:jiruhub/services/media/youtube_preview_player.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'preview_player_contract_test.dart' show FakeHost;

class FakeProvider implements TrailerProvider {
  FakeProvider(this.run);
  final Future<TrailerAsset?> Function() run;
  @override
  Future<TrailerAsset?> resolve(Map<dynamic, dynamic> media, {required bool recommendation}) => run();
}

void main() {
  final now = DateTime.utc(2026, 12, 6);
  final official = TrailerCandidate(
    asset: TrailerAsset.youtube('abcdefghijk', provider: 'tmdb',
      official: true, language: 'ja', resolution: 1080)!,
    seasonConfirmed: true, videoType: 'Trailer', publishedAt: now);
  final fallback = TrailerCandidate(
    asset: TrailerAsset.youtube('abcdefghij2', provider: 'jikan')!);

  test('ranking uses all six weights, deduplicates, limits candidates', () {
    expect(official.score('ja-JP', now), 100);
    expect(official.score('es-MX', now), 90);
    final another = TrailerCandidate(asset: TrailerAsset.youtube('abcdefghij3')!);
    final fourth = TrailerCandidate(asset: TrailerAsset.youtube('abcdefghij4')!);
    expect(TrailerCandidate.rank([fallback, official, official, another, fourth], 'ja', now),
      [official, fallback, another]);
  });

  test('exact season requires more than just a matching year', () {
    final seasons = [
      {'season_number': 1, 'name': 'Season 1', 'air_date': '2021-01-01'},
      {'season_number': 2, 'name': 'Season 2', 'air_date': '2023-07-01'},
    ];
    expect(TmdbTrailerProvider.matchSeason(seasons, ['Mushoku Tensei Season 2'], 2023), 2);
    expect(TmdbTrailerProvider.matchSeason(seasons, ['Mushoku Tensei Season 2'], 2021), isNull);
    expect(TmdbTrailerProvider.matchSeason(seasons, ['Mushoku Tensei'], 2023), isNull);
    expect(TmdbTrailerProvider.matchSeason(seasons, ['Mushoku Tensei Season 2 Part 2'], 2023,
      seasonNumber: 2), isNull);
    expect(TmdbTrailerProvider.matchSeason(seasons, ['Mushoku Tensei'], 2021,
      hasPrequel: true), isNull);
    expect(TmdbTrailerProvider.matchSeason(seasons, ['Mushoku Tensei'], 2021,
      hasPrequel: false), 1);
    expect(TmdbTrailerProvider.matchSeason(seasons, ['Mushoku Tensei'], 2021), isNull);
    expect(TmdbTrailerProvider.matchSeason(seasons, ['Mushoku Tensei Season 2'], 2023,
      seasonNumber: 1), isNull);
  });

  test('TMDB ranks official trailer over teaser and unknown quality', () {
    final values = TmdbTrailerProvider.parseVideos([
      {'site':'YouTube','key':'abcdefghij2','type':'Teaser','official':true},
      {'site':'YouTube','key':'abcdefghijk','type':'Trailer','official':true,
        'iso_639_1':'ja','size':1080,'published_at':'2026-12-05T00:00:00Z'},
      {'site':'Vimeo','key':'abcdefghij3','type':'Trailer','official':true},
    ], seasonConfirmed: true);
    expect(TrailerCandidate.rank(values, 'ja', now).first.asset.reference, 'abcdefghijk');
    expect(values.length, 2);
  });

  test('positive and negative cache have separate TTL and bounded references', () {
    var clock = now;
    final cache = TrailerCache(capacity: 2, clock: () => clock);
    cache.store('none', []);
    cache.store('anime', [official]);
    expect(cache.lookup('none'), isEmpty);
    clock = now.add(const Duration(minutes: 1));
    expect(cache.lookup('none'), isNull);
    expect(cache.lookup('anime'), [official]);
    cache.store('other', [official, fallback]);
    expect(cache.lookup('anime'), isNull);
    clock = clock.add(const Duration(hours: 24));
    expect(cache.lookup('other'), isNull);
  });

  group('resolver coordination', () {
    const profile = HomePerformanceProfile.balanced;
    final budget = profile.previewResolverBudget(Duration.zero);
    late Directory directory;
    setUpAll(() async {
      directory = await Directory.systemTemp.createTemp('trailer-search-');
      Hive.init(directory.path);
      JiruHubStorage.settings = await Hive.openBox('settings');
      await JiruHubStorage.settings.putAll({
        SettingKey.homeOnlineDiscovery: true,
        SettingKey.homeMetadata: true,
        SettingKey.homeTmdbArtwork: false,
        SettingKey.tmdbKey: '',
        SettingKey.language: 'ja',
      });
    });
    tearDownAll(() async {
      await Hive.close();
      await directory.delete(recursive: true);
    });

    test('a local recommendation with only a title finds the same trailer as detail', () async {
      const item = Featured(title: 'Hotaru no Yomeiri', overview: '', meta: [],
          backdrop: '', reason: '', match: null);
      await JiruHubStorage.settings.put('sameeri.discovery.v3.meta.title.hotarunoyomeiri', {
        'at': DateTime.now().millisecondsSinceEpoch,
        'data': {
          'id': 205909, 'idMal': 63293, 'isAdult': false, 'format': 'TV',
          'title': {'romaji': item.title},
          'trailer': {'site': 'youtube', 'id': 'a2345678901'},
        },
      });
      Future<TrailerAsset?> load(Featured? home) => resolveDetailTrailer(
        title:item.title, featured:home, embedding:true, budget:budget,
        current:()=>true, cancelToken:CancelToken(), providers:const [],
      );
      expect((await load(null))?.reference,'a2345678901');
      expect((await load(item))?.reference,'a2345678901');
      await JiruHubStorage.settings.put(SettingKey.homeMetadata, false);
      try {
        expect(await load(item), isNull);
      } finally {
        await JiruHubStorage.settings.put(SettingKey.homeMetadata, true);
      }
    });

    test('detail uses the preloaded AniList trailer before querying alternatives', () async {
      await JiruHubStorage.settings.put('sameeri.discovery.v3.meta.trailer.media.42', {
        'at': DateTime.now().millisecondsSinceEpoch,
        'data': {
          'id': 42, 'idMal': 84, 'isAdult': false, 'format': 'TV',
          'trailer': {'site': 'youtube', 'id': 'abcdefghijk'},
        },
      });
      var calls = 0;
      final asset = await resolveDetailTrailer(
        title: 'Example anime', aniListId: 42, budget: const Duration(seconds: 1),
        current: () => true, cancelToken: CancelToken(),
        providers: [FakeProvider(() async { calls++; return fallback.asset; })],
      );
      expect(asset?.reference, 'abcdefghijk');
      expect(asset?.provider, 'anilist');
      expect(calls, 0);
    });

    test('detail can still open a candidate when a slow provider reaches the deadline', () async {
      await JiruHubStorage.settings.put('sameeri.discovery.v3.meta.trailer.media.43', {
        'at': DateTime.now().millisecondsSinceEpoch,
        'data': {'id': 43, 'idMal': 86, 'isAdult': false, 'format': 'TV'},
      });
      final request = CancelToken();
      final slow = Completer<TrailerAsset?>();
      try {
        final asset = await resolveDetailTrailer(
          title: 'Example anime', aniListId: 43, budget: const Duration(milliseconds: 200),
          current: () => !request.isCancelled, cancelToken: request,
          providers: [FakeProvider(() async => fallback.asset), FakeProvider(() => slow.future)],
        );
        expect(asset?.reference, fallback.asset.reference);
        expect(request.isCancelled, isFalse);
      } finally {
        slow.complete(null);
      }
    });

    test('partial candidates arrive before the controller deadline', () {
      fakeAsync((time) {
        final slowResult = Completer<TrailerAsset?>();
        final token = CancelToken();
        final completion = Completer<List<TrailerCandidate>>();
        List<TrailerCandidate>? candidates;
        Object? error;
        var slowProviderStarted = false;
        completion.future.timeout(profile.previewResolveTimeout).then<void>(
          (result) { candidates = result; },
          onError: (Object failure) { error = failure; },
        );

        time.elapse(const Duration(milliseconds: 500));
        final remaining = profile.previewResolverBudget(time.elapsed);
        completion.complete(TrailerResolver.resolveCandidates(
          id: null,
          malId: 7,
          recommendation: true,
          budget: remaining,
          cancelToken: token,
          providers: [
            FakeProvider(() async => fallback.asset),
            FakeProvider(() {
              slowProviderStarted = true;
              return slowResult.future;
            }),
          ],
        ));

        try {
          const tick = Duration(milliseconds: 1);
          time.elapse(remaining - tick);
          expect(slowProviderStarted, isTrue);
          expect(candidates, isNull);
          expect(token.isCancelled, isFalse);

          time.elapse(tick);
          expect(time.elapsed, profile.previewResolveTimeout - HomePerformanceProfile.previewResolverMargin);
          expect(candidates?.map((candidate) => candidate.asset.reference),
            [fallback.asset.reference]);
          expect(token.isCancelled, isTrue);

          time.elapse(HomePerformanceProfile.previewResolverMargin);
          expect(error, isNull);
        } finally {
          slowResult.complete(null);
          time.flushMicrotasks();
        }
      });
    });

    test('browser uses the preloaded ID without querying providers', () async {
      var queried = false;
      final asset = await TrailerResolver.youtube(
        id: official.asset.reference,
        malId: null,
        recommendation: true,
        budget: budget,
        providers: [FakeProvider(() async {
          queried = true;
          return fallback.asset;
        })],
      );
      expect(asset?.reference, official.asset.reference);
      expect(asset?.provider, 'anilist');
      expect(queried, isFalse);
    });

    test('providers for one search run in parallel', () async {
      final release = Completer<void>();
      final bothStarted = Completer<void>();
      var started = 0;
      final provider = FakeProvider(() async {
        if (++started == 2) bothStarted.complete();
        await release.future;
        return fallback.asset;
      });
      final results = TrailerResolver.resolveCandidates(
        id: null, malId: 8, recommendation: true, budget: budget,
        providers: [provider, provider]);
      await bothStarted.future;
      release.complete();
      expect(await results, hasLength(1));
    });

    testWidgets('preloaded trailer starts while alternatives are pending', (tester) async {
      final isolation = PlaybackIsolation();
      final hosts = <FakeHost>[];
      final pending = Completer<List<TrailerAsset>>();
      CancelToken? searchToken;
      final media = FeaturedMediaController(
        isolation: isolation, circuit: PreviewCircuitBreaker(), cache: TrailerCache(),
        createSession: (_, __) {
          final host = FakeHost(autoConfirm: hosts.isNotEmpty);
          hosts.add(host);
          return PreviewSession(YouTubePreviewPlayer(host));
        },
      );
      final anime = Featured(
        title: 'Anime', overview: '', meta: const [], backdrop: '', reason: '',
        match: null, youtubeId: official.asset.reference, anilistId: 1,
      );
      media.selectAnime(anime, enabled: true, profile: profile, allowYouTube: true,
        resolveAlternatives: (token, _) {
          searchToken = token;
          return pending.future;
        });
      expect(searchToken, isNotNull);
      await tester.pump(profile.previewDelay - const Duration(milliseconds: 1));
      expect(hosts, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(hosts.single.calls, contains('load:${official.asset.reference}'));

      hosts.single.stream.add(const PreviewEvent.failure(
        TrailerError(TrailerErrorKind.playback, code: 101),
      ));
      await tester.pump();
      expect(media.state, FeaturedMediaState.resolving);
      expect(searchToken?.isCancelled, isFalse);
      pending.complete([official.asset, fallback.asset]);
      await tester.pump();
      await tester.pump();
      expect(hosts, hasLength(2));
      expect(hosts.first.calls.last, 'dispose');
      expect(hosts.last.calls, contains('load:${fallback.asset.reference}'));
      expect(media.state, FeaturedMediaState.playing);
      media.dispose();
      await tester.pump();
      isolation.dispose();
    });

    test('successive search groups do not overlap', () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var active = 0;
      var maxActive = 0;
      var calls = 0;
      final provider = FakeProvider(() async {
        active++;
        if (active > maxActive) maxActive = active;
        if (++calls == 1) { entered.complete(); await release.future; }
        active--;
        return fallback.asset;
      });
      final first = TrailerResolver.resolveCandidates(id: null, malId: 1,
        budget: budget, recommendation: true, providers: [provider]);
      await entered.future;
      final second = TrailerResolver.resolveCandidates(id: null, malId: 2,
        budget: budget, recommendation: true, providers: [provider]);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      release.complete();
      expect(await first, hasLength(1));
      expect(await second, hasLength(1));
      expect(maxActive, 1);
    });

    testWidgets('deadline includes queue wait and does not publish late candidates', (tester) async {
      final lateResult = Completer<TrailerAsset?>();
      final search = TrailerResolver.resolveCandidates(id: null, malId: 4,
        budget: budget, recommendation: true, providers: [FakeProvider(() => lateResult.future)]);
      await tester.pump();
      await tester.pump(budget);
      expect(await search, isEmpty);
      lateResult.complete(fallback.asset);
      await tester.pump();
    });

    test('inactive selection cannot publish a result', () async {
      var current = true;
      final values = await TrailerResolver.resolveCandidates(id: null, malId: 3,
        budget: budget, recommendation: true, stillCurrent: () => current,
        providers: [FakeProvider(() async { current = false; return fallback.asset; })]);
      expect(values, isEmpty);
    });
  });
}
