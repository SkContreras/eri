import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/data/services/featured_session.dart';
import 'package:jiruhub/data/services/home_activity_store.dart';
import 'package:jiruhub/data/services/playback_taste_store.dart';
import 'package:jiruhub/models/user_taste_profile.dart';
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/log.dart';
import 'package:jiruhub/data/services/discovery_cache_policy.dart';
import 'package:jiruhub/data/services/discovery_response_cache.dart';
import 'package:jiruhub/data/services/offline_anime_database.dart';
import 'package:jiruhub/data/services/offline_anime_index.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';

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
  /// Convert AniList formats to TMDB's two media endpoints.
  /// Unknown formats, specials and OVAs remain unsupported by this mapping.
  static String? tmdbType(Object? format) => switch (format) {
    'MOVIE' => 'movie',
    'TV' || 'TV_SHORT' || 'ONA' => 'tv',
    _ => null,
  };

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
      // Queue privacy deletion immediately, before other disk awaits.
      await Future.wait<void>([
        if (recommendation) ...[
          PlaybackTasteStore.clear(),
          if (JiruHubStorage.homeActivity != null)
            JiruHubStorage.homeActivity!.clearMap(HomeActivityStore.exposureKey),
          box.delete(SettingKey.homeLastRecommendation),
        ],
        box.deleteAll(keys),
        if(JiruHubStorage.discoveryResponses!=null)
          JiruHubStorage.discoveryResponses!.clearScope(recommendation),
      ]);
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

  static DateTime? _lastPruned;
  static const _homeCacheKey='sameeri.discovery.v3.rec.home.catalog.v1';
  static final _flights=CacheSingleFlight<(String,CancelToken),({dynamic data,bool stale})>();

  static Future<Map?> _readResponse(String key)async{
    final disk=JiruHubStorage.discoveryResponses;
    if(disk!=null&&key!=_homeCacheKey){
      try{
        final saved=await disk.read(key,DateTime.now());
        if(saved!=null)return saved;
      }catch(_){}
    }
    final saved=JiruHubStorage.settings.get(key);
    return saved is Map?saved:null;
  }

  static Future<void> _writeResponse(String key,Map saved,CancelToken token,bool recommendation)async{
    bool active()=>_allowed(recommendation)&&!token.isCancelled;
    if(!active())return;
    final disk=JiruHubStorage.discoveryResponses;
    if(disk!=null&&key!=_homeCacheKey){
      final suffix=DiscoveryCachePolicy.responseKey(key);
      if(suffix==null)return;
      if(await disk.put(key,saved,DiscoveryCachePolicy.retention(suffix,saved['data']),allowed:active)){
        if(active()&&JiruHubStorage.settings.containsKey(key))await JiruHubStorage.settings.delete(key);
      }
      return;
    }
    // Only the single public Home snapshot needs synchronous access.
    // Keep the legacy backend for tests/optional disk initialization failures.
    if(active()&&utf8.encode(key).length<=255)await JiruHubStorage.settings.put(key,saved);
  }

  static Future<void> pruneCache({bool force = false}) async {
    final now = DateTime.now();
    if (!force && _lastPruned != null &&
        now.difference(_lastPruned!) < const Duration(minutes: 10)) return;
    _lastPruned = now;
    try {
      final box=JiruHubStorage.settings;
      final disk=JiruHubStorage.discoveryResponses;
      final keys=DiscoveryCachePolicy.pruneKeys(box.keys.toList(),(key)=>box.get(key),now);
      if(keys.isNotEmpty)await box.deleteAll(keys);
      if(disk==null)return;
      // Migrate the old disposable payloads off the eagerly loaded settings
      // box in bounded steps. The public Home snapshot is intentionally retained.
      for(final key in box.keys.whereType<String>().toList()){
        if(key==_homeCacheKey)continue;
        final suffix=DiscoveryCachePolicy.responseKey(key);
        if(suffix==null)continue;
        if(!key.startsWith('sameeri.discovery.v3.')){
          // Old response schemas are no longer read. Keep durable identities.
          await box.delete(key);
          continue;
        }
        final recommendation=key.startsWith('sameeri.discovery.v3.rec.');
        final token=_token(recommendation);
        final saved=box.get(key);
        if(saved is! Map)continue;
        if(!_allowed(recommendation)){await box.delete(key);continue;}
        if(!DiscoveryCachePolicy.usable(saved,suffix,now,stale:true))continue;
        final migrated=await disk.put(key,saved,DiscoveryCachePolicy.retention(suffix,saved['data']),
          allowed:()=>_allowed(recommendation)&&!token.isCancelled);
        if(migrated&&identical(box.get(key),saved))await box.delete(key);
        if(!migrated&&_allowed(recommendation)&&!token.isCancelled&&identical(box.get(key),saved)){
          // Oversized disposable responses should not remain resident in RAM.
          await box.delete(key);
        }
      }
      await disk.prune();
    } catch (error) {
      logger.warning('[Discovery] Cache pruning failed: ${error.runtimeType}');
    }
  }

  static Future<dynamic> _cached(String key, Future<dynamic> Function(CancelToken) load, {
    required bool recommendation,
    Duration ttl = const Duration(hours: 24),
    bool refresh = false,
    void Function()? onStale,
  }) async {
    if (!_allowed(recommendation)) return null;
    final token=_token(recommendation);
    bool active()=>_allowed(recommendation)&&!token.isCancelled;
    final k='sameeri.discovery.v3.${recommendation?'rec':'meta'}.$key';
    final saved=await _readResponse(k);
    if(!active())return null;
    if(!refresh&&saved!=null&&DiscoveryCachePolicy.usable(saved,key,DateTime.now(),ttl:ttl)){
      return saved['data'];
    }
    final result=await _flights.run((k,token),()async{
      try{
        final data=await load(token);
        if(!active())return (data:null,stale:false);
        try{
          await _writeResponse(k,{'at':DateTime.now().millisecondsSinceEpoch,'data':data},token,recommendation);
        }catch(_){
          // A disk/cache failure is not a failed network response.
        }
        if(!active())return (data:null,stale:false);
        if(recommendation&&key.startsWith('home.catalog.'))catalogChanges.value++;
        unawaited(pruneCache());
        return (data:data,stale:false);
      }catch(_){
        return active()&&saved!=null&&saved['data']!=null&&
          DiscoveryCachePolicy.usable(saved,key,DateTime.now(),stale:true)
          ?(data:saved['data'],stale:true):(data:null,stale:false);
      }
    });
    if(!active())return null;
    if(result.stale)onStale?.call();
    return result.data;
  }

  /// Only log diagnostic categories and HTTP status, never a query, variable,
  /// title, credential or the provider's untrusted error message.
  static String graphQLErrorCategory(Object? errors) {
    if (errors is! List || errors.isEmpty) return 'invalid-response';
    final messages = errors.whereType<Map>().map((row) =>
        (row['message'] is String ? row['message'] as String : '').toLowerCase());
    for (final message in messages) {
      if (message.contains('complexity') || message.contains('complex') ||
          message.contains('depth') || message.contains('cost') ||
          message.contains('query is too large')) return 'query-complexity';
      if (message.contains('rate limit') || message.contains('too many requests')) return 'rate-limit';
    }
    return 'graphql-error';
  }

  static Future<Map?> _query(String query, Map<String, dynamic> variables, CancelToken token,
      {String stage = 'metadata'}) async {
    if (token.isCancelled) return null;
    try {
      final response = await TrailerProviderBackoff.shared.request(PreviewDiagnosticProvider.anilist,
        () => _dio.post('https://graphql.anilist.co',
          cancelToken: token, data: {'query': query, 'variables': variables}));
      final body = response.data;
      final errors = body is Map ? body['errors'] : null;
      if (body is! Map || errors != null && (errors is! List || errors.isNotEmpty) ||
          body['data'] is! Map) {
        logger.warning('[AniList:$stage] ${graphQLErrorCategory(errors)} '
            'HTTP ${response.statusCode ?? 0}, errors=${errors is List ? errors.length : 0}');
        throw StateError('AniList request failed');
      }
      return body['data'] as Map;
    } on DioException catch (error) {
      if (!token.isCancelled && error.type != DioExceptionType.cancel) {
        final body = error.response?.data;
        final category = body is Map && body['errors'] != null
            ? graphQLErrorCategory(body['errors']) : error.type.name;
        logger.warning('[AniList:$stage] $category HTTP ${error.response?.statusCode ?? 0}');
      }
      rethrow;
    }
  }

  // Only exact normalized title matches are accepted to avoid unrelated metadata.
  // Dedicated release graph fields: airing seasonYear is not a TV season.
  static const _seriesFields = r'''
    id idMal isAdult format status episodes startDate{year month day} nextAiringEpisode{episode}
    title{romaji english native userPreferred} synonyms
    relations{edges{relationType node{id type isAdult}}}
  ''';

  /// Augment a verified public AniList row with cross-catalog aliases. Manami
  /// does not provide reliable adult flags or typed relationships, so those
  /// fields must never be synthesized from it.
  static Future<Map<Object?,Object?>> _enrichSeries(Map<Object?,Object?> row)async{
    final id=row['id'];
    if(id is! int||row['isAdult']!=false)return row;
    final local=await OfflineAnimeDatabase.byId('anilist',id);
    if(local==null)return row;
    final mal=row['idMal'],date=row['startDate'],format=row['format'];
    final year=date is Map?date['year']:null;
    if(mal is int&&local.mal!=null&&mal!=local.mal||
       year is int&&local.year!=null&&year!=local.year||
       format=='MOVIE'&&local.type!='MOVIE'||format=='TV'&&local.type!='TV')return row;
    if(!(mal is int&&mal==local.mal)&&!titles(row).any((a)=>local.aliases.any(
      (b)=>OfflineAnimeIdentity.key(a)==OfflineAnimeIdentity.key(b))))return row;
    final count=row['episodes'];
    final anidb=local.anidb;
    return {...row,'synonyms':<String>{...titles(row),...local.aliases}.toList(),
      if(anidb!=null&&mal is int&&mal==local.mal&&count is int&&count==local.episodes)
        'sameeriAniDbId':anidb};
  }

  static Future<Map<Object?,Object?>?> seriesInstallmentById(int id) async {
    if(id<=0||!metadataEnabled)return null;
    final value=await _cached('series.installment.$id',(token) async {
      final result=await _query(r'query($id:Int!){Media(id:$id,type:ANIME,isAdult:false){'
        +_seriesFields+'}}',{'id':id},token,stage:'series');
      final row=result?['Media'];
      return row is Map<Object?,Object?> && row['id']==id && row['isAdult']==false?row:null;
    },recommendation:false,ttl:const Duration(days:7));
    return value is Map<Object?,Object?>&&metadataEnabled?await _enrichSeries(value):null;
  }

  static Future<Map<Object?,Object?>?> seriesInstallmentByTitle(String title,
      {Set<int> detailCounts=const {},int? artworkId}) async {
    if(title.trim().isEmpty||title.length>200||!metadataEnabled)return null;
    final query=AnimeTitleEvidence.withoutYear(title);
    if(query.isEmpty)return null;
    // Cache candidates, not a decision tied to one source's evidence.
    final key=sha256.convert(utf8.encode(query.toLowerCase()));
    final value=await _cached('series.title.v2.$key',(token) async {
      final result=await _query(r'query($q:String!){Page(page:1,perPage:12){media(search:$q,type:ANIME,isAdult:false){'
        +_seriesFields+'}}}',{'q':query},token,stage:'series');
      final page=result?['Page'];
      final rows=page is Map<Object?,Object?>?page['media']:null;
      return rows is List<Object?>?rows:null;
    },recommendation:false,ttl:const Duration(days:7));
    if(value is! List||!metadataEnabled)return null;
    final rows=<int,Map<Object?,Object?>>{};
    final candidates=<OfficialInstallment>[];
    for(final row in value.whereType<Map<Object?,Object?>>()){
      final parsed=OfficialInstallment.decode(row);
      if(parsed!=null){rows[parsed.id]=row;candidates.add(parsed);}
    }
    final selected=OfficialInstallment.resolveTitle(candidates,title,
      detailCounts:detailCounts,hint:artworkId);
    final row=rows[selected?.id];
    return row!=null&&metadataEnabled?await _enrichSeries(row):null;
  }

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

  /// Resolve the same exact-alias candidates as lookup(), in groups of four
  /// instead of one HTTP round trip per seed. Reuse the existing title cache.
  static Future<Map<String,Map>> lookupRecommendationTitles(Iterable<String> input)async{
    final result=<String,Map>{};
    if(!enabled)return result;
    final token=_token(true);
    final queries=<String,String>{};
    for(final title in input){
      final key=normalize(title);
      if(key.isNotEmpty)queries.putIfAbsent(key,()=>title);
      if(queries.length>=8)break;
    }
    final missing=<MapEntry<String,String>>[];
    final now=DateTime.now().millisecondsSinceEpoch;
    String cacheKey(String key)=>'sameeri.discovery.v3.rec.title.$key';
    for(final entry in queries.entries){
      final saved=await _readResponse(cacheKey(entry.key));
      if(saved!=null&&DiscoveryCachePolicy.usable(saved,'title.${entry.key}',DateTime.fromMillisecondsSinceEpoch(now))){
        final data=saved['data'];
        if(data is Map)result[entry.key]=data;
      }else{
        missing.add(entry);
      }
    }
    bool active()=>enabled&&!token.isCancelled;
    Future<void> batch(List<MapEntry<String,String>> entries)async{
      if(!active()||entries.isEmpty)return;
      try{
        final declarations=<String>[],sections=<String>[];
        final variables=<String,dynamic>{};
        for(var i=0;i<entries.length;i++){
          declarations.add('\$q$i:String!');
          sections.add('t$i:Page(page:1,perPage:8){media(search:\$q$i,type:ANIME,isAdult:false){'+_fields+'}}');
          variables['q$i']=entries[i].value;
        }
        final data=await _query('query(${declarations.join(',')}){${sections.join(' ')}}',variables,token,stage:'home-seeds');
        if(!active())return;
        if(data==null)throw StateError('Missing seed metadata');
        final writes=<String,dynamic>{};
        for(var i=0;i<entries.length;i++){
          final page=data['t$i'],key=entries[i].key;
          final rows=page is Map?page['media']:null;
          if(rows is! List)throw StateError('Invalid seed metadata');
          final matches=rows.whereType<Map>().where((row)=>row['isAdult']==false&&
              titles(row).any((title)=>normalize(title)==key)).toList();
          final row=matches.length==1?matches.single:null;
          if(row!=null)result[key]=row;
          writes[cacheKey(key)]={'at':DateTime.now().millisecondsSinceEpoch,'data':row};
        }
        for(final entry in writes.entries){
          if(!active())return;
          try{await _writeResponse(entry.key,entry.value as Map,token,true);}catch(_){}
        }
        unawaited(pruneCache());
      }catch(_){
        // Preserve the old per-title fallback if the provider rejects a
        // combined GraphQL query. Each batch stays sequential on fallback.
        for(final entry in entries){
          if(!active())return;
          final row=await lookup(entry.value);
          if(row!=null&&active())result[entry.key]=row;
        }
      }
    }
    await Future.wait([
      for(var i=0;i<missing.length;i+=4)batch(missing.skip(i).take(4).toList()),
    ]);
    return active()?result:<String,Map>{};
  }

  static Future<Map<Object?, Object?>?> trailerMediaById(int id) async {
    if (id <= 0 || !metadataEnabled) return null;
    final value = await _cached('trailer.media.$id', (token) async {
      final data = await _query(r'query($id:Int!){Media(id:$id,type:ANIME,isAdult:false){' +
        _seriesFields + ' seasonYear trailer{id site}}}', {'id': id}, token, stage: 'detail-trailer');
      final row = data?['Media'];
      return row is Map<Object?, Object?> && row['id'] == id && row['isAdult'] == false ? row : null;
    }, recommendation: false);
    return value is Map<Object?, Object?> && metadataEnabled ? value : null;
  }

  static Future<List<DetailWork>> relatedWorks(int id) async {
    if (id <= 0 || !metadataEnabled) return const [];
    final data = await _cached('detail-relations.$id', (token) async {
      const fields = 'id isAdult type format seasonYear title{romaji english native} coverImage{large}';
      final response = await _query(
        r'query($id:Int){Media(id:$id,type:ANIME){relations{edges{relationType node{'
        + fields + '}}} recommendations(perPage:12,sort:RATING_DESC){nodes{mediaRecommendation{'
        + fields + '}}}}}', {'id': id}, token, stage: 'detail-relations',
      );
      return response?['Media'];
    }, recommendation: false);
    if (data is! Map || !metadataEnabled) return const [];
    final result = <int, DetailWork>{};
    void add(Object? raw, {String caption = ''}) {
      if (raw is! Map || raw['isAdult'] != false || raw['type'] != 'ANIME') return;
      final relatedId = raw['id'];
      if (relatedId is! int || relatedId <= 0 || relatedId == id) return;
      final names = titles(raw);
      if (names.isEmpty) return;
      final art = raw['coverImage'];
      result.putIfAbsent(relatedId, () => DetailWork(
        title: names.first, aliases: names.skip(1).toList(), anilistId: relatedId,
        year: raw['seasonYear'] is int ? raw['seasonYear'] as int : null,
        type: tmdbType(raw['format']), caption: caption,
        poster: art is Map && art['large'] is String ? art['large'] as String : null,
      ));
    }
    final relations = data['relations'];
    final edges = relations is Map ? relations['edges'] : null;
    if (edges is List) {
      for (final edge in edges.whereType<Map>()) {
        final relation = edge['relationType'];
        if (relation == 'ADAPTATION' || relation == 'SOURCE' || relation == 'CHARACTER') continue;
        add(edge['node'], caption: relation is String ? relation : '');
      }
    }
    final recommendations = data['recommendations'];
    final rows = recommendations is Map ? recommendations['nodes'] : null;
    if (rows is List) {
      for (final row in rows.whereType<Map>()) { add(row['mediaRecommendation']); }
    }
    return result.values.take(24).toList(growable: false);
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

  /// A fixed public sample across catalog eras, independent of seed IDs,
  /// selected genres and individual recommendation candidates. Cache only
  /// aggregate frequencies, never titles or the user's history.
  static Future<TraitFrequency?> globalTraitFrequency() async {
    if (!enabled) return null;
    final raw = await _cached('global.trait.frequency.v1', (token) async {
      const years = [1995, 2005, 2010, 2015, 2020, 2025];
      final sections = years.map((year) =>
          'y$year:Page(page:1,perPage:30){media(type:ANIME,isAdult:false,'
          'seasonYear:$year,sort:ID){id isAdult genres tags{name rank isAdult '
          'isMediaSpoiler isGeneralSpoiler}}}').join(' ');
      final response = await _query('{$sections}', {}, token);
      if (response == null) throw StateError('Missing reference catalog');
      final catalog = <Map>[];
      for (final year in years) {
        final section = response['y$year'];
        final rows = section is Map ? section['media'] : null;
        if (rows is! List) throw StateError('Invalid reference catalog');
        catalog.addAll(rows.whereType<Map>());
      }
      final reference = TraitFrequency.fromCatalog(catalog);
      if (reference.documents < TraitFrequency.minimumDocuments ||
          reference.counts.isEmpty) throw StateError('Insufficient reference catalog');
      return reference.toJson();
    }, recommendation: true, ttl: const Duration(days: 7));
    return enabled ? TraitFrequency.fromJson(raw) : null;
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

    return _selectHomeCatalog(data,lower:lower,upper:upper,stale:stale);
  }

  /// Render the last valid public catalog while refreshing it. Reuses
  /// the existing disk cache and the same date/adult/duplicate filters.
  static HomeCatalogData? cachedHomeCatalog(){
    try{
      if(!enabled)return null;
      final saved=JiruHubStorage.settings.get('sameeri.discovery.v3.rec.home.catalog.v1');
      if(saved is! Map||saved['at'] is! int)return null;
      final now=DateTime.now(),at=saved['at'] as int;
      final age=now.millisecondsSinceEpoch-at;
      if(age<0||age>=const Duration(days:1).inMilliseconds)return null;
      final today=DateTime.utc(now.year,now.month,now.day);
      int key(DateTime d)=>d.year*10000+d.month*100+d.day;
      return _selectHomeCatalog(saved['data'],lower:key(today.subtract(homeReleaseWindow)),
        upper:key(today.add(const Duration(days:1))),stale:age>=homeCatalogTtl.inMilliseconds);
    }catch(_){return null;}
  }

  static HomeCatalogData? _selectHomeCatalog(Object? data,{required int lower,required int upper,required bool stale}){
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
    final catalog = saved is Map&&DiscoveryCachePolicy.usable(saved,'home.catalog.v1',DateTime.now(),stale:true)
      ? saved['data'] : null;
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
    const fields = 'id idMal isAdult format status episodes seasonYear startDate{year month day} '
        'title{romaji english native userPreferred} synonyms genres popularity '
        'relations{edges{relationType node{id type isAdult}}} '
        'coverImage{medium large extraLarge} tags{name isAdult isMediaSpoiler isGeneralSpoiler}';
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

  static int _poolEpoch = 0;
  static const poolBatchSize = 20;

  /// Resolve lightweight candidate IDs first, then fetch detailed ranking
  /// metadata in bounded batches. One bad batch must not erase useful results.
  static Future<({List<Map> media, Map<int, Map<int, int>> links})> recommendationPool(
      Iterable<int> seedIds, {required bool adultAllowed, bool refresh = false}) async {
    const empty = (media: <Map>[], links: <int, Map<int, int>>{});
    if (!enabled) return empty;
    final ids = seedIds.where((id) => id > 0).toSet().take(5).toList();
    final key = '$adultAllowed|${ids.join(',')}';
    final cached = _recommendationPools[key];
    if (!refresh && cached != null && DateTime.now().isBefore(cached.expires)) {
      return (media: cached.media, links: cached.links);
    }
    final epoch = ++_poolEpoch;
    final token = _token(true);
    final clock = Stopwatch()..start();
    const budget = Duration(seconds: 15);
    bool active() => enabled && !token.isCancelled && clock.elapsed < budget;
    final filter = adultAllowed ? '' : ',isAdult:false';
    final candidateIds = <int>{};
    final media = <int, Map>{};
    final links = <int, Map<int, int>>{};
    var failed = false;

    Future<Map?> request(String stage, String query, Map<String, dynamic> variables) async {
      if (!active()) { failed = true; return null; }
      try {
        final remaining = budget - clock.elapsed;
        final result = await _query(query, variables, token, stage: stage).timeout(remaining);
        if (!active() || result == null) { failed = true; return null; }
        return result;
      } catch (error) {
        failed = true;
        if (enabled && !token.isCancelled) {
          logger.warning('[AniList:$stage] Recommendation request failed: ${error.runtimeType}');
        }
        return null;
      }
    }
    List<Map> rows(Map? data, String name) {
      final section = data?[name];
      final values = section is Map ? section['media'] : null;
      if (values is! List) {
        failed = true;
        return [];
      }
      return values.whereType<Map>().toList();
    }

    try {
      final responses = await Future.wait([
        request('pool-public-ids',
          '{trending:Page(page:1,perPage:35){media(type:ANIME,status:RELEASING,sort:TRENDING_DESC$filter){id}}'
          'popular:Page(page:1,perPage:25){media(type:ANIME,sort:POPULARITY_DESC$filter){id}}}', {}),
        if (ids.isNotEmpty)
          request('pool-related-ids',
            r'query($ids:[Int!]){related:Page(page:1,perPage:5){media(type:ANIME,id_in:$ids){'
            'id recommendations(page:1,perPage:12,sort:RATING_DESC){nodes{rating mediaRecommendation{id isAdult}}}}}}',
            {'ids': ids}),
      ]);
      if (!enabled || token.isCancelled) return empty;

      // Community-supported titles are hydrated first, so a deadline retains
      // the most personalized candidates instead of an arbitrary public page.
      if (ids.isNotEmpty) {
        for (final seed in rows(responses[1], 'related')) {
          final seedId = seed['id'];
          final recommendations = seed['recommendations'];
          final nodes = recommendations is Map ? recommendations['nodes'] : null;
          if (seedId is! int || !ids.contains(seedId) || nodes is! List) continue;
          for (final node in nodes.whereType<Map>()) {
            final target = node['mediaRecommendation'];
            final id = target is Map ? target['id'] : null;
            if (target is! Map || id is! int || id <= 0 ||
                (!adultAllowed && target['isAdult'] != false)) continue;
            candidateIds.add(id);
            final rating = node['rating'];
            if (rating is int && rating > 0) (links[id] ??= {})[seedId] = rating;
          }
        }
      }
      for (final name in ['trending', 'popular']) {
        for (final item in rows(responses.first, name)) {
          final id = item['id'];
          if (id is int && id > 0) candidateIds.add(id);
        }
      }
      final ordered = candidateIds.take(120).toList();
      for (var start = 0; start < ordered.length && active(); start += 2 * poolBatchSize) {
        final batches = await Future.wait([
          for (var offset = start; offset < ordered.length &&
              offset < start + 2 * poolBatchSize; offset += poolBatchSize)
            request('pool-details',
              r'query($ids:[Int!]){Page(page:1,perPage:20){media(type:ANIME,id_in:$ids'
              '$filter){' + _rankingFields + '}}}',
              {'ids': ordered.skip(offset).take(poolBatchSize).toList()}),
        ]);
        for (final batch in batches) {
          for (final row in rows(batch, 'Page')) {
            final id = row['id'];
            if (id is int && candidateIds.contains(id) &&
                (adultAllowed || row['isAdult'] == false)) media[id] = row;
          }
        }
      }
      if (!enabled || token.isCancelled) return empty;
      if (!active()) failed = true;
      if (failed && cached != null) {
        // Fresh partial results take precedence, retaining usable older data.
        for (final item in cached.media) {
          final id = item['id'];
          if (id is int && (adultAllowed || item['isAdult'] == false)) {
            media.putIfAbsent(id, () => item);
          }
        }
        for (final entry in cached.links.entries) {
          links.putIfAbsent(entry.key, () => entry.value);
        }
      }
      links.removeWhere((id, _) => !media.containsKey(id));
      final items = media.values.toList(growable: false);
      if (failed) {
        logger.warning('[AniList:pool] Degraded result: ${items.length} candidates');
      }
      if (items.isNotEmpty && epoch == _poolEpoch) {
        final ttl = failed ? const Duration(minutes: 5) : homeCatalogTtl;
        _recommendationPools[key] = (expires: DateTime.now().add(ttl), media: items, links: links);
        while (_recommendationPools.length > 6) {
          _recommendationPools.remove(_recommendationPools.keys.first);
        }
        catalogChanges.value++;
      }
      return (media: items, links: links);
    } catch (error) {
      if (!enabled || token.isCancelled) return empty;
      logger.warning('[AniList:pool] Unexpected failure: ${error.runtimeType}');
      return cached == null ? empty : (media: cached.media, links: cached.links);
    } finally {
      clock.stop();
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

}
