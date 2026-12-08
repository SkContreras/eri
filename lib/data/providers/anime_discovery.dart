import 'package:dio/dio.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/data/services/featured_session.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';

class AnimeDiscovery {
  static final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 8),
  ));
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
    tags { name rank isAdult isMediaSpoiler }
    relations { edges { relationType node { id type } } }
    coverImage { large }
    title { romaji english native userPreferred }
    trailer { id site }
  ''';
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
  }) async {
    if (!_allowed(recommendation)) return null;
    final token = _token(recommendation);
    final box = JiruHubStorage.settings;
    final k = 'sameeri.discovery.v3.${recommendation ? 'rec' : 'meta'}.$key';
    final saved = box.get(k);
    if (saved is Map && saved['at'] is int &&
        DateTime.now().millisecondsSinceEpoch - (saved['at'] as int) <
            ttl.inMilliseconds) {
      return saved['data'];
    }
    try {
      final data = await load(token);
      if (!_allowed(recommendation) || token.isCancelled) return null;
      await box.put(k, {'at': DateTime.now().millisecondsSinceEpoch, 'data': data});
      return data;
    } catch (_) {
      return _allowed(recommendation) && !token.isCancelled && saved is Map ? saved['data'] : null;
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
  static Future<({List<Map> recent, List<Map> trending})> homeCatalog() async {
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
    }, recommendation: true, ttl: homeCatalogTtl);

    if (!enabled || data is! Map) return (recent: <Map>[], trending: <Map>[]);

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
    return (recent: recent, trending: select(data['trending'], dated: false));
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

  static Future<List<Map>> candidates(Map<String, int> taste, {Set<int> seedIds = const {}}) async {
    final ranked = taste.keys.toList()
      ..sort((a,b) => taste[b]!.compareTo(taste[a]!));
    final result = <int, Map>{};
    for (final genre in ranked.take(3)) {
      if (!enabled) return [];
      final data = await _cached('genre.v1.$genre', (token) async {
        final r = await _query(
          r'query($g:String){Page(page:1,perPage:35){media(type:ANIME,isAdult:false,genre:$g,sort:SCORE_DESC){'
          + _fields + '}}}', {'g': genre}, token);
        return r?['Page']?['media'] ?? [];
      }, recommendation: true);
      if (data is List) {
        for (final m in data.whereType<Map>()) {
          final id = m['id'];
          if (id is int && m['isAdult'] != true) result[id] = m;
        }
      }
    }
    for (final id in seedIds.take(2)) {
      if (!enabled) return [];
      final data = await _cached('related.$id', (token) async {
        final r = await _query(
          r'query($id:Int){Media(id:$id,type:ANIME){recommendations(page:1,perPage:15,sort:RATING_DESC){nodes{mediaRecommendation{' +
            _fields + '}}}}}', {'id': id}, token);
        final nodes = r?['Media']?['recommendations']?['nodes'];
        return nodes is List ? nodes.whereType<Map>().map((n) => n['mediaRecommendation']).whereType<Map>().toList() : [];
      }, recommendation: true);
      if (data is List) {
        for (final m in data.whereType<Map>()) {
          final id = m['id'];
          if (id is int && m['isAdult'] == false) result[id] = m;
        }
      }
    }
    if (enabled && ranked.isNotEmpty) {
      final genre = ranked.first;
      for (final sort in ['TRENDING_DESC', 'START_DATE_DESC', 'POPULARITY']) {
        if (!enabled) return [];
        final data = await _cached('pool.$genre.$sort', (token) async {
          final query = r'query($g:String){Page(page:1,perPage:20){media(type:ANIME,isAdult:false,genre:$g,sort:' +
            sort + '){' + _fields + '}}}';
          final r = await _query(query, {'g': genre}, token);
          return r?['Page']?['media'] ?? [];
        }, recommendation: true);
        if (data is List) {
          for (final m in data.whereType<Map>()) {
            final id = m['id'];
            if (id is int && m['isAdult'] != true) result[id] = m;
          }
        }
      }
    }
    if (result.isEmpty && enabled) {
      for (final m in await popular()) {
        final id = m['id'];
        if (id is int) result[id] = m;
      }
    }
    return result.values.toList();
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
