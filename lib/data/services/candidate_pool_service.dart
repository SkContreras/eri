import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:jiruhub/data/services/discovery_cache_policy.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/models/catalog_media.dart';
import 'package:jiruhub/models/recommendation_config.dart';

typedef CandidatePool = ({List<CatalogMedia> media, Map<int, Map<int, int>> links});
typedef CandidateQuery =
    Future<Map<Object?, Object?>?> Function(
      String stage,
      String query,
      Map<String, dynamic> variables,
      CancelToken token,
    );
typedef CandidateCacheWrite =
    Future<void> Function(String key, Map<Object?, Object?> value, CancelToken token);

/// Retrieves candidate metadata; taste ranking is deliberately a separate step.
/// The injected transport and cache make retries, expiry and permission changes
/// testable without a widget or a live AniList account.
class CandidatePoolService {
  CandidatePoolService({
    required this.query,
    required this.readCache,
    required this.writeCache,
    required this.allowed,
    required this.rankingFields,
    this.onChanged,
    this.onDiagnostic,
    DateTime Function()? clock,
    this.budget = const Duration(seconds: 15),
  }) : clock = clock ?? DateTime.now;

  final CandidateQuery query;
  final Future<Map<Object?, Object?>?> Function(String) readCache;
  final CandidateCacheWrite writeCache;
  final bool Function() allowed;
  final String rankingFields;
  final void Function()? onChanged;
  final void Function(String)? onDiagnostic;
  final DateTime Function() clock;
  final Duration budget;
  static const batchSize = 20;
  static const empty = (media: <CatalogMedia>[], links: <int, Map<int, int>>{});
  final _memory = <String, Map<Object?, Object?>>{};
  final _flights = CacheSingleFlight<(String, CancelToken), CandidatePool>();
  int _epoch = 0;

  void clear() {
    _epoch++;
    _memory.clear();
  }

  Iterable<CatalogMedia> get cachedMedia sync* {
    if (!allowed()) return;
    for (final entry in _memory.entries) {
      if (DiscoveryCachePolicy.usable(
        entry.value,
        _suffix(entry.key),
        clock(),
      )) {
        yield* _decode(entry.value['data'], adultAllowed: true).media;
      }
    }
  }

  /// Two specific tags and one broad genre cover distinct neighborhoods. If a
  /// profile has only one kind of feature, fill the remaining bounded slots.
  static List<({String kind, String value})> affinityQueries(
    Map<String, double> traits, {
    int limit = 3,
  }) {
    final ordered =
        traits.entries
            .where(
              (entry) =>
                  entry.value.isFinite &&
                  entry.value > 0 &&
                  (entry.key.startsWith('tag:') ||
                      entry.key.startsWith('genre:')) &&
                  entry.key.split(':').skip(1).join(':').trim().isNotEmpty &&
                  entry.key.length <= 100,
            )
            .toList()
          ..sort((a, b) {
            final order = b.value.compareTo(a.value);
            return order != 0 ? order : a.key.compareTo(b.key);
          });
    final picked = <String>{};
    for (final entry
        in ordered.where((e) => e.key.startsWith('tag:')).take(2)) {
      picked.add(entry.key);
    }
    for (final entry
        in ordered.where((e) => e.key.startsWith('genre:')).take(1)) {
      picked.add(entry.key);
    }
    picked.addAll(ordered.map((e) => e.key));
    return picked
        .take(limit.clamp(0, 3))
        .map(
          (key) => (
            kind: key.substring(0, key.indexOf(':')),
            value: key.substring(key.indexOf(':') + 1),
          ),
        )
        .toList(growable: false);
  }

  static int _page(int rotation) => 1 + rotation.abs() % 3;
  static String _suffix(String key) =>
      key.substring('sameeri.discovery.v3.rec.'.length);

  static String cacheKey(
    Iterable<int> seedIds, {
    required bool adultAllowed,
    Map<String, double> affinityTraits = const {},
    int rotation = 0,
    RecommendationConfig config = const RecommendationConfig(),
  }) {
    final ids =
        seedIds
            .where((id) => id > 0)
            .toSet()
            .take(config.representativeSeedLimit.clamp(0, 5))
            .toList()
          ..sort();
    final affinities = affinityQueries(
      affinityTraits,
      limit: config.affinityPoolLimit,
    );
    final payload = jsonEncode([
      2,
      adultAllowed,
      ids,
      _page(rotation),
      config.minimumCandidateScore,
      config.maxRankedCandidates,
      affinities.map((e) => [e.kind, e.value]).toList(),
    ]);
    return 'sameeri.discovery.v3.rec.candidate.pool.v2.'
        '${sha256.convert(utf8.encode(payload))}';
  }

  Future<CandidatePool> load(
    Iterable<int> seedIds, {
    required bool adultAllowed,
    required CancelToken token,
    bool refresh = false,
    Map<String, double> affinityTraits = const {},
    int rotation = 0,
    RecommendationConfig config = const RecommendationConfig(),
  }) async {
    final epoch = _epoch;
    bool active() => allowed() && !token.isCancelled && epoch == _epoch;
    if (!active()) return empty;
    final ids = seedIds
        .where((id) => id > 0)
        .toSet()
        .take(config.representativeSeedLimit.clamp(0, 5))
        .toList();
    final key = cacheKey(
      ids,
      adultAllowed: adultAllowed,
      affinityTraits: affinityTraits,
      rotation: rotation,
      config: config,
    );
    Map<Object?, Object?>? saved = _memory[key];
    if (saved == null) {
      try {
        saved = await readCache(key);
      } catch (_) {
        /* Disposable cache. */
      }
    }
    if (!active()) return empty;
    final suffix = _suffix(key);
    final stale =
        saved != null &&
            DiscoveryCachePolicy.usable(saved, suffix, clock(), stale: true)
        ? _decode(saved['data'], adultAllowed: adultAllowed)
        : empty;
    if (!refresh &&
        saved != null &&
        stale.media.isNotEmpty &&
        DiscoveryCachePolicy.usable(saved, suffix, clock())) {
      _remember(key, saved);
      return stale;
    }
    return _flights.run((key, token), () async {
      final stopwatch = Stopwatch()..start();
      bool withinBudget() => active() && stopwatch.elapsed < budget;
      final filter = adultAllowed ? '' : ',isAdult:false';
      final links = <int, Map<int, int>>{};
      final media = <int, CatalogMedia>{};
      var failed = false;
      Future<Map<Object?, Object?>?> request(
        String stage,
        String text,
        Map<String, dynamic> variables,
      ) async {
        if (!withinBudget()) {
          failed = true;
          return null;
        }
        try {
          final data = await query(
            stage,
            text,
            variables,
            token,
          ).timeout(budget - stopwatch.elapsed);
          if (!withinBudget() || data == null) {
            failed = true;
            return null;
          }
          return data;
        } catch (_) {
          failed = true;
          return null;
        }
      }

      List<CatalogMedia> rows(Map<Object?, Object?>? data, String name) {
        final section = data?[name];
        final values = section is Map ? section['media'] : null;
        if (values is! List) {
          failed = true;
          return [];
        }
        return values.whereType<CatalogMedia>().toList();
      }

      try {
        final affinities = affinityQueries(
          affinityTraits,
          limit: config.affinityPoolLimit,
        );
        final declarations = <String>[r'$page:Int!', r'$score:Int!'];
        final affinitySections = <String>[];
        final affinityVariables = <String, dynamic>{
          'page': _page(rotation),
          'score': (config.minimumCandidateScore - 1).clamp(0, 99),
        };
        for (var i = 0; i < affinities.length; i++) {
          declarations.add('\$a$i:[String!]');
          affinityVariables['a$i'] = [affinities[i].value];
          affinitySections.add(
            'a$i:Page(page:\$page,perPage:20){media('
            'type:ANIME,${affinities[i].kind}_in:\$a$i,'
            'averageScore_greater:\$score,sort:SCORE_DESC$filter){id}}',
          );
        }
        final responses = await Future.wait([
          request(
            'pool-public-ids',
            r'query($page:Int!){trending:Page(page:$page,perPage:35){media('
                'type:ANIME,sort:TRENDING_DESC$filter){id}}'
                r'popular:Page(page:$page,perPage:25){media('
                'type:ANIME,sort:POPULARITY_DESC$filter){id}}}',
            {'page': _page(rotation)},
          ),
          if (ids.isNotEmpty)
            request(
              'pool-related-ids',
              r'query($ids:[Int!]){related:Page(page:1,perPage:5){media('
                  r'type:ANIME,id_in:$ids){id recommendations(page:1,perPage:12,'
                  'sort:RATING_DESC){nodes{rating mediaRecommendation{id isAdult}}}}}}',
              {'ids': ids},
            ),
          if (affinities.isNotEmpty)
            request(
              'pool-affinity-ids',
              'query(${declarations.join(',')}){${affinitySections.join(' ')}}',
              affinityVariables,
            ),
        ]);
        if (!active()) return empty;
        final related = <int>[];
        if (ids.isNotEmpty) {
          for (final seed in rows(responses[1], 'related')) {
            final seedId = seed['id'];
            final recommendations = seed['recommendations'];
            final nodes = recommendations is Map
                ? recommendations['nodes']
                : null;
            if (seedId is! int || !ids.contains(seedId) || nodes is! List)
              continue;
            for (final node in nodes.whereType<Map<Object?, Object?>>()) {
              final target = node['mediaRecommendation'];
              final id = target is Map ? target['id'] : null;
              if (target is! Map ||
                  id is! int ||
                  id <= 0 ||
                  (!adultAllowed && target['isAdult'] != false))
                continue;
              related.add(id);
              final rating = node['rating'];
              if (rating is int && rating > 0)
                (links[id] ??= {})[seedId] = rating;
            }
          }
        }
        List<int> idsFrom(List<CatalogMedia> items) => items
            .map((item) => item['id'])
            .whereType<int>()
            .where((id) => id > 0)
            .toList();
        final affinityPools = <List<int>>[
          for (var i = 0; i < affinities.length; i++)
            idsFrom(rows(responses.last, 'a$i')),
        ];
        final origins = <List<int>>[
          if (affinityPools.isNotEmpty) affinityPools.first,
          related,
          if (affinityPools.length > 1) affinityPools[1],
          idsFrom(rows(responses.first, 'trending')),
          if (affinityPools.length > 2) affinityPools[2],
          idsFrom(rows(responses.first, 'popular')),
        ];
        final ordered = interleave(
          origins,
          limit: config.maxRankedCandidates.clamp(1, 300),
          exclude: ids.toSet(),
        );
        final candidateIds = ordered.toSet();
        for (
          var start = 0;
          start < ordered.length && withinBudget();
          start += 2 * batchSize
        ) {
          final batches = await Future.wait([
            for (
              var offset = start;
              offset < ordered.length && offset < start + 2 * batchSize;
              offset += batchSize
            )
              request(
                'pool-details',
                r'query($ids:[Int!]){Page(page:1,perPage:20){media(type:ANIME,'
                    'id_in:\$ids$filter){$rankingFields}}}',
                {'ids': ordered.skip(offset).take(batchSize).toList()},
              ),
          ]);
          for (final batch in batches) {
            for (final row in rows(batch, 'Page')) {
              final id = row['id'];
              if (id is int &&
                  candidateIds.contains(id) &&
                  (adultAllowed || row['isAdult'] == false))
                media[id] = row;
            }
          }
        }
        if (!active()) return empty;
        if (!withinBudget()) failed = true;
        final freshCount = media.length;
        if (failed) {
          for (final item in stale.media) {
            media.putIfAbsent(item['id'] as int, () => item);
          }
          for (final entry in stale.links.entries) {
            links.putIfAbsent(entry.key, () => entry.value);
          }
          onDiagnostic?.call('degraded:${media.length}');
        }
        // Hydration can finish out of order. Restore the fair acquisition order.
        final items =
            <CatalogMedia>[
                  for (final id in ordered)
                    if (media.containsKey(id)) media.remove(id)!,
                  ...media.values,
                ]
                .take(config.maxRankedCandidates.clamp(1, 300))
                .toList(growable: false);
        final kept = items.map((item) => item['id']).toSet();
        links.removeWhere((id, _) => !kept.contains(id));
        final result = (media: items, links: links);
        if (items.isNotEmpty && active()) {
          // A complete outage must not re-date stale results indefinitely.
          if (freshCount > 0) {
            final saved = {
              'at': clock().millisecondsSinceEpoch,
              'data': {
                'media': items,
                'links': {
                  for (final entry in links.entries)
                    entry.key.toString(): {
                      for (final seed in entry.value.entries)
                        seed.key.toString(): seed.value,
                    },
                },
                'partial': failed,
              },
            };
            _remember(key, saved);
            try {
              await writeCache(key, saved, token);
            } catch (_) {
              /* Cache is optional. */
            }
            if (active()) onChanged?.call();
          }
        }
        return active() ? result : empty;
      } finally {
        stopwatch.stop();
      }
    });
  }

  static List<int> interleave(
    Iterable<List<int>> origins, {
    required int limit,
    Set<int> exclude = const {},
  }) {
    final pools = origins.toList();
    final result = <int>{};
    final length = pools.fold<int>(0, (n, pool) => math.max(n, pool.length));
    for (var i = 0; i < length && result.length < limit; i++) {
      for (final pool in pools) {
        if (i < pool.length && pool[i] > 0 && !exclude.contains(pool[i])) {
          result.add(pool[i]);
        }
        if (result.length == limit) break;
      }
    }
    return result.toList();
  }

  void _remember(String key, Map<Object?, Object?> saved) {
    _memory.remove(key);
    _memory[key] = saved;
    while (_memory.length > 6) {
      _memory.remove(_memory.keys.first);
    }
  }

  static CandidatePool _decode(Object? data, {required bool adultAllowed}) {
    if (data is! Map || data['media'] is! List) return empty;
    final media = <int, CatalogMedia>{};
    for (final item in (data['media'] as List).whereType<CatalogMedia>()) {
      final id = item['id'];
      if (id is int && id > 0 && (adultAllowed || item['isAdult'] == false)) {
        media[id] = item;
      }
    }
    final links = <int, Map<int, int>>{};
    final raw = data['links'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final id = int.tryParse(entry.key.toString());
        if (id == null || !media.containsKey(id) || entry.value is! Map)
          continue;
        for (final seed in (entry.value as Map).entries) {
          final source = int.tryParse(seed.key.toString());
          final rating = seed.value;
          if (source != null &&
              source > 0 &&
              rating is int &&
              rating > 0) {
            (links[id] ??= {})[source] = rating;
          }
        }
      }
    }
    return (media: media.values.toList(), links: links);
  }
}
