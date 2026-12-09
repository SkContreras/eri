import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/data/services/featured_session.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';

typedef HomeCatalogData = ({List<Map<dynamic, dynamic>> recent, List<Map<dynamic, dynamic>> trending, bool stale});

class AnimeDiscovery {
  static final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 8),
  ));
  static final catalogChanges = ValueNotifier<int>(0);
  static CancelToken _recommendToken = CancelToken();
  static CancelToken _metadataToken = CancelToken();
  static bool get enabled =>
      JiruHubStorage.getSetting(SettingKey.homeOnlineDiscovery) == true;
  static bool get metadataEnabled =>
      JiruHubStorage.getSetting(SettingKey.homeMetadata) == true;
  static bool get autoplay =>
      JiruHubStorage.getSetting(SettingKey.homeAutoplay) == true;

  static bool _allowed(bool recommendation) =>
      recommendation ? enabled : metadataEnabled;
  static CancelToken _token(bool recommendation) =>
      recommendation ? _recommendToken : _metadataToken;

  static Future<void> setEnabled(bool value) =>
      _setPermission(value, recommendation: true);
  static Future<void> setMetadataEnabled(bool value) =>
      _setPermission(value, recommendation: false);

  static Future<void> _setPermission(bool value,
      {required bool recommendation}) async {
    final key = recommendation ? SettingKey.homeOnlineDiscovery : SettingKey.homeMetadata;
    final write = JiruHubStorage.setSetting(key, value);
    if (!value) {
      TmdbTrailerProvider.clear();
      _token(recommendation).cancel('Permission disabled');
      if (recommendation) {
        FeaturedSession.shared.clear();
        _recommendationPools.clear();
        catalogChanges.value++;
        _recommendToken = CancelToken();
      } else {
        _metadataToken = CancelToken();
      }
      final box = JiruHubStorage.settings;
      final prefix = recommendation ? 'sameeri.discovery.v2.rec.' : 'sameeri.discovery.v2.meta.';
      final keys = box.keys.whereType<String>().where((k) =>
          k.startsWith(prefix) || k.startsWith(prefix.replaceFirst('.v2.', '.v3.')) || k.startsWith('sameeri.discovery.v1.')).toList();
      await box.deleteAll(keys);
      if (recommendation) {
        await box.delete(SettingKey.homeLastRecommendation);
        await box.delete(SettingKey.homeRecommendationHistory);
        await box.delete(SettingKey.homePlaybackTaste);
      }
    }
    await write;
  }

  static const _fields = r'''
    id idMal isAdult genres bannerImage episodes seasonYear description(asHtml: false)
    averageScore format status duration popularity synonyms
    tags { name rank isAdult isMediaSpoiler isGeneralSpoiler }
    relations { edges { relationType node { id type } } }
    coverImage { large }
    title { romaji english native userPreferred }
    trailer { id site }
  ''';
  static const _rankingFields = '$_fields stats { scoreDistribution { amount } }';
  static final _youtube = RegExp(r'^[A-Za-z0-9_-]{11}$');

  static String normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '');

  static List<String> titles(Map m) {
    final t = m['title'];
    return <String>{if (t is Map) ...t.values.whereType<String>(),
      ...(m['synonyms'] is List ? (m['synonyms'] as List).whereType<String>() : <String>[])}
      .where((title) => title.trim().isNotEmpty).toList();
  }

  static List<String> genres(Map m) =>
      (m['genres'] as List? ?? []).whereType<String>().toSet().toList();

  /// Null means the relations were not supplied; never assume first season.
  static bool? hasAnimePrequel(Map m) {
    final relations = m['relations'];
    final edges = relations is Map ? relations['edges'] : null;
    if (edges is! List) return null;
    return edges.whereType<Map>().any((edge) =>
      edge['relationType'] == 'PREQUEL' &&
      edge['node'] is Map && edge['node']['type'] == 'ANIME');
  }

  static String? trailer(Map m) {
    final t = m['trailer'];
    if (t is! Map || t['site'] != 'youtube') return null;
    final id = t['id'];
    return id is String && _youtube.hasMatch(id) ? id : null;
  }

  static Future<dynamic> _cached(String key, Future<dynamic> Function(CancelToken) load, {
    required bool recommendation,
    Duration ttl = const Duration(hours: 24),
    bool refresh = false,
    void Function()? onStale,
  }) async {
    if (!_allowed(recommendation)) return null;
    final token = _token(recommendation);
    final box = JiruHubStorage.settings;
    final k = 'sameeri.discovery.v3.${recommendation ? 'rec' : 'meta'}.$key';
    final saved = box.get(k);
    if (!refresh && saved is Map && saved['at'] is int &&
        DateTime.now().millisecondsSinceEpoch - (saved['at'] as int) <
            ttl.inMilliseconds) {
      return saved['data'];
    }
    try {
      final data = await load(token);
      if (!_allowed(recommendation) || token.isCancelled) return null;
      await box.put(k, {'at': DateTime.now().millisecondsSinceEpoch, 'data': data});
      if (recommendation && key.startsWith('home.catalog.')) catalogChanges.value++;
      return data;
    } catch (_) {
      if (!_allowed(recommendation) || token.isCancelled || saved is! Map) return null;
      onStale?.call();
      return saved['data'];
    }
  }

  static Future<Map?> _query(String query, Map<String, dynamic> variables, CancelToken token) async {
    if (token.isCancelled) return null;
    final response = await TrailerProviderBackoff.shared.request(PreviewDiagnosticProvider.anilist,
      () => _dio.post('https://graphql.anilist.co',
        cancelToken: token, data: {'query': query, 'variables': variables}));
    final body = response.data;
    if (body is! Map || body['errors'] != null) throw StateError('AniList request failed');
    return body['data'] as Map?;
  }

  // Only exact normalized title matches are accepted to avoid unrelated metadata.
  static Future<Map?> lookup(String title, {bool recommendation = true}) async {
    final data = await _cached('title.${normalize(title)}', (token) async {
      final r = await _query(
        r'query($q:String){Page(page:1,perPage:8){media(search:$q,type:ANIME,isAdult:false){'
        + _fields + '}}}', {'q': title}, token);
      final list = r?['Page']?['media'] as List? ?? [];
      final matches = list.whereType<Map>().where((m) => m['isAdult'] == false &&
          titles(m).any((t) => normalize(t) == normalize(title))).toList();
      return matches.length == 1 ? matches.single : null;
    }, recommendation: recommendation);
    return data is Map ? data : null;
  }

  static Future<String?> trailerFor(Map m, {bool recommendation = true}) async {
    if (!_allowed(recommendation)) return null;
    final direct = trailer(m);
    if (direct != null) return direct;
    final mal = m['idMal'];
    if (mal is! int) return null;
    final value = await _cached('trailer.$mal', (token) async {
      if (!_allowed(recommendation) || token.isCancelled) return null;
      final r = await TrailerProviderBackoff.shared.request(PreviewDiagnosticProvider.jikan,
        () => _dio.get('https://api.jikan.moe/v4/anime/$mal', cancelToken: token));
      final id = r.data['data']?['trailer']?['youtube_id'];
      return id is String && _youtube.hasMatch(id) ? id : null;
    }, recommendation: recommendation);
    return value is String && _youtube.hasMatch(value) ? value : null;
  }

  static Future<List<Map>> popular() async {
    final data = await _cached('popular', (token) async {
      final r = await _query(
        '{Page(page:1,perPage:35){media(type:ANIME,isAdult:false,sort:POPULARITY_DESC){'
        + _fields + '}}}', <String, dynamic>{}, token);
      return r?['Page']?['media'] ?? [];
    }, recommendation: true);
    return data is List ? data.whereType<Map>().where((m) => m['isAdult'] == false).toList() : [];
  }

  // Search several genre-specific pools, not just the global popularity chart.
  static const homeCatalogTtl = Duration(hours: 1);
  static const homeReleaseWindow = Duration(days: 90);

  /// Public catalog queries send dates only and use the existing online permission.
  static Future<HomeCatalogData?> homeCatalog({bool refresh = false}) async {
    var stale = false;
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final after = today.subtract(homeReleaseWindow);
    int dateKey(DateTime day) => day.year * 10000 + day.month * 100 + day.day;
    final lower = dateKey(after);
    final upper = dateKey(today.add(const Duration(days: 1)));

    final data = await _cached('home.catalog.v1', (token) async {
      final result = await _query(
        r'query($after:FuzzyDateInt!,$before:FuzzyDateInt!){'
        r'recent:Page(page:1,perPage:20){media(type:ANIME,isAdult:false,'
        r'startDate_greater:$after,startDate_lesser:$before,sort:START_DATE_DESC){'
        'startDate{year month day} ' + _fields + '}}'
        'trending:Page(page:1,perPage:30){media(type:ANIME,isAdult:false,status:RELEASING,sort:TRENDING_DESC){'
        + _fields + '}}}',
        {'after': lower, 'before': upper}, token);
      final recent = result?['recent'];
      final trending = result?['trending'];
      if (recent is! Map || recent['media'] is! List ||
          trending is! Map || trending['media'] is! List) {
        throw StateError('Invalid AniList catalog');
      }
      return {'recent': recent['media'], 'trending': trending['media']};
    }, recommendation: true, ttl: homeCatalogTtl, refresh: refresh, onStale: () => stale = true);

    if (!enabled || data is! Map || data['recent'] is! List || data['trending'] is! List) return null;

    final seen = <int>{};
    List<Map> select(Object? source, {required bool dated}) {
      if (source is! List) return [];
      final items = <Map>[];
      for (final item in source.whereType<Map>()) {
        final id = item['id'];
        if (id is! int || id <= 0 || item['isAdult'] != false || titles(item).isEmpty) continue;
        if (dated) {
          final key = _releaseDateKey(item['startDate']);
          if (key == null || key <= lower || key >= upper) continue;
        }
        if (seen.add(id)) items.add(item);
        if (items.length == 12) break;
      }
      return items;
    }

    final recent = select(data['recent'], dated: true);
    return (recent: recent, trending: select(data['trending'], dated: false), stale: stale);
  }

  /// Reuse metadata fetched with the Home discovery permission. New title
  /// requests use the separate, explicit Discover metadata permission.
  static Iterable<Map<dynamic, dynamic>> get cachedCatalogMedia sync* {
    if (!enabled) return;
    final saved = JiruHubStorage.settings.get('sameeri.discovery.v3.rec.home.catalog.v1');
    final catalog = saved is Map ? saved['data'] : null;
    if (catalog is Map) {
      for (final rows in [catalog['recent'], catalog['trending']]) {
        if (rows is List) yield* rows.whereType<Map<dynamic, dynamic>>();
      }
    }
    for (final pool in _recommendationPools.values) {
      if (DateTime.now().isBefore(pool.expires)) yield* pool.media;
    }
  }

  static bool get discoverMetadataEnabled =>
      JiruHubStorage.getSetting(SettingKey.discoverOnlineMetadata) == true;

  /// Small, separately authorized batches of public anime titles. Unlike
  /// lookup(), retain all candidate IDs so ambiguity can be checked locally.
  /// Never send extension URLs, credentials, history, or the raw search query.
  static Future<List<Map<dynamic, dynamic>>> discoverMetadataCandidates(
      List<String> titles, CancelToken token) async {
    if (!discoverMetadataEnabled || token.isCancelled) return [];
    final queries = titles.where((title) => title.trim().isNotEmpty && title.length <= 200)
        .toSet().take(4).toList();
    if (queries.isEmpty) return [];
    const fields = 'id isAdult episodes seasonYear startDate{year month day} '
        'title{romaji english native userPreferred} synonyms genres popularity '
        'tags{name isAdult isMediaSpoiler isGeneralSpoiler}';
    final declarations = <String>[];
    final sections = <String>[];
    final variables = <String, dynamic>{};
    for (var i = 0; i < queries.length; i++) {
      declarations.add('\$q$i:String!');
      sections.add('t$i:Page(page:1,perPage:8){media(search:\$q$i,type:ANIME,isAdult:false){$fields}}');
      variables['q$i'] = queries[i];
    }
    final data = await _query('query(${declarations.join(',')}){${sections.join(' ')}}',
      variables, token);
    if (token.isCancelled || !discoverMetadataEnabled) return [];
    if (data == null) throw StateError('Invalid Discover metadata response');
    final result = <int, Map<dynamic, dynamic>>{};
    for (var i = 0; i < queries.length; i++) {
      final page = data['t$i'];
      final rows = page is Map ? page['media'] : null;
      if (rows is! List) throw StateError('Invalid Discover metadata page');
      for (final row in rows.whereType<Map<dynamic, dynamic>>()) {
        final id = row['id'];
        if (id is int && id > 0 && row['isAdult'] == false) result[id] = row;
      }
    }
    return result.values.toList(growable: false);
  }

  static int? _releaseDateKey(Object? value) {
    if (value is! Map) return null;
    final year = value['year'];
    final month = value['month'];
    final day = value['day'];
    if (year is! int || year < 1900 || year > 3000 ||
        month is! int || month < 1 || month > 12 ||
        day is! int || day < 1 || day > 31) return null;
    final date = DateTime.utc(year, month, day);
    if (date.month != month || date.day != day) return null;
    return year * 10000 + month * 100 + day;
  }

  static final _recommendationPools = <String, ({
    DateTime expires, List<Map> media, Map<int, Map<int, int>> links,
  })>{};

  /// Requests public metadata for a small seed list. Raw responses stay in memory.
  static Future<({List<Map> media, Map<int, Map<int, int>> links})> recommendationPool(
      Iterable<int> seedIds, {required bool adultAllowed}) async {
    const empty = (media: <Map>[], links: <int, Map<int, int>>{});
    if (!enabled) return empty;
    final ids = seedIds.where((id) => id > 0).toSet().take(5).toList();
    final key = '$adultAllowed|${ids.join(',')}';
    final cached = _recommendationPools[key];
    if (cached != null && DateTime.now().isBefore(cached.expires)) {
      return (media: cached.media, links: cached.links);
    }
    final token = _token(true);
    final filter = adultAllowed ? '' : ',isAdult:false';
    final media = <int, Map>{};
    final links = <int, Map<int, int>>{};
    void add(Object? row) {
      if (row is Map && row['id'] is int && (!adultAllowed ? row['isAdult'] == false : true)) {
        media[row['id'] as int] = row;
      }
    }

    try {
      final raw = await _query(
        r'query($ids:[Int!],$withSeeds:Boolean!){'
        r'related:Page(page:1,perPage:5) @include(if:$withSeeds){media(type:ANIME,id_in:$ids){'
        'id recommendations(page:1,perPage:12,sort:RATING_DESC){nodes{rating mediaRecommendation{'
        + _rankingFields + '}}}}}'
        'trending:Page(page:1,perPage:35){media(type:ANIME,status:RELEASING,sort:TRENDING_DESC$filter){'
        + _rankingFields + '}}'
        'popular:Page(page:1,perPage:25){media(type:ANIME,sort:POPULARITY_DESC$filter){'
        + _rankingFields + '}}}',
        {'ids': ids, 'withSeeds': ids.isNotEmpty}, token);
      if (!enabled || token.isCancelled || raw == null) return empty;
      for (final name in ['trending', 'popular']) {
        final rows = raw[name]?['media'];
        if (rows is List) { for (final row in rows) { add(row); } }
      }
      final related = raw['related']?['media'];
      if (ids.isNotEmpty && related is List) {
        for (final seed in related.whereType<Map>()) {
          final seedId = seed['id'];
          final nodes = seed['recommendations']?['nodes'];
          if (seedId is! int || !ids.contains(seedId) || nodes is! List) continue;
          for (final node in nodes.whereType<Map>()) {
            final target = node['mediaRecommendation'];
            final rating = node['rating'];
            add(target);
            final id = target is Map ? target['id'] : null;
            if (id is int && media.containsKey(id) && rating is int && rating > 0) {
              (links[id] ??= {})[seedId] = rating;
            }
          }
        }
      }
      final items = media.values.toList(growable: false);
      _recommendationPools[key] = (expires: DateTime.now().add(homeCatalogTtl), media: items, links: links);
      catalogChanges.value++;
      while (_recommendationPools.length > 6) {
        _recommendationPools.remove(_recommendationPools.keys.first);
      }
      return (media: items, links: links);
    } catch (_) {
      if (!enabled || token.isCancelled || cached == null) return empty;
      return (media: cached.media, links: cached.links);
    }
  }

  static Future<List<Map>> publicAnimeByIds(Iterable<int> ids) async {
    final selected = ids.where((id) => id > 0).toSet().take(8).toList();
    if (selected.isEmpty || !enabled) return [];
    final token = _token(true);
    try {
      final data = await _query(
        r'query($ids:[Int!]){Page(page:1,perPage:8){media(type:ANIME,id_in:$ids){'
        + _fields + '}}}',
        {'ids': selected}, token);
      if (!enabled || token.isCancelled) return [];
      final rows = data?['Page']?['media'];
      return rows is List ? rows.whereType<Map>().toList() : [];
    } catch (_) {
      return [];
    }
  }

  // Weighted Dice similarity penalizes both missing interests and unrelated genres.
  static int matchPercent(List<String> gs, Map<String, int> taste) {
    final unique = gs.toSet();
    if (unique.isEmpty || taste.isEmpty) return 0;
    final peak = taste.values.reduce((a,b) => a > b ? a : b);
    if (peak <= 0) return 0;
    final total = taste.values.fold<double>(0, (a,b) => a + b / peak);
    final hit = unique.fold<double>(0, (a,g) => a + (taste[g] ?? 0) / peak);
    return (200 * hit / (total + unique.length)).round().clamp(0, 99).toInt();
  }

  static String reasonFor(List<String> gs, Map<String, int> taste) {
    final matching = gs.where((g) => (taste[g] ?? 0) > 0).toList()
      ..sort((a,b) => (taste[b] ?? 0).compareTo(taste[a] ?? 0));
    if (matching.isEmpty) return 'Popular en AniList';
    const es = {'Sci-Fi':'la ciencia ficción','Action':'la acción','Fantasy':'la fantasía',
      'Comedy':'la comedia','Drama':'el drama','Romance':'el romance',
      'Adventure':'la aventura','Mystery':'el misterio','Thriller':'el suspenso'};
    return 'Porque te gusta ${es[matching.first] ?? matching.first}';
  }
}
