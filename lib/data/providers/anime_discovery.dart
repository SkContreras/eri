import 'package:jiruhub/edition.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/data/services/detail_ranking.dart';
import 'package:jiruhub/data/services/detail_cover_hash.dart';
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jiruhub/data/providers/anilist_requests.dart';
import 'package:jiruhub/data/providers/anilist_catalog.dart';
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
import 'package:jiruhub/data/services/candidate_pool_service.dart';
import 'package:jiruhub/data/services/home_anime_identity.dart';
import 'package:jiruhub/models/recommendation_config.dart';
import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:jiruhub/data/services/official_anime_structure.dart';
import 'package:jiruhub/data/services/streaming_episode_artwork.dart';
import 'package:jiruhub/data/services/mapped_episode_artwork.dart';

import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';

typedef HomeCatalogData = ({List<Map<dynamic, dynamic>> recent, List<Map<dynamic, dynamic>> trending,
  List<Map<dynamic, dynamic>> announced, bool stale});

class PartialDiscoverMetadata implements Exception {
  const PartialDiscoverMetadata(this.rows, this.completed);
  final List<Map<dynamic, dynamic>> rows;
  final Set<String> completed;
}

class AnimeDiscovery {
  static final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 8),
  ));
  static final catalogChanges = ValueNotifier<int>(0);
  static CancelToken _recommendToken = CancelToken();
  static CancelToken _metadataToken = CancelToken();
  static int _recommendationPermissionEpoch = 0;
  /// Revocation invalidates queued local work even if consent is re-enabled
  /// before that work reaches its next asynchronous continuation.
  static int get recommendationPermissionEpoch => _recommendationPermissionEpoch;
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

  static bool get autoplay => JiruHubStorage.homeAutoplay;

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
    if (recommendation && !value) _recommendationPermissionEpoch++;
    final write = JiruHubStorage.setSetting(key, value);
    if (!value) {
      TmdbTrailerProvider.clear();
      _token(recommendation).cancel('Permission disabled');
      if (recommendation) {
        FeaturedSession.shared.clear();
        _candidatePools.clear();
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
          if (JiruHubStorage.homeActivity != null)
            JiruHubStorage.homeActivity!.clearMap(HomeActivityStore.recommendationInteractionsKey),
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
    studios { nodes { name isAnimationStudio } }
    relations { edges { relationType node { id type } } }
    coverImage { large }
    title { romaji english native userPreferred }
    trailer { id site }
  ''';
  static const _rankingFields = '$_fields stats { scoreDistribution { amount } }';
  static final _youtube = RegExp(r'^[A-Za-z0-9_-]{11}$');

  static String normalize(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '');

  static List<String> titles(Map<dynamic, dynamic> m) {
    final t = m['title'];
    return <String>{if (t is Map) ...t.values.whereType<String>(),
      ...(m['synonyms'] is List ? (m['synonyms'] as List).whereType<String>() : <String>[])}
      .where((title) => title.trim().isNotEmpty).toList();
  }

  static List<String> genres(Map<dynamic, dynamic> m) =>
      (m['genres'] as List? ?? []).whereType<String>().toSet().toList();

  /// Null means the relations were not supplied; never assume first season.
  static bool? hasAnimePrequel(Map<dynamic, dynamic> m) {
    final relations = m['relations'];
    final edges = relations is Map ? relations['edges'] : null;
    if (edges is! List) return null;
    return edges.whereType<Map<dynamic, dynamic>>().any((edge) =>
      edge['relationType'] == 'PREQUEL' &&
      edge['node'] is Map && edge['node']['type'] == 'ANIME');
  }

  static String? trailer(Map<dynamic, dynamic> m) {
    final t = m['trailer'];
    if (t is! Map || t['site'] != 'youtube') return null;
    final id = t['id'];
    return id is String && _youtube.hasMatch(id) ? id : null;
  }

  static DateTime? _lastPruned;
  static const _homeCacheKey='sameeri.discovery.v3.rec.home.catalog.v1';
  static final _flights=CacheSingleFlight<(String,CancelToken),({dynamic data,bool stale})>();

  static Future<Map<dynamic, dynamic>?> _readResponse(String key)async{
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

  static Future<void> _writeResponse(String key,Map<dynamic, dynamic> saved,CancelToken token,bool recommendation)async{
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
    final messages = errors.whereType<Map<dynamic, dynamic>>().map((row) =>
        (row['message'] is String ? row['message'] as String : '').toLowerCase());
    for (final message in messages) {
      if (message.contains('complexity') || message.contains('complex') ||
          message.contains('depth') || message.contains('cost') ||
          message.contains('query is too large')) return 'query-complexity';
      if (message.contains('rate limit') || message.contains('too many requests')) return 'rate-limit';
    }
    return 'graphql-error';
  }

  static Future<Map<dynamic, dynamic>?> _query(String query, Map<String, dynamic> variables, CancelToken token,
      {String stage = 'metadata'}) async {
    if (token.isCancelled) return null;
    try {
      final response = await AniListRequests.shared.request(
        () => _dio.post<dynamic>('https://graphql.anilist.co',
          cancelToken: token, data: {'query': query, 'variables': variables}),
        metadata: true, allowPartial: stage == 'discover');
      final body = response.data;
      final errors = body is Map ? body['errors'] : null;
      // A sibling Page may fail while other aliases contain usable results.
      if (stage == 'discover' && body is Map && body['data'] is Map &&
          (body['data'] as Map).values.any((page) => page is Map && page['media'] is List)) {
        return body['data'] as Map;
      }
      if (body is! Map || errors != null && (errors is! List || errors.isNotEmpty) ||
          body['data'] is! Map) {
        logger.warning('[AniList:$stage] ${graphQLErrorCategory(errors)} '
            'HTTP ${response.statusCode ?? 0}, errors=${errors is List ? errors.length : 0}');
        if (stage == 'discover' && graphQLErrorCategory(errors) == 'query-complexity') {
          throw const FormatException('Discover query complexity');
        }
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
    coverImage{large extraLarge} bannerImage description(asHtml:false) duration
    genres averageScore studios(isMain:true){nodes{name}}
    externalLinks{site type url icon color}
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

  /// Called only for a verified release with missing episode artwork. Cache
  /// once per release, even if several visible windows need the same lookup.
  static Future<Map<int, String>> episodeThumbnails(int id, int? malId) async {
    if (id <= 0 || !metadataEnabled) return const {};
    final mapped = await _cached('series.artwork.mapped.$id.$malId', (token) async {
      final response = await _dio.get<Object?>('https://api.ani.zip/mappings',
        queryParameters: {'anilist_id': id},
        cancelToken: token, options: Options(followRedirects: false,
          receiveTimeout: const Duration(seconds: 4)));
      return MappedEpisodeArtwork.decode(response.data, id, malId);
    }, recommendation: false, ttl: const Duration(hours: 6));
    if (!metadataEnabled) return const {};
    if (mapped is Map<Object?, Object?> && mapped.isNotEmpty) {
      final result = <int,String>{};
      for (final e in mapped.entries) {
        final number = int.tryParse(e.key.toString());
        final url = MappedEpisodeArtwork.safeImage(e.value);
        if (number != null && number > 0 && url != null) result[number] = url;
      }
      if (result.isNotEmpty) return result;
    }
    final media = await _cached('series.artwork.v1.$id', (token) async {
      final result = await _query(
        r'query($id:Int!){Media(id:$id,type:ANIME,isAdult:false){'
        'id idMal isAdult streamingEpisodes{title thumbnail}}}',
        {'id': id}, token, stage: 'episode-artwork',
      );
      final row = result?['Media'];
      if (row is! Map || row['id'] != id || row['isAdult'] != false ||
          row['streamingEpisodes'] is! List) {
        throw const FormatException('Invalid episode metadata');
      }
      return row;
    }, recommendation: false, ttl: const Duration(hours: 6));
    if (!metadataEnabled) return const {};
    if (media == null) throw StateError('Episode metadata unavailable');
    final images = StreamingEpisodeArtwork.decode(media, id, malId);
    if (images.isEmpty && mapped == null) throw StateError('Episode artwork unavailable');
    return images;
  }

  static Future<Map<dynamic,dynamic>?> readerArt(String title,int? id)async{
    if(!metadataEnabled || title.trim().isEmpty)return null;
    final key= id?.toString()??sha256.convert(utf8.encode(title)).toString();
    final value=await _cached('reader.art.v1.$key',(token)async{
      final response=await _query(
        r'query($id:Int,$search:String){Page(perPage:5){media(id:$id,search:$search,type:MANGA,isAdult:false){id idMal isAdult title{romaji english native} synonyms coverImage{extraLarge large} bannerImage}}}',
        {if(id!=null)'id':id,if(id==null)'search':title},token,stage:'reader');
      final rows=response?['Page']?['media'];
      if(rows is! List)return null;
      final matches=rows.whereType<Map<dynamic,dynamic>>().where((m){
        if(m['isAdult']!=false)return false;
        if(id!=null)return m['id']==id;
        return [...(m['title'] as Map).values,...?m['synonyms'] as List?].whereType<String>().any((v)=>v.trim().toLowerCase()==title.trim().toLowerCase());
      }).toList();
      return matches.length==1?matches.single:null;
    },recommendation:false,ttl:const Duration(days:7));
    return metadataEnabled&&value is Map?value:null;
  }

  static Future<List<String>> readerSpanishNames(String uuid,int id)async{
    if (isStoreEdition) return [];
    if(!metadataEnabled||!RegExp(r'^[0-9a-f-]{36}$').hasMatch(uuid))return [];
    final client=Dio(BaseOptions(connectTimeout:const Duration(seconds:3),receiveTimeout:const Duration(seconds:3)));
    try{
      final response=await client.get<dynamic>('https://api.mangadex.org/manga/$uuid');
      final data=response.data['data']?['attributes'];
      if(!metadataEnabled||data?['links']?['al']?.toString()!=id.toString())return [];
      return <String>{
        for(final map in [data['title'],...?data['altTitles'] as List?])
          if(map is Map)for(final key in ['es-la','es'])if(map[key] is String)map[key] as String
      }.where((v)=>v.trim().isNotEmpty&&v.length<=180).take(3).toList();
    }catch(_){return [];}finally{client.close();}
  }

  static Future<String?> malReaderCover(int id)async{
    if(id<=0||!metadataEnabled)return null;
    final result=await _cached('reader.mal.v1.$id',(token)async{
      final client=Dio(BaseOptions(connectTimeout:const Duration(seconds:4),receiveTimeout:const Duration(seconds:5)));
      try{
        final response=await client.get<dynamic>('https://api.jikan.moe/v4/manga/$id',cancelToken:token);
        final data=response.data['data'];
        if(data['mal_id']!=id)return null;
        final cover=data['images']?['jpg']?['large_image_url'];
        if(cover is String && cover.startsWith('https://cdn.myanimelist.net/images/manga/'))return {'url':cover};
        return null;
      }finally{client.close();}
    },recommendation:false,ttl:const Duration(days:7));
    return metadataEnabled&&result is Map?result['url'] as String?:null;
  }

  static Future<String?> readerBanner(int id) async {
    if (id <= 0 || !metadataEnabled) return null;
    final value = await _cached('reader.banner.v1.$id', (token) async {
      final result = await _query(
        r'query($id:Int!){Media(id:$id,type:MANGA,isAdult:false){id isAdult bannerImage}}',
        {'id': id}, token, stage: 'reader',
      );
      final row = result?['Media'];
      return row is Map && row['id'] == id && row['isAdult'] == false ? row : null;
    }, recommendation: false, ttl: const Duration(days: 7));
    if (!metadataEnabled || value is! Map || value['id'] != id) return null;
    final url = value['bannerImage'];
    return url is String ? url : null;
  }

  static Future<Map<Object?,Object?>?> seriesInstallmentById(int id) async {
    if(id<=0||!metadataEnabled)return null;
    final value=await _cached('series.installment.v4.$id',(token) async {
      final result=await _query(r'query($id:Int!){Media(id:$id,type:ANIME,isAdult:false){'
        +_seriesFields+'}}',{'id':id},token,stage:'series');
      final row=result?['Media'];
      return row is Map<Object?,Object?> && row['id']==id && row['isAdult']==false?row:null;
    },recommendation:false,ttl:const Duration(days:7));
    return value is Map<Object?,Object?>&&metadataEnabled?await _enrichSeries(value):null;
  }

  /// Look up a source's explicit MAL reference, without assuming its number
  /// is also an AniList ID. The detail controller still validates the release.
  static Future<Map<Object?,Object?>?> seriesInstallmentByMal(int id) async {
    if (id <= 0 || id > 2147483647 || !metadataEnabled) return null;
    final value = await _cached('series.mal.v2.$id', (token) async {
      final result = await _query(
        r'query($id:Int!){Media(idMal:$id,type:ANIME,isAdult:false){' + _seriesFields + '}}',
        {'id': id}, token, stage: 'series',
      );
      final row = result?['Media'];
      return row is Map<Object?,Object?> && row['idMal'] == id && row['isAdult'] == false ? row : null;
    }, recommendation: false, ttl: const Duration(days: 7));
    return value is Map<Object?,Object?> && metadataEnabled ? await _enrichSeries(value) : null;
  }

  /// A user-initiated cover search or a batch of up to eight public IDs.
  /// Never look up a list of untrusted titles received from another profile.
  static Future<List<Map<Object?, Object?>>> profileArtwork({
    String? title,
    Set<int> ids = const {},
    required CancelToken cancel,
  }) async {
    final query = title?.trim() ?? '';
    if (!metadataEnabled || cancel.isCancelled || ids.length > 8 ||
        ids.any((id) => id < 1 || id > 99999999) ||
        ids.isEmpty && (query.isEmpty || query.length > 200)) {
      return const [];
    }
    final permission = _metadataToken;
    final result = await _query(
      r'query($q:String,$ids:[Int!]){Page(page:1,perPage:8){'
      r'media(search:$q,id_in:$ids,type:ANIME,isAdult:false){'
      'id isAdult seasonYear bannerImage title{romaji english native} '
      'coverImage{medium large extraLarge}}}}',
      ids.isEmpty ? {'q': query} : {'ids': ids.toList()},
      cancel,
      stage: 'profile-artwork',
    );
    if (permission.isCancelled || cancel.isCancelled || !metadataEnabled) {
      return const [];
    }
    final page = result?['Page'];
    final rows = page is Map ? page['media'] : null;
    if (rows is! List) throw const FormatException('profile-artwork');
    return rows.whereType<Map<Object?, Object?>>().where((row) =>
        row['isAdult'] == false && (ids.isEmpty || ids.contains(row['id']))).toList();
  }

  static Future<List<Map<Object?,Object?>>?> _seriesCandidates(String title) async {
    if(title.trim().isEmpty||title.length>200||!metadataEnabled)return null;
    final query=AnimeTitleEvidence.withoutYear(title);
    if(query.isEmpty)return null;
    // Cache candidates, not a decision tied to one source's evidence.
    final key=sha256.convert(utf8.encode(query.toLowerCase()));
    final value=await _cached('series.title.v5.$key',(token) async {
      final result=await _query(r'query($q:String!){Page(page:1,perPage:12){media(search:$q,type:ANIME,isAdult:false){'
        +_seriesFields+'}}}',{'q':query},token,stage:'series');
      final page=result?['Page'];
      final rows=page is Map<Object?,Object?>?page['media']:null;
      return rows is List<Object?>?rows:null;
    },recommendation:false,ttl:const Duration(days:7));
    if(value is! List||!metadataEnabled)return null;
    return value.whereType<Map<Object?,Object?>>().toList();
  }

  static Future<Map<Object?,Object?>?> seriesInstallmentByTitle(String title,
      {Set<int> detailCounts=const {},int? artworkId,String? date,int? count,
       ExtensionDetail? detail,int? reportedId,bool Function()? current,
       void Function(List<OfficialInstallment>)? onConflict}) async {
    final source=detail??ExtensionDetail(title:title);
    bool active()=>metadataEnabled&&(current?.call()??true);
    final rows=<int,Map<Object?,Object?>>{};
    List<RankedRelease> ranked=const [];
    final names=<String>{title,...source.altTitles}.map(AnimeTitleEvidence.withoutYear)
      .where((name)=>name.isNotEmpty&&name.length<=200).toSet();
    for(final name in names.take(3)){
      if(!active())return null;
      final values=await _seriesCandidates(name);
      if(!active())return null;
      for(final row in values??const <Map<Object?,Object?>>[]){
        final parsed=OfficialInstallment.decode(row);
        if(parsed!=null)rows[parsed.id]=row;
      }
      ranked=DetailRanking.rank(rows.values.map(OfficialInstallment.decode).whereType<OfficialInstallment>(),
        source,detailCounts:detailCounts,artworkId:artworkId,date:date,count:count);
      if(ranked.isNotEmpty)break;
    }
    var chosen=DetailRanking.decide(ranked);
    if (chosen == null && detailCounts.length == 1 && active()) {
      // A playlist spanning installments must prove every boundary in the
      // official graph before it can identify a series or a multi-part season.
      final candidates = {
        for (final row in rows.values.map(OfficialInstallment.decode).whereType<OfficialInstallment>())
          row.id: row,
      };
      final possible = candidates.values.where((r) => r.regular && r.finished &&
          r.sequels.isNotEmpty && r.count != null &&
          r.count! < detailCounts.single && r.exactTitle(source.title) &&
          r.agreesWithDate(date) && (artworkId == null || r.id == artworkId) &&
          (reportedId == null || r.id == reportedId)).toList();
      if (possible.length == 1) {
        final root = possible.single;
        final graph = await OfficialSeriesLoader.load(root, (id) async =>
            candidates[id] ?? OfficialInstallment.decode(await seriesInstallmentById(id)),
            current: active);
        if (!active()) return null;
        if (graph.matchesWholePlaylist(source, reportedCount: count)) chosen = root;
      }
    }
    if(chosen==null&&ranked.length>=2&&ranked.length<=3&&ranked.every((r)=>r.eligible)){
      final id=await DetailCoverHash.match(source,ranked.map((e)=>e.release).toList());
      if(!active())return null;
      chosen=ranked.where((e)=>e.release.id==id).firstOrNull?.release;
    }
    if(chosen==null||reportedId!=null&&reportedId!=chosen.id){
      if(ranked.isNotEmpty&&active())onConflict?.call(ranked.take(3).map((e)=>e.release).toList());
      return null;
    }
    final row=rows[chosen.id];
    if(row==null||!active())return null;
    return _enrichSeries(row);
  }

  static Future<Map<dynamic, dynamic>?> lookup(String title, {bool recommendation = true}) async {
    final data = await _cached('title.${normalize(title)}', (token) async {
      final r = await _query(
        r'query($q:String){Page(page:1,perPage:8){media(search:$q,type:ANIME,isAdult:false){'
        + _fields + '}}}', {'q': title}, token);
      final list = r?['Page']?['media'] as List? ?? [];
      final matches = list.whereType<Map<dynamic, dynamic>>().where((m) => m['isAdult'] == false &&
          titles(m).any((t) => normalize(t) == normalize(title))).toList();
      return matches.length == 1 ? matches.single : null;
    }, recommendation: recommendation);
    return data is Map ? data : null;
  }

  /// Apply local evidence to public candidates. Candidate lists, rather than
  /// one source-specific decision, are cached so another source's episode
  /// count or year can never inherit the wrong season association.
  static Map<dynamic, dynamic>? resolveRecommendationTitle(
    Iterable<Map<dynamic, dynamic>> candidates,
    String title, {
    Iterable<String> aliases = const [],
    Set<int> episodeCounts = const {},
  }) {
    final year = HomeAnimeIdentity.titleYear(title);
    final rows = <int, Map<dynamic, dynamic>>{};
    for (final row in candidates) {
      final id = HomeAnimeIdentity.positiveId(row['id']);
      final candidateYear = HomeAnimeIdentity.mediaYear(row);
      final expectedCount = HomeAnimeIdentity.positiveId(row['episodes']);
      if (id == null ||
          row['isAdult'] != false ||
          year != null && candidateYear != null && year != candidateYear ||
          row['status'] == 'FINISHED' && episodeCounts.isNotEmpty &&
              expectedCount != null && !episodeCounts.contains(expectedCount))
        continue;
      rows[id] = row;
    }
    final names = {
      title,
      ...aliases,
    }.where((name) => name.trim().isNotEmpty).toList();
    final supported = HomeAnimeIdentity.uniqueMatch(
      rows.values,
      names,
      episodeCounts,
    );
    if (supported != null) return supported;
    final exact = rows.values
        .where(
          (row) => names.any(
            (name) => HomeAnimeIdentity.matchesTitle(
              name,
              titles(row),
              year: HomeAnimeIdentity.mediaYear(row),
            ),
          ),
        )
        .toList();
    // An uncorroborated unique alias is useful as a taste descriptor only.
    // Binding the source permanently still requires HomeAnimeIdentity evidence.
    return exact.length == 1 ? exact.single : null;
  }

  /// Resolve up to twenty titles with at most two four-title HTTP batches in
  /// flight. Counts and aliases stay local and only search titles reach AniList.
  static Future<Map<String, Map<dynamic, dynamic>>> lookupRecommendationTitles(
    Iterable<String> input, {
    Map<String, Set<int>> episodeCounts = const {},
    Map<String, List<String>> aliases = const {},
  }) async {
    final result = <String, Map<dynamic, dynamic>>{};
    if (!enabled) return result;
    final token = _token(true);
    bool active() => enabled && !token.isCancelled;
    final queries = <String, String>{};
    for (final title in input) {
      final key = normalize(title);
      if (key.isNotEmpty && title.length <= 200)
        queries.putIfAbsent(key, () => title);
      if (queries.length == 20) break;
    }
    String suffix(String key) =>
        'title.candidates.v2.${sha256.convert(utf8.encode(key))}';
    String cacheKey(String key) => 'sameeri.discovery.v3.rec.${suffix(key)}';
    void resolve(MapEntry<String, String> entry, Object? raw) {
      if (raw is! List) return;
      final row = resolveRecommendationTitle(
        raw.whereType<Map<dynamic, dynamic>>(),
        entry.value,
        aliases: aliases[entry.key] ?? const [],
        episodeCounts: episodeCounts[entry.key] ?? const {},
      );
      if (row != null) result[entry.key] = row;
    }

    final missing = <MapEntry<String, String>>[];
    final stale = <String, Object?>{};
    for (final entry in queries.entries) {
      Map<dynamic, dynamic>? saved;
      try {
        saved = await _readResponse(cacheKey(entry.key));
      } catch (_) {}
      if (!active()) return {};
      if (saved != null &&
          DiscoveryCachePolicy.usable(
            saved,
            suffix(entry.key),
            DateTime.now(),
          )) {
        resolve(entry, saved['data']);
      } else {
        missing.add(entry);
        if (saved != null &&
            DiscoveryCachePolicy.usable(
              saved,
              suffix(entry.key),
              DateTime.now(),
              stale: true,
            )) {
          stale[entry.key] = saved['data'];
        }
      }
    }
    Future<void> save(MapEntry<String, String> entry, List<dynamic> rows) async {
      resolve(entry, rows);
      if (!active()) return;
      try {
        await _writeResponse(
          cacheKey(entry.key),
          {
            'at': DateTime.now().millisecondsSinceEpoch,
            'data': rows.isEmpty ? null : rows,
          },
          token,
          true,
        );
      } catch (_) {
        /* The resolved descriptors do not depend on the cache. */
      }
    }

    Future<void> batch(List<MapEntry<String, String>> entries) async {
      if (!active() || entries.isEmpty) return;
      try {
        final declarations = <String>[], sections = <String>[];
        final variables = <String, dynamic>{};
        for (var i = 0; i < entries.length; i++) {
          declarations.add('\$q$i:String!');
          sections.add(
            't$i:Page(page:1,perPage:12){media(search:\$q$i,'
            'type:ANIME,isAdult:false){$_fields}}',
          );
          variables['q$i'] = AnimeTitleEvidence.withoutYear(entries[i].value);
        }
        final data = await _query(
          'query(${declarations.join(',')}){${sections.join(' ')}}',
          variables,
          token,
          stage: 'home-seeds',
        );
        if (!active()) return;
        if (data == null) throw StateError('Missing seed metadata');
        for (var i = 0; i < entries.length; i++) {
          final page = data['t$i'];
          final rows = page is Map ? page['media'] : null;
          if (rows is! List) throw StateError('Invalid seed metadata');
          await save(entries[i], rows);
        }
      } catch (_) {
        // A rejected combined GraphQL query can still succeed individually.
        // Fallback remains bounded and preserves local disambiguation evidence.
        for (final entry in entries) {
          if (!active()) return;
          try {
            final data = await _query(
              r'query($q:String!){Page(page:1,perPage:12){media(search:$q,'
              'type:ANIME,isAdult:false){$_fields}}}',
              {'q': AnimeTitleEvidence.withoutYear(entry.value)},
              token,
              stage: 'home-seed-fallback',
            );
            final rows = data?['Page']?['media'];
            if (!active()) return;
            if (rows is! List) throw StateError('Invalid seed metadata');
            await save(entry, rows);
          } catch (_) {
            if (active()) resolve(entry, stale[entry.key]);
          }
        }
      }
    }

    for (var offset = 0; offset < missing.length && active(); offset += 8) {
      await Future.wait([
        for (var i = offset; i < missing.length && i < offset + 8; i += 4)
          batch(missing.skip(i).take(4).toList()),
      ]);
    }
    if (active()) unawaited(pruneCache());
    return active() ? result : <String, Map<dynamic, dynamic>>{};
  }

  static Future<Map<Object?, Object?>?> trailerMediaById(int id,
      {bool recommendation = false}) async {
    if (id <= 0 || !_allowed(recommendation)) return null;
    final value = await _cached('trailer.media.$id', (token) async {
      final data = await _query(r'query($id:Int!){Media(id:$id,type:ANIME,isAdult:false){' +
        _seriesFields + ' seasonYear trailer{id site}}}', {'id': id}, token, stage: 'detail-trailer');
      final row = data?['Media'];
      return row is Map<Object?, Object?> && row['id'] == id && row['isAdult'] == false ? row : null;
    }, recommendation: recommendation);
    return value is Map<Object?, Object?> && _allowed(recommendation) ? value : null;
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
      for (final edge in edges.whereType<Map<dynamic, dynamic>>()) {
        final relation = edge['relationType'];
        if (relation == 'ADAPTATION' || relation == 'SOURCE' || relation == 'CHARACTER') continue;
        add(edge['node'], caption: relation is String ? relation : '');
      }
    }
    final recommendations = data['recommendations'];
    final rows = recommendations is Map ? recommendations['nodes'] : null;
    if (rows is List) {
      for (final row in rows.whereType<Map<dynamic, dynamic>>()) { add(row['mediaRecommendation']); }
    }
    return result.values.take(24).toList(growable: false);
  }

  static Future<List<Map<dynamic, dynamic>>> popular() async {
    final data = await _cached('popular', (token) async {
      final r = await _query(
        '{Page(page:1,perPage:35){media(type:ANIME,isAdult:false,sort:POPULARITY_DESC){'
        + _fields + '}}}', <String, dynamic>{}, token);
      return r?['Page']?['media'] ?? [];
    }, recommendation: true);
    return data is List ? data.whereType<Map<dynamic, dynamic>>().where((m) => m['isAdult'] == false).toList() : [];
  }

  /// An independent public reference spans decades and shallow/deep popularity
  /// pages. It does not depend on the candidate pool or the user's profile.
  /// Persist only aggregate feature counts; the fetched titles are not stored.
  static Future<TraitFrequency?> globalTraitFrequency() async {
    if (!enabled) return null;
    final raw = await _cached(
      'global.trait.frequency.v2',
      (token) async {
        const decades = [1980, 1990, 2000, 2010, 2020];
        const pages = [1, 4, 8];
        final catalog = <Map<dynamic, dynamic>>[];
        Future<void> sample(int page) async {
          final sections = decades
              .map(
                (year) =>
                    'y$year:Page(page:$page,perPage:20){media(type:ANIME,isAdult:false,'
                    'startDate_greater:${(year - 1) * 10000 + 1231},'
                    'startDate_lesser:${(year + 10) * 10000 + 101},sort:POPULARITY_DESC){'
                    'id isAdult genres format seasonYear episodes '
                    'studios{nodes{name isAnimationStudio}} '
                    'tags{name rank isAdult isMediaSpoiler isGeneralSpoiler}}}',
              )
              .join(' ');
          try {
            final response = await _query(
              '{$sections}',
              {},
              token,
              stage: 'trait-reference',
            );
            if (!enabled || token.isCancelled) return;
            for (final year in decades) {
              final section = response?['y$year'];
              final rows = section is Map ? section['media'] : null;
              if (rows is List) catalog.addAll(rows.whereType<Map<dynamic, dynamic>>());
            }
          } catch (_) {
            /* A valid independent partial sample remains useful. */
          }
        }

        for (
          var i = 0;
          i < pages.length && enabled && !token.isCancelled;
          i += 2
        ) {
          await Future.wait(pages.skip(i).take(2).map(sample));
        }
        final reference = TraitFrequency.fromCatalog(catalog);
        if (reference.documents < TraitFrequency.minimumDocuments ||
            reference.counts.isEmpty) {
          throw StateError('Insufficient reference catalog');
        }
        return reference.toJson();
      },
      recommendation: true,
      ttl: const Duration(days: 7),
    );
    return enabled ? TraitFrequency.fromJson(raw) : null;
  }

  static const homeCatalogTtl = Duration(hours: 1);
  static const homeReleaseWindow = Duration(days: 90);
  static const _episodeFormats = {'TV', 'TV_SHORT', 'ONA', 'OVA', 'SPECIAL'};
  static const _announcementFields = 'startDate{year month day} id isAdult episodes seasonYear format status '
      'description(asHtml:false) title{romaji english native userPreferred} coverImage{large}';

  /// Fetch the heavier cast and production data only for the selected card.
  /// The ID comes from the announcements rail, never a fuzzy title match.
  static Future<Map<dynamic, dynamic>?> announcement(int id, {bool refresh = false}) async {
    if (id <= 0) return null;
    final result = await _cached('anime.id.announcement.v1.$id', (token) async {
      final data = await _query(r'''
        query($id: Int!) {
          Media(id: $id, type: ANIME, isAdult: false) {
            id isAdult status format source season seasonYear episodes popularity
            title { romaji english native } synonyms
            startDate { year month day }
            description(asHtml: false)
            coverImage { large extraLarge } bannerImage
            genres trailer { id site thumbnail }
            relations { edges { relationType node { type } } }
            studios { nodes { name isAnimationStudio } }
            staff(perPage: 25, sort: RELEVANCE) { edges { role node { name { full } } } }
            characters(role: MAIN, perPage: 8, sort: RELEVANCE) {
              edges {
                node { name { full } image { medium } }
                voiceActors(language: JAPANESE) { name { full } }
              }
            }
          }
        }
      ''', {'id': id}, token, stage: 'announcement');
      final media = data?['Media'];
      if (media is! Map || media['id'] != id || media['isAdult'] != false) {
        throw const FormatException('Invalid announcement');
      }
      return media;
    }, recommendation: true, ttl: homeCatalogTtl, refresh: refresh);
    return result is Map && result['id'] == id && result['isAdult'] == false ? result : null;
  }

  /// Only opted-in reminders that have rotated out of the home catalog need
  /// an additional request. The caller batches them at most once per refresh.
  static Future<List<Map<dynamic, dynamic>>> announcementUpdates(List<int> ids) async {
    if (ids.isEmpty || !enabled) return const [];
    final token = _recommendToken;
    final result = await _query(r'''
      query($ids: [Int]) {
        Page(perPage: 50) {
          media(id_in: $ids, type: ANIME, isAdult: false) {
            id isAdult status episodes startDate { year month day }
          }
        }
      }
    ''', {'ids': ids}, token, stage: 'announcement-updates');
    final page = result?['Page'];
    final rows = page is Map ? page['media'] : null;
    if (token.isCancelled || !enabled || rows is! List) return const [];
    return rows.whereType<Map<dynamic, dynamic>>().where((m) =>
        m['isAdult'] == false && ids.contains(m['id'])).toList();
  }

  /// Public catalog queries send dates only and use the existing online permission.
  static Future<HomeCatalogData?> homeCatalog({bool refresh = false}) async {
    var stale = false;
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final after = today.subtract(homeReleaseWindow);
    int dateKey(DateTime day) => day.year * 10000 + day.month * 100 + day.day;
    final lower = dateKey(after);
    final upper = dateKey(today.add(const Duration(days: 1)));
    final previous = JiruHubStorage.settings.get(_homeCacheKey);
    final saved = previous is Map ? previous['data'] : null;
    final needsAnnounced = saved is Map && saved['announced'] is! List;

    final data = await _cached('home.catalog.v1', (token) async {
      final result = await _query(
        r'query($after:FuzzyDateInt!,$before:FuzzyDateInt!,$yesterday:FuzzyDateInt!){'
        r'recent:Page(page:1,perPage:30){media(type:ANIME,isAdult:false,'
        'format_in:[${_episodeFormats.join(',')}],status_in:[RELEASING,FINISHED,HIATUS],'
        r'startDate_greater:$after,startDate_lesser:$before,sort:START_DATE_DESC){'
        'startDate{year month day} nextAiringEpisode{episode} externalLinks{site url type} ' + _fields + '}}'
        'trending:Page(page:1,perPage:30){media(type:ANIME,isAdult:false,status:RELEASING,sort:TRENDING_DESC){'
        + _fields + '}}'
        'scheduled:Page(page:1,perPage:8){media(type:ANIME,isAdult:false,status:NOT_YET_RELEASED,'
        r'startDate_greater:$yesterday,'
        'format_in:[${_episodeFormats.join(',')},MOVIE],sort:[START_DATE,POPULARITY_DESC]){$_announcementFields}}'
        'announced:Page(page:1,perPage:12){media(type:ANIME,isAdult:false,status:NOT_YET_RELEASED,'
        'format_in:[${_episodeFormats.join(',')},MOVIE],sort:POPULARITY_DESC){$_announcementFields}}}',
        {'after': lower, 'before': upper, 'yesterday': dateKey(today.subtract(const Duration(days: 1)))}, token);
      final recent = result?['recent'];
      final trending = result?['trending'];
      final announced = result?['announced'];
      final scheduled = result?['scheduled'];
      if (recent is! Map || recent['media'] is! List ||
          trending is! Map || trending['media'] is! List ||
          announced is! Map || announced['media'] is! List ||
          scheduled is! Map || scheduled['media'] is! List) {
        throw StateError('Invalid AniList catalog');
      }
      return {'recent': recent['media'], 'trending': trending['media'],
        'announced': [...scheduled['media'] as List, ...announced['media'] as List]};
    }, recommendation: true, ttl: homeCatalogTtl, refresh: refresh || needsAnnounced, onStale: () => stale = true);

    return _selectHomeCatalog(data,lower:lower,upper:upper,stale:stale);
  }

  /// Render the last valid public catalog while refreshing it. Reuses
  /// the existing disk cache and the same date/adult/duplicate filters.
  static HomeCatalogData? cachedHomeCatalog(){
    try{
      if(!enabled)return null;
      final saved=JiruHubStorage.settings.get(_homeCacheKey);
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
    List<Map<dynamic, dynamic>> select(Object? source, bool Function(Map<dynamic, dynamic>) include) {
      if (source is! List) return [];
      final items = <Map<dynamic, dynamic>>[];
      for (final item in source.whereType<Map<dynamic, dynamic>>()) {
        final id = item['id'];
        if (id is! int || id <= 0 || item['isAdult'] != false || titles(item).isEmpty) continue;
        if (!include(item)) continue;
        if (seen.add(id)) items.add(item);
        if (items.length == 12) break;
      }
      return items;
    }

    final recent = select(data['recent'], (item) {
      final date = _releaseDateKey(item['startDate']);
      return date != null && date > lower && date < upper &&
          _episodeFormats.contains(item['format']) && publishedEpisodes(item) > 0;
    });
    final announced = select(data['announced'], (item) => item['status'] == 'NOT_YET_RELEASED' &&
        (_episodeFormats.contains(item['format']) || item['format'] == 'MOVIE'));
    final trending = select(data['trending'], (item) => item['status'] == 'RELEASING');
    return (recent: recent, trending: trending, announced: announced, stale: stale);
  }

  static int publishedEpisodes(Map<dynamic, dynamic> item) {
    final status = item['status'];
    final count = HomeAnimeIdentity.positiveId(item['episodes']);
    if (status == 'FINISHED') return count ?? 0;
    final next = item['nextAiringEpisode'];
    if ((status != 'RELEASING' && status != 'HIATUS') || next is! Map) return 0;
    final aired = (HomeAnimeIdentity.positiveId(next['episode']) ?? 1) - 1;
    return count == null ? aired : aired.clamp(0, count);
  }

  /// Reuse metadata fetched with the Home discovery permission. New title
  /// requests use the separate, explicit Discover metadata permission.
  static Iterable<Map<dynamic, dynamic>> get cachedCatalogMedia sync* {
    if (!enabled) return;
    final saved = JiruHubStorage.settings.get(_homeCacheKey);
    final catalog = saved is Map&&DiscoveryCachePolicy.usable(saved,'home.catalog.v1',DateTime.now(),stale:true)
      ? saved['data'] : null;
    if (catalog is Map) {
      for (final rows in [catalog['recent'], catalog['trending']]) {
        if (rows is List) yield* rows.whereType<Map<dynamic, dynamic>>();
      }
    }
    yield* _candidatePools.cachedMedia;
  }

  static bool get discoverMetadataEnabled =>
      JiruHubStorage.getSetting(SettingKey.discoverOnlineMetadata) == true;

  /// Only the submitted catalogue query is sent. Keep these pages in the
  /// active screen, outside recommendation history and the disk cache.
  static Future<AniListPage> browse(AniListFilter filter, int page, CancelToken token) async {
    if (!discoverMetadataEnabled || token.isCancelled) throw StateError('Discover inactive');
    final result = await _query(AniListCatalog.query, AniListCatalog.variables(filter, page),
        token, stage: 'catalog');
    if (!discoverMetadataEnabled || token.isCancelled) throw StateError('Discover inactive');
    return AniListCatalog.parse(result?['Page']);
  }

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
    final query = 'query(${declarations.join(',')}){${sections.join(' ')}}';
    Future<Map<dynamic, dynamic>?> request(String value) =>
        _query(value, variables, token, stage: 'discover');
    Map<dynamic, dynamic>? data;
    try {
      data = await request(query);
    } catch (error) {
      if (token.isCancelled || !discoverMetadataEnabled) return [];
      final body = error is DioException ? error.response?.data : null;
      final tooComplex = error is FormatException ||
          (error is DioException && error.response?.statusCode == 400 &&
           body is Map && graphQLErrorCategory(body['errors']) == 'query-complexity');
      if (!tooComplex) rethrow;
      // Retry once without the nested graph and expensive optional fields.
      const compact = 'id isAdult episodes seasonYear startDate{year month day} '
          'title{romaji english native} synonyms genres coverImage{large}';
      data = await request(query.replaceAll(fields, compact));
    }
    if (token.isCancelled || !discoverMetadataEnabled) return [];
    if (data == null) throw StateError('Invalid Discover metadata response');
    return decodeDiscoverBatch(data, queries);
  }

  static List<Map<dynamic, dynamic>> decodeDiscoverBatch(
    Map<dynamic, dynamic> pages, List<String> queries,
  ) {
    final rows = discoverPages(pages, queries.length);
    final completed = <String>{};
    for (var i = 0; i < queries.length; i++) {
      final page = pages['t$i'];
      final media = page is Map ? page['media'] : null;
      // GraphQL can return null entries alongside usable results. A valid
      // empty page is complete, but a damaged page must remain retryable.
      if (media is List && media.every((row) =>
          row is Map && row['id'] is int && (row['id'] as int) > 0 && row['isAdult'] is bool)) {
        completed.add(queries[i]);
      }
    }
    if (completed.length < queries.length) throw PartialDiscoverMetadata(rows, completed);
    return rows;
  }

  static List<Map<dynamic, dynamic>> discoverPages(Map<dynamic, dynamic> data, int count) {
    final result = <int, Map<dynamic, dynamic>>{};
    var validPages = 0;
    for (var i = 0; i < count; i++) {
      final page = data['t$i'];
      final rows = page is Map ? page['media'] : null;
      if (rows is! List) continue;
      validPages++;
      for (final row in rows.whereType<Map<dynamic, dynamic>>()) {
        final id = row['id'];
        if (id is int && id > 0 && row['isAdult'] == false) result[id] = row;
      }
    }
    if (validPages == 0) throw StateError('Invalid Discover metadata page');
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

  static final _candidatePools = CandidatePoolService(
    query: (stage, text, variables, token) =>
        _query(text, variables, token, stage: stage),
    readCache: _readResponse,
    writeCache: (key, saved, token) => _writeResponse(key, saved, token, true),
    allowed: () => enabled,
    rankingFields: _rankingFields,
    onChanged: () => catalogChanges.value++,
    onDiagnostic: (category) => logger.warning('[AniList:pool] $category'),
  );

  static const poolBatchSize = CandidatePoolService.batchSize;

  static Future<CandidatePool> recommendationPool(
    Iterable<int> seedIds, {
    required bool adultAllowed,
    bool refresh = false,
    Map<String, double> affinityTraits = const {},
    int rotation = 0,
    RecommendationConfig config = const RecommendationConfig(),
  }) => _candidatePools.load(
    seedIds,
    adultAllowed: adultAllowed,
    token: _token(true),
    refresh: refresh,
    affinityTraits: affinityTraits,
    rotation: rotation,
    config: config,
  );

  /// Seed descriptors are cached by public ID. Reopening Home reads the disk
  /// cache; missing IDs share one bounded GraphQL request rather than 20 calls.
  static Future<List<Map<dynamic, dynamic>>> publicAnimeByIds(Iterable<int> ids) async {
    final selected = ids.where((id) => id > 0).toSet().take(20).toList();
    if (selected.isEmpty || !enabled) return [];
    final token = _token(true);
    bool active() => enabled && !token.isCancelled;
    final result = <int, Map<dynamic, dynamic>>{};
    final stale = <int, Map<dynamic, dynamic>>{};
    final missing = <int>[];
    String suffix(int id) => 'anime.id.v1.$id';
    String key(int id) => 'sameeri.discovery.v3.rec.${suffix(id)}';
    for (final id in selected) {
      Map<dynamic, dynamic>? saved;
      try {
        saved = await _readResponse(key(id));
      } catch (_) {}
      if (!active()) return [];
      final data = saved?['data'];
      final valid = data is Map && data['id'] == id && data['isAdult'] is bool;
      if (saved != null &&
          valid &&
          DiscoveryCachePolicy.usable(saved, suffix(id), DateTime.now())) {
        result[id] = data;
      } else {
        missing.add(id);
        if (saved != null &&
            valid &&
            DiscoveryCachePolicy.usable(
              saved,
              suffix(id),
              DateTime.now(),
              stale: true,
            ))
          stale[id] = data;
      }
    }
    if (missing.isNotEmpty && active()) {
      try {
        final data = await _query(
          r'query($ids:[Int!]){Page(page:1,perPage:20){media(type:ANIME,id_in:$ids){' +
              _fields +
              '}}}',
          {'ids': missing},
          token,
          stage: 'home-seed-ids',
        );
        if (!active()) return [];
        final rows = data?['Page']?['media'];
        if (rows is! List) throw StateError('Invalid seed ID metadata');
        for (final row in rows.whereType<Map<dynamic, dynamic>>()) {
          final id = row['id'];
          if (id is! int || !missing.contains(id) || row['isAdult'] is! bool)
            continue;
          result[id] = row;
          try {
            await _writeResponse(
              key(id),
              {'at': DateTime.now().millisecondsSinceEpoch, 'data': row},
              token,
              true,
            );
          } catch (_) {
            /* Metadata remains usable if disk persistence fails. */
          }
        }
        unawaited(pruneCache());
      } catch (_) {
        if (active()) result.addAll(stale);
      }
    }
    return active()
        ? [
            for (final id in selected)
              if (result.containsKey(id)) result[id]!,
          ]
        : [];
  }
}
