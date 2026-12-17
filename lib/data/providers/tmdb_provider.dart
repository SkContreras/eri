import 'package:jiruhub/data/services/anime_title_evidence.dart';
import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/models/tmdb.dart' as tmdb_model;
import 'package:jiruhub/models/detail_media.dart';
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:tmdb_api/tmdb_api.dart';

enum TmdbCredentialCheck { missing, invalidFormat, accepted, rejected, rateLimited, notConfigured, unavailable }

typedef TmdbChoice=({int id,String type,String title,String? date,String? poster,int score});
class TmdbApi {
  static final _dio = Dio(BaseOptions(
    baseUrl: TmdbCredential.baseUrl,
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 6),
  ));
  static final _images = Images();

  static Future<TmdbCredentialCheck> checkCredential(Object? value, {Dio? client}) async {
    if (value == null || value is String && value.trim().isEmpty) {
      return TmdbCredentialCheck.missing;
    }
    final credential = TmdbCredential.parse(value);
    if (credential == null) return TmdbCredentialCheck.invalidFormat;

    try {
      final response = await credential.get<dynamic>(
        client ?? _dio, 'configuration');
      if (response.data is! Map) return TmdbCredentialCheck.unavailable;
      return response.statusCode == 200 && response.data?['images'] is Map
          ? TmdbCredentialCheck.accepted : TmdbCredentialCheck.unavailable;
    } on DioException catch (error) {
      return switch (error.response?.statusCode) {
        404 || 503 when value == TmdbCredential.managed => TmdbCredentialCheck.notConfigured,
        401 || 403 => TmdbCredentialCheck.rejected,
        429 => TmdbCredentialCheck.rateLimited,
        _ => TmdbCredentialCheck.unavailable,
      };
    }
  }

  static Future<Map<String, dynamic>> _get(
      String path, Map<String, dynamic> query, {CancelToken? cancelToken}) async {
    final credential = TmdbCredential.parse(
      JiruHubStorage.getSetting(SettingKey.tmdbKey));
    if (credential == null) {
      throw const FormatException('La credencial de TMDB tiene un formato inválido.');
    }
    final language = JiruHubStorage.getSetting(SettingKey.language) as String? ?? 'en-US';
    try {
      final response = await credential.get<Map<String, dynamic>>(
        _dio, path, query: {'language': language, ...query}, cancelToken: cancelToken);
      final data = response.data;
      if (data == null) throw StateError('TMDB devolvió una respuesta vacía.');
      return data;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      // Forward only the status, never the authenticated request or its URL.
      final status = error.response?.statusCode;
      throw StateError(status == null
          ? 'No se pudo conectar con TMDB.'
          : 'TMDB respondió con HTTP $status.');
    }
  }

  static Future<tmdb_model.TMDBDetail?> getDetailBySearch(
    String keyword, {
    int page = 1,
  }) async {
    final result = await search(
      keyword,
      page: page,
    );
    // print(result);
    final results = result["results"];
    if(results is! List<Object?>||results.isEmpty)return null;
    final row=results.first;
    if(row is! Map<Object?,Object?>)return null;
    final id=row['id'],type=row['media_type'];
    if(id is! int||id<=0||type is! String||!const {'tv','movie'}.contains(type))return null;
    return getDetail(id,type);
  }

  static List<TmdbChoice> rankAnime(Iterable<Map<Object?,Object?>> rows,Iterable<String> aliases,
      {String? format,String? date}){
    final type=switch(format?.toUpperCase()){
      'MOVIE'=>'movie','TV'||'TV_SHORT'||'ONA'=>'tv',_=>null,
    };
    final names=aliases.map(SeasonTitle.key).where((k)=>k.isNotEmpty).toSet();
    final candidates=<(String,int),TmdbChoice>{};
    for(final row in rows){
      final media=row['media_type'],id=row['id'],genres=row['genre_ids'];
      if((media!='tv'&&media!='movie')||type!=null&&type!=media||
         row['adult']==true||id is! int||id<=0)continue;
      if(genres is List&&genres.isNotEmpty&&!genres.contains(16))continue;
      final titles=[row['name'],row['original_name'],row['title'],row['original_title']]
        .whereType<String>().where((t)=>t.isNotEmpty);
      if(!titles.any((t)=>names.contains(SeasonTitle.key(t))))continue;
      final release=row[media=='tv'?'first_air_date':'release_date'];
      final start=release is String&&release.length==10?release:null;
      var score=40+(type==media?20:0)+(genres is List&&genres.contains(16)?25:0);
      if(date!=null&&date.length>=4&&start!=null){
        if(AnimeTitleEvidence.samePremiere(date,start)){score+=40;}
        else if(start.startsWith(date.substring(0,4))){score+=30;}
        else{continue;}
      }
      final poster=row['poster_path'];
      candidates[(media as String,id)]=(id:id,type:media,title:titles.first,
        date:start,poster:poster is String?poster:null,score:score);
    }
    return candidates.values.toList()..sort((a,b)=>b.score.compareTo(a.score));
  }

  static Future<tmdb_model.TMDBDetail?> getAnimeSeriesDetail(String title,
      {Iterable<String> aliases=const [],String? format,String? date,int? count,
       int? mappedId,void Function(List<TmdbChoice>)? onConflict,
       bool Function()? current})async{
    if(TmdbCredential.parse(JiruHubStorage.getSetting(SettingKey.tmdbKey))==null)return null;
    bool active()=>current?.call()??true;
    final names=<String>{for(final raw in [title,...aliases])...[
      AnimeTitleEvidence.withoutYear(raw),
      SeasonTitle.parse(AnimeTitleEvidence.withoutYear(raw),allowRoman:true).base,
    ]}..removeWhere((n)=>n.isEmpty||n.length>200);
    final year=date??AnimeTitleEvidence.year(title)?.toString();
    if(mappedId!=null&&mappedId!=0&&active()){
      try{
        final result=await getDetail(mappedId.abs(),mappedId<0?'movie':'tv');
        final premiere=result.releaseDate;
        if(active()&&(year==null||AnimeTitleEvidence.datesAgree(year,premiere)||
            year.length>=4&&premiere.startsWith(year.substring(0,4)))&&
            SeasonResolver.aliases(result).any((a)=>names.any((n)=>SeasonTitle.key(n)==SeasonTitle.key(a))))return result;
      }catch(_){/* An unavailable crosswalk can still use alias search. */}
    }
    final results=<Map<Object?,Object?>>[];
    for(final name in names.take(4)){
      if(!active())return null;
      final rows=(await search(name))['results'];
      if(rows is List)results.addAll(rows.whereType<Map<Object?,Object?>>());
    }
    if(!active())return null;
    final ranked=rankAnime(results,names,format:format,date:year);
    if(ranked.isEmpty)return null;
    final loaded=<(String,int),tmdb_model.TMDBDetail>{};
    bool clear()=>ranked.length==1||ranked.first.score-ranked[1].score>=25;
    if(!clear()&&count!=null&&ranked.length<=3&&ranked.every((r)=>r.type=='tv')){
      for(var i=0;i<ranked.length;i++){
        final row=ranked[i];
        if(!active())return null;
        try{
          final value=await getDetail(row.id,row.type);
          loaded[(row.type,row.id)]=value;
        }catch(_){break;}
      }
      if(loaded.length==ranked.length&&loaded.values.every((d)=>d.seasonEpisodeCounts[1]!=null)){
        for(var i=0;i<ranked.length;i++){
          final row=ranked[i];
          if(loaded[(row.type,row.id)]!.seasonEpisodeCounts[1]==count){
            ranked[i]=(id:row.id,type:row.type,title:row.title,date:row.date,
              poster:row.poster,score:row.score+25);
          }
        }
        ranked.sort((a,b)=>b.score.compareTo(a.score));
      }
    }
    if(!active())return null;
    if(!clear()){
      onConflict?.call(ranked.take(3).toList());
      return null;
    }
    final best=ranked.first;
    return loaded[(best.type,best.id)]??await getDetail(best.id,best.type);
  }

  static Future<tmdb_model.TMDBDetail> getDetail(
    int id,
    String mediaType,
  ) async {
    final type = mediaType == 'movie' ? 'movie' : 'tv';
    final data = await _get('$type/$id', {'append_to_response': 'credits,images,alternative_titles'});
    return detailFromResponse(id,type,data);
  }

  static tmdb_model.TMDBDetail detailFromResponse(int id,String mediaType,
      Map<String,dynamic> data) {
    final type=mediaType=='movie'?'movie':'tv';
    final remoteId=data['id'];
    if(remoteId is! int||remoteId!=id)throw StateError('Invalid TMDB identity');
    String text(Object? value)=>value is String?value:'';
    String? optional(Object? value)=>value is String&&value.isNotEmpty?value:null;
    List<Map<Object?,Object?>> rows(Object? raw)=>raw is List<Object?>
      ?raw.whereType<Map<Object?,Object?>>().toList():const [];
    Object? field(Object? raw,String key)=>raw is Map<Object?,Object?>?raw[key]:null;
    final seasons=rows(data['seasons']);
    final runtime=data['runtime'],runTimes=data['episode_run_time'];
    return tmdb_model.TMDBDetail(
      id:remoteId,mediaType:type,
      title:text(data['title']??data['name']),
      cover:text(data['poster_path']??data['profile_path']),
      backdrop:optional(data['backdrop_path']),
      genres:rows(data['genres']).map((e)=>text(e['name'])).where((s)=>s.isNotEmpty).toList(),
      languages:rows(data['spoken_languages']).map((e)=>text(e['name'])).where((s)=>s.isNotEmpty).toList(),
      images:rows(field(data['images'],'backdrops')).map((e)=>text(e['file_path'])).where((s)=>s.isNotEmpty).toList(),
      overview:optional(data['overview']),status:text(data['status']),
      casts:[for(final e in rows(field(data['credits'],'cast')))
        if(e['id'] is int)tmdb_model.TMDBCast(id:e['id'] as int,name:text(e['name']),
          profilePath:optional(e['profile_path']),character:text(e['character']))],
      releaseDate:text(data['release_date']??data['first_air_date']),
      runtime:runtime is int?runtime:runTimes is List<Object?>?runTimes.whereType<int>().firstOrNull??0:0,
      originalTitle:text(data['original_title']??data['original_name']),
      seasonNumbers:seasons.map((s)=>s['season_number']).whereType<int>()
        .where((n)=>n>=0).toSet().toList()..sort(),
      seasonAirDates:tmdb_model.TMDBDetail.readSeasonDates({
        for(final s in seasons)if(s['season_number'] is int)s['season_number']:s['air_date'],
      }),
      seasonEpisodeCounts:tmdb_model.TMDBDetail.readSeasonCounts({
        for(final s in seasons)if(s['season_number'] is int)s['season_number']:s['episode_count'],
      }),
      seasonCovers:tmdb_model.TMDBDetail.readSeasonText({
        for(final s in seasons)if(s['season_number'] is int)s['season_number']:s['poster_path'],
      }),
      seasonTitles:tmdb_model.TMDBDetail.readSeasonText({
        for(final s in seasons)if(s['season_number'] is int)s['season_number']:s['name'],
      }),
      seasonOverviews:tmdb_model.TMDBDetail.readSeasonText({
        for(final s in seasons)if(s['season_number'] is int)s['season_number']:s['overview'],
      }),
      alternativeTitles:rows(field(data['alternative_titles'],type=='movie'?'titles':'results'))
        .map((row)=>text(row['title'])).where((title)=>title.trim().isNotEmpty).toSet().toList(),
    )..credits = tmdb_model.DetailCredits.read(data);
  }

  static Future<List<DetailWork>> companyWorks(int id, CancelToken token) async {
    if (id <= 0) return const [];
    Future<List<DetailWork>> discover(String kind) async {
      final data = await _get('discover/$kind', {
        'with_companies': id,
        'with_genres': 16,
        'include_adult': false,
      }, cancelToken: token);
      return DetailWork.fromTmdb(data['results'], mediaType: kind);
    }

    final results = await Future.wait([discover('tv'), discover('movie')]);
    return results.expand((list) => list).toList();
  }

  static Future<DetailMediaExtras> getDetailExtras(int id, String type,
      {CancelToken? cancelToken}) async {
    if (id <= 0 || !const {'tv', 'movie'}.contains(type)) return const DetailMediaExtras();
    Future<Map<String, dynamic>> optional(String path, Map<String, dynamic> query) async {
      try {
        return await _get(path, query, cancelToken: cancelToken);
      } catch (_) {
        return const {};
      }
    }

    final language = JiruHubStorage.getSetting(SettingKey.language) as String? ?? 'en';
    final responses = await Future.wait([
      optional('$type/$id/images', {'include_image_language': '${language.split('-').first},en,ja,null'}),
      optional('$type/$id/recommendations', {}),
    ]);
    List<String> images(String field, String size) {
      final rows = responses.first[field];
      if (rows is! List) return const [];
      return rows.whereType<Map<dynamic, dynamic>>().map((row) => DetailWork.image(row['file_path'], size: size))
          .whereType<String>().toSet().take(16).toList(growable: false);
    }
    var related = DetailWork.fromTmdb(responses.last['results'], mediaType: type, limit: 20);
    if (related.isEmpty && cancelToken?.isCancelled != true) {
      final similar = await optional('$type/$id/similar', {});
      related = DetailWork.fromTmdb(similar['results'], mediaType: type, limit: 20);
    }
    return DetailMediaExtras(
      backdrops: images('backdrops', 'w780'),
      posters: images('posters', 'w500'),
      related: related.where((work) => work.id != id || work.type != type).toList(growable: false),
    );
  }

  static Future<DetailPerson> getPerson(int id) async {
    if (id <= 0) throw ArgumentError.value(id);
    final data = await _get('person/$id', {'append_to_response': 'combined_credits'});
    if (data['id'] != id) throw StateError('Invalid TMDB person');
    final credits = data['combined_credits'];
    var biography = DetailWork.text(data['biography']);
    final language = JiruHubStorage.getSetting(SettingKey.language) as String? ?? 'en';
    if (biography.isEmpty && language.split('-').first != 'en') {
      try {
        final english = await _get('person/$id', {'language': 'en-US'});
        if (english['id'] == id) biography = DetailWork.text(english['biography']);
      } catch (_) {
        // A missing translation should not prevent showing credits.
      }
    }
    return DetailPerson(
      name: DetailWork.text(data['name']),
      biography: biography,
      headshot: DetailWork.image(data['profile_path'], size: 'w500'),
      born: DetailWork.text(data['birthday']),
      birthplace: DetailWork.text(data['place_of_birth']),
      works: DetailWork.fromTmdb(credits is Map ? credits['cast'] : null),
    );
  }

  /// Requested only after the user chooses the matching season. Do not
  /// send the extension's episode URLs, headers or playback history to TMDB.
  static Future<Map<int, TmdbEpisodeArtwork>> getSeasonEpisodes(int id, int season, {CancelToken? cancelToken}) async {
    if(id<=0||season<0) return {};
    final data=await _get('tv/$id/season/$season',{}, cancelToken: cancelToken);
    if(data['season_number']!=season||data['episodes'] is! List)return {};
    return TmdbEpisodeArtwork.decodeRows(data['episodes']);
  }

  static Future<Map<String, dynamic>> search(String keyword, {int page = 1, CancelToken? cancelToken}) {
    return _get('search/multi', {
      'query': keyword,
      'page': page,
      'include_adult': false,
    }, cancelToken: cancelToken);
  }

  static String? getImageUrl(String path, {String size = ImageSizes.ORIGINAL}) {
    return _images.getUrl(path, size: size);
  }
}


class TmdbEpisodeArtwork {
  const TmdbEpisodeArtwork({this.title,this.still,this.durationSeconds,this.overview});
  final String? title,still,overview;
  final int? durationSeconds;

  static Map<int,TmdbEpisodeArtwork> decodeRows(Object? raw) {
    if(raw is! List)return {};
    final result=<int,TmdbEpisodeArtwork>{};
    final duplicates=<int>{};
    for(final row in raw.take(2000)){
      if(row is! Map)continue;
      final n=row['episode_number'];
      if(n is! int||n<=0)continue;
      if(result.containsKey(n)){duplicates.add(n);continue;}
      final name=row['name'],path=row['still_path'],runtime=row['runtime'];
      final overview = DetailWork.text(row['overview']);
      result[n]=TmdbEpisodeArtwork(
        overview: overview.isEmpty ? null : overview.substring(0, overview.length.clamp(0, 600)),
        title:name is String&&name.trim().isNotEmpty?name.trim():null,
        still:path is String&&RegExp(r'^/[A-Za-z0-9_.-]+$').hasMatch(path)
          ?TmdbApi.getImageUrl(path,size:'w300'):null,
        durationSeconds:runtime is int&&runtime>0&&runtime<=600?runtime*60:null);
    }
    for(final n in duplicates){result.remove(n);}
    return result;
  }
}
