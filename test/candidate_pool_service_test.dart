import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/data/providers/anime_discovery.dart';
import 'package:jiruhub/data/services/candidate_pool_service.dart';
import 'package:jiruhub/data/services/discovery_cache_policy.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/models/recommendation_config.dart';

Map<String, Object?> anime(
  int id, {
  String title = 'Fixture',
  int year = 2020,
  int episodes = 12,
}) => {
  'id': id,
  'isAdult': false,
  'title': {'romaji': '$title $id'},
  'synonyms': [title],
  'seasonYear': year,
  'episodes': episodes,
};

Map<String, Object?> page(Iterable<int> ids) => {
  'media': [
    for (final id in ids) {'id': id},
  ],
};

void main() {
  test(
    'affinity requests favor specific tags with a broad genre and stay bounded',
    () {
      final selected = CandidatePoolService.affinityQueries({
        'genre:Fantasy': 30,
        'genre:Action': 20,
        'tag:Found Family': 15,
        'tag:Time Travel': 14,
        'tag:Robots': 13,
        'format:TV': 100,
        'tag:Disliked': -10,
        'tag:Invalid': double.nan,
      });
      expect(selected, [
        (kind: 'tag', value: 'Found Family'),
        (kind: 'tag', value: 'Time Travel'),
        (kind: 'genre', value: 'Fantasy'),
      ]);
      expect(
        CandidatePoolService.affinityQueries({'genre:Action': 2}, limit: 0),
        isEmpty,
      );
    },
  );

  test(
    'interleaving keeps every origin before a large community list fills the cap',
    () {
      final mixed = CandidatePoolService.interleave(
        [
          [1, 2, 3, 4, 5, 6],
          [10, 11, 12],
          [20, 21],
          [30, 31],
        ],
        limit: 6,
        exclude: {1},
      );
      expect(mixed, [10, 20, 30, 2, 11, 21]);
    },
  );

  test(
    'pool keys include selected traits, page, adult policy and quality configuration',
    () {
      String key({
        Map<String, double> traits = const {},
        int rotation = 0,
        bool adult = false,
        RecommendationConfig config = const RecommendationConfig(),
      }) => CandidatePoolService.cacheKey(
        [2, 1],
        adultAllowed: adult,
        affinityTraits: traits,
        rotation: rotation,
        config: config,
      );
      expect(key(), CandidatePoolService.cacheKey([1, 2], adultAllowed: false));
      expect(key(traits: {'tag:Robots': 2}), isNot(key()));
      expect(key(rotation: 1), isNot(key()));
      expect(key(rotation: 3), key());
      expect(key(adult: true), isNot(key()));
      expect(
        key(config: const RecommendationConfig(minimumCandidateScore: 70)),
        isNot(key()),
      );
    },
  );

  test(
    'queries include affinity niches and all statuses; hydration preserves fair order',
    () async {
      final requests =
          <({String stage, String query, Map<String, dynamic> variables})>[];
      final writes = <Map<Object?, Object?>>[];
      final service = CandidatePoolService(
        allowed: () => true,
        rankingFields: 'id isAdult',
        readCache: (_) async => null,
        writeCache: (_, value, __) async {
          writes.add(value);
        },
        query: (stage, query, variables, token) async {
          requests.add((stage: stage, query: query, variables: variables));
          switch (stage) {
            case 'pool-public-ids':
              return {
                'trending': page([1, 2]),
                'popular': page([31, 32]),
              };
            case 'pool-related-ids':
              return {
                'related': {
                  'media': [
                    {
                      'id': 99,
                      'recommendations': {
                        'nodes': [
                          {
                            'rating': 20,
                            'mediaRecommendation': {'id': 21, 'isAdult': false},
                          },
                          {
                            'rating': 10,
                            'mediaRecommendation': {'id': 22, 'isAdult': false},
                          },
                        ],
                      },
                    },
                  ],
                },
              };
            case 'pool-affinity-ids':
              return {
                'a0': page([41, 42]),
                'a1': page([51, 52]),
                'a2': page([61, 62]),
              };
            case 'pool-details':
              return {
                'Page': {
                  'media': (variables['ids'] as List).reversed
                      .map((id) => anime(id as int))
                      .toList(),
                },
              };
          }
          throw StateError(stage);
        },
      );
      final result = await service.load(
        [99],
        adultAllowed: false,
        token: CancelToken(),
        rotation: 1,
        affinityTraits: {'tag:A': 4, 'tag:B': 3, 'genre:C': 2},
        config: const RecommendationConfig(maxRankedCandidates: 6),
      );
      expect(result.media.map((row) => row['id']), [41, 21, 51, 1, 61, 31]);
      expect(result.links, {
        21: {99: 20},
      });
      final affinity = requests.singleWhere(
        (r) => r.stage == 'pool-affinity-ids',
      );
      expect(affinity.query, contains('tag_in:'));
      expect(affinity.query, contains('genre_in:'));
      expect(affinity.query, contains('averageScore_greater:'));
      expect(affinity.query, contains('sort:SCORE_DESC'));
      expect(affinity.variables['score'], 59);
      expect(affinity.variables['page'], 2);
      final public = requests.singleWhere((r) => r.stage == 'pool-public-ids');
      expect(public.query, isNot(contains('status:RELEASING')));
      expect(public.variables['page'], 2);
      expect((writes.single['data'] as Map<Object?, Object?>)['partial'], isFalse);
    },
  );

  test(
    'fresh pool survives a disk-cache restart without issuing a request',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'candidate-pool-',
      );
      Hive.init(directory.path);
      LazyBox<dynamic>? box;
      try {
        box = await Hive.openLazyBox('pool');
        var disk = DiscoveryResponseCache(box);
        var requests = 0;
        CandidatePoolService service() => CandidatePoolService(
          allowed: () => true,
          rankingFields: 'id isAdult',
          readCache: (key) => disk.read(key, DateTime.now()),
          writeCache: (key, value, token) async {
            await disk.put(
              key,
              value,
              const Duration(days: 1),
              allowed: () => !token.isCancelled,
            );
          },
          query: (stage, query, variables, token) async {
            requests++;
            if (stage == 'pool-public-ids')
              return {
                'trending': page([1]),
                'popular': page([2]),
              };
            if (stage == 'pool-details')
              return {
                'Page': {
                  'media': [anime(1), anime(2)],
                },
              };
            if (stage == 'pool-related-ids')
              return {'related': {'media': [{
                'id': 99,
                'recommendations': {'nodes': [{
                  'rating': 8,
                  'mediaRecommendation': {'id': 1, 'isAdult': false},
                }]},
              }]}};
            throw StateError(stage);
          },
        );
        final first = await service().load(
          [99],
          adultAllowed: false,
          token: CancelToken(),
        );
        expect(first.media, hasLength(2));
        final calls = requests;
        await box.close();
        box = await Hive.openLazyBox('pool');
        disk = DiscoveryResponseCache(box);
        final restarted = service();
        final cached = await restarted.load(
          [99],
          adultAllowed: false,
          token: CancelToken(),
        );
        expect(cached.media, first.media);
        expect(cached.links, {1: {99: 8}});
        expect(requests, calls);
        expect(restarted.cachedMedia, hasLength(2));
        await disk.clearScope(true);
        restarted.clear();
        expect(restarted.cachedMedia, isEmpty);
      } finally {
        if (box?.isOpen == true) await box!.close();
        await Hive.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'revoked permission drops in-flight results and prevents disk writes',
    () async {
      var allowed = true;
      var writes = 0;
      final pending = Completer<Map<Object?, Object?>?>();
      final started = Completer<void>();
      final token = CancelToken();
      final service = CandidatePoolService(
        allowed: () => allowed,
        rankingFields: 'id isAdult',
        readCache: (_) async => null,
        writeCache: (_, __, ___) async {
          writes++;
        },
        query: (_, __, ___, ____) {
          started.complete();
          return pending.future;
        },
      );
      final future = service.load([], adultAllowed: false, token: token);
      await started.future;
      allowed = false;
      token.cancel();
      service.clear();
      pending.complete({
        'trending': page([1]),
        'popular': page([2]),
      });
      expect((await future).media, isEmpty);
      expect(writes, 0);
      expect(service.cachedMedia, isEmpty);
    },
  );

  test(
    'an outage retains usable cached metadata without extending its age',
    () async {
      final now = DateTime.now();
      final saved = {
        'at': now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        'data': {
          'media': [anime(1)],
          'links': <String, Object?>{},
          'partial': false,
        },
      };
      var writes = 0;
      final service = CandidatePoolService(
        allowed: () => true,
        clock: () => now,
        rankingFields: 'id isAdult',
        readCache: (_) async => saved,
        writeCache: (_, __, ___) async {
          writes++;
        },
        query: (stage, _, __, ___) async {
          if (stage == 'pool-public-ids')
            return {
              'trending': page([1]),
              'popular': page([]),
            };
          throw StateError('unavailable');
        },
      );
      expect(
        (await service.load(
          [],
          adultAllowed: false,
          token: CancelToken(),
        )).media.single['id'],
        1,
      );
      expect(writes, 0);
      expect(
        DiscoveryCachePolicy.usable(saved, 'candidate.pool.v2.fixture', now),
        isFalse,
      );
      expect(
        DiscoveryCachePolicy.usable(
          saved,
          'candidate.pool.v2.fixture',
          now,
          stale: true,
        ),
        isTrue,
      );
    },
  );

  test(
    'public title candidates are disambiguated by year and episode evidence each time',
    () {
      final first = anime(1, title: 'Historia en español');
      final second = anime(
        2,
        title: 'Historia en español',
        year: 2021,
        episodes: 24,
      );
      final rows = [first, second];
      expect(
        AnimeDiscovery.resolveRecommendationTitle(rows, 'Historia en español'),
        isNull,
      );
      expect(
        AnimeDiscovery.resolveRecommendationTitle(
          rows,
          'Historia en español',
          episodeCounts: {12},
        )?['id'],
        1,
      );
      expect(
        AnimeDiscovery.resolveRecommendationTitle(
          rows,
          'Historia en español',
          episodeCounts: {24},
        )?['id'],
        2,
      );
      expect(
        AnimeDiscovery.resolveRecommendationTitle(
          rows,
          'Historia en español (2021)',
        )?['id'],
        2,
      );
      expect(
        AnimeDiscovery.resolveRecommendationTitle(
          rows,
          'Historia en español (2022)',
          aliases: ['Historia en español'],
          episodeCounts: {12},
        ),
        isNull,
      );
      expect(
        AnimeDiscovery.resolveRecommendationTitle(
          rows,
          'Unrelated',
          episodeCounts: {12},
        ),
        isNull,
      );
    },
  );

  test(
    'resolved aliases accept repeated records but never two distinct matching IDs',
    () {
      final original = anime(1, title: 'Translated title');
      expect(
        AnimeDiscovery.resolveRecommendationTitle(
          [original, original],
          'Source label',
          aliases: ['Translated title'],
          episodeCounts: {12},
        )?['id'],
        1,
      );
      expect(
        AnimeDiscovery.resolveRecommendationTitle(
          [original, anime(2, title: 'Translated title')],
          'Source label',
          aliases: ['Translated title'],
          episodeCounts: {12},
        ),
        isNull,
      );
    },
  );
}
