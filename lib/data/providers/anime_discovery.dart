import 'package:dio/dio.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class AnimeDiscovery {
  static final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 8),
  ));
  static CancelToken _token = CancelToken();
  static bool get enabled =>
      JiruHubStorage.getSetting(SettingKey.homeOnlineDiscovery) == true;

  static Future<void> setEnabled(bool value) async {
    final write = JiruHubStorage.setSetting(SettingKey.homeOnlineDiscovery, value);
    if (!value) {
      _token.cancel('Online discovery disabled');
      _token = CancelToken();
      final box = JiruHubStorage.settings;
      final keys = box.keys.whereType<String>()
          .where((k) => k.startsWith('sameeri.discovery.v1.')).toList();
      await box.deleteAll(keys);
    }
    await write;
  }

  static const _fields = r'''
    id idMal isAdult genres bannerImage episodes seasonYear description(asHtml: false)
    title { romaji english native userPreferred }
    trailer { id site }
  ''';
  static final _youtube = RegExp(r'^[A-Za-z0-9_-]{11}$');

  static String normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '');

  static List<String> titles(Map m) {
    final t = m['title'];
    return t is Map ? t.values.whereType<String>().toList() : [];
  }

  static List<String> genres(Map m) =>
      (m['genres'] as List? ?? []).whereType<String>().toSet().toList();

  static String? trailer(Map m) {
    final t = m['trailer'];
    if (t is! Map || t['site'] != 'youtube') return null;
    final id = t['id'];
    return id is String && _youtube.hasMatch(id) ? id : null;
  }

  static Future<dynamic> _cached(String key, Future<dynamic> Function() load) async {
    if (!enabled) return null;
    final token = _token;
    final box = JiruHubStorage.settings;
    final k = 'sameeri.discovery.v1.$key';
    final saved = box.get(k);
    if (saved is Map && saved['at'] is int &&
        DateTime.now().millisecondsSinceEpoch - (saved['at'] as int) <
            const Duration(hours: 24).inMilliseconds) {
      return saved['data'];
    }
    try {
      final data = await load();
      if (!enabled || token.isCancelled) return null;
      await box.put(k, {'at': DateTime.now().millisecondsSinceEpoch, 'data': data});
      return data;
    } catch (_) {
      return enabled && !token.isCancelled && saved is Map ? saved['data'] : null;
    }
  }

  static Future<Map?> _query(String query, Map<String, dynamic> variables) async {
    if (!enabled) return null;
    final response = await _dio.post('https://graphql.anilist.co',
        cancelToken: _token, data: {'query': query, 'variables': variables});
    final body = response.data;
    if (body is! Map || body['errors'] != null) throw StateError('AniList request failed');
    return body['data'] as Map?;
  }

  // Only exact normalized title matches are accepted to avoid unrelated metadata.
  static Future<Map?> lookup(String title) async {
    final data = await _cached('title.${normalize(title)}', () async {
      final r = await _query(
        r'query($q:String){Page(page:1,perPage:8){media(search:$q,type:ANIME,isAdult:false){'
        + _fields + '}}}', {'q': title});
      final list = r?['Page']?['media'] as List? ?? [];
      for (final m in list.whereType<Map>()) {
        if (m['isAdult'] != true &&
            titles(m).any((t) => normalize(t) == normalize(title))) return m;
      }
      return null;
    });
    return data is Map ? data : null;
  }

  static Future<String?> trailerFor(Map m) async {
    if (!enabled) return null;
    final direct = trailer(m);
    if (direct != null) return direct;
    final mal = m['idMal'];
    if (mal is! int) return null;
    final value = await _cached('trailer.$mal', () async {
      if (!enabled) return null;
      final r = await _dio.get('https://api.jikan.moe/v4/anime/$mal', cancelToken: _token);
      final id = r.data['data']?['trailer']?['youtube_id'];
      return id is String && _youtube.hasMatch(id) ? id : null;
    });
    return value is String && _youtube.hasMatch(value) ? value : null;
  }

  static Future<List<Map>> popular() async {
    final data = await _cached('popular', () async {
      final r = await _query(
        '{Page(page:1,perPage:35){media(type:ANIME,isAdult:false,sort:POPULARITY_DESC){'
        + _fields + '}}}', {});
      return r?['Page']?['media'] ?? [];
    });
    return data is List ? data.whereType<Map>().where((m) => m['isAdult'] != true).toList() : [];
  }

  static int matchPercent(List<String> gs, Map<String, int> taste) {
    final unique = gs.toSet();
    if (unique.isEmpty || taste.isEmpty) return 0;
    final top = taste.values.toList()..sort((a,b) => b.compareTo(a));
    final best = top.take(unique.length).fold<int>(0, (a,b) => a+b);
    final hit = unique.fold<int>(0, (a,g) => a+(taste[g] ?? 0));
    if (best == 0 || hit == 0) return 0;
    return (100 * hit / best).round().clamp(0, 99).toInt();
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
