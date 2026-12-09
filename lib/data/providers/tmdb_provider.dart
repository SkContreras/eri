import 'package:dio/dio.dart';
import 'package:jiruhub/data/providers/tmdb_credential.dart';
import 'package:jiruhub/models/tmdb.dart' as tmdb_model;
import 'package:jiruhub/data/services/season_resolver.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:tmdb_api/tmdb_api.dart';

enum TmdbCredentialCheck { missing, invalidFormat, accepted, rejected, rateLimited, unavailable }

class TmdbApi {
  static final _dio = Dio(BaseOptions(
    baseUrl: TmdbCredential.baseUrl,
    connectTimeout: const Duration(seconds: 5),
    receiveTimeout: const Duration(seconds: 6),
  ));
  static final _images = Images();

  static Future<TmdbCredentialCheck> checkCredential(Object? value) async {
    if (value == null || value is String && value.trim().isEmpty) {
      return TmdbCredentialCheck.missing;
    }
    final credential = TmdbCredential.parse(value);
    if (credential == null) return TmdbCredentialCheck.invalidFormat;

    try {
      final response = await credential.get<Map<String, dynamic>>(
        _dio, 'configuration');
      return response.statusCode == 200 && response.data?['images'] is Map
          ? TmdbCredentialCheck.accepted : TmdbCredentialCheck.unavailable;
    } on DioException catch (error) {
      return switch (error.response?.statusCode) {
        401 || 403 => TmdbCredentialCheck.rejected,
        429 => TmdbCredentialCheck.rateLimited,
        _ => TmdbCredentialCheck.unavailable,
      };
    }
  }

  static Future<Map<String, dynamic>> _get(
      String path, Map<String, dynamic> query) async {
    final credential = TmdbCredential.parse(
      JiruHubStorage.getSetting(SettingKey.tmdbKey));
    if (credential == null) {
      throw const FormatException('La credencial de TMDB tiene un formato inválido.');
    }
    final language = JiruHubStorage.getSetting(SettingKey.language) as String? ?? 'en-US';
    try {
      final response = await credential.get<Map<String, dynamic>>(
        _dio, path, query: {'language': language, ...query});
      final data = response.data;
      if (data == null) throw StateError('TMDB devolvió una respuesta vacía.');
      return data;
    } on DioException catch (error) {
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
    final results = result["results"] as List;
    if (results.isEmpty) {
      return null;
    }
    return getDetail(
      results.first["id"],
      results.first["media_type"],
    );
  }

  /// Unlike generic search, anime season binding must not trust the first hit.
  static Future<tmdb_model.TMDBDetail?> getAnimeSeriesDetail(String title, {Iterable<String> aliases = const []}) async {
    final candidates = <(String,int)>{};
    final queries = <String>{title, SeasonTitle.parse(title, allowRoman:true).base,
      ...aliases.map((a) => SeasonTitle.parse(a, allowRoman:true).base)}
      .where((a) => a.trim().isNotEmpty && a.length <= 200).take(4).toList();
    final names = queries.map(SeasonTitle.key).toSet();
    for (final query in queries) {
      final response = await search(query);
      final rows = response['results'];
      if (rows is! List) continue;
      for (final row in rows.whereType<Map>()) {
        final type = row['media_type'], id = row['id'];
        if ((type != 'tv' && type != 'movie') || id is! int || id <= 0) continue;
        final titles = [row['name'],row['original_name'],row['title'],row['original_title']].whereType<String>();
        if (titles.any((t) => names.contains(SeasonTitle.key(t)))) {
          candidates.add((type as String,id));
        }
      }
    }
    if (candidates.length != 1) return null;
    final candidate = candidates.single;
    return getDetail(candidate.$2,candidate.$1);
  }

  static Future<tmdb_model.TMDBDetail> getDetail(
    int id,
    String mediaType,
  ) async {
    final type = mediaType == 'movie' ? 'movie' : 'tv';
    final data = await _get('$type/$id', {'append_to_response': 'credits,images'});
    return tmdb_model.TMDBDetail(
      id: data["id"],
      mediaType: mediaType,
      title: data["title"] ?? data["name"],
      cover: data["poster_path"] ?? data["profile_path"],
      backdrop: data["backdrop_path"],
      genres: List<String>.from(data["genres"].map((e) => e["name"])),
      languages:
          List<String>.from(data["spoken_languages"].map((e) => e["name"])),
      images: List<String>.from(
        data["images"]["backdrops"].map((e) => e["file_path"]),
      ),
      overview: data["overview"],
      status: data["status"],
      casts: List<tmdb_model.TMDBCast>.from(
          data["credits"]["cast"].map((e) => tmdb_model.TMDBCast(
                id: e["id"],
                name: e["name"],
                profilePath: e["profile_path"],
                character: e["character"],
              ))),
      releaseDate: data["release_date"] ?? data["first_air_date"],
      runtime: data["runtime"] ??
          List.from(data["episode_run_time"]).firstOrNull ??
          0,
      originalTitle: data["original_title"] ?? data["original_name"],
      seasonNumbers: (data['seasons'] is List ? data['seasons'] as List : const [])
        .whereType<Map>().map((s)=>s['season_number']).whereType<int>()
        .where((n)=>n>=0).toSet().toList()..sort(),
      seasonAirDates: tmdb_model.TMDBDetail.readSeasonDates({
        for(final s in (data['seasons'] is List ? data['seasons'] as List : const []).whereType<Map>())
          if(s['season_number'] is int) s['season_number']:s['air_date'],
      }),
      seasonEpisodeCounts: tmdb_model.TMDBDetail.readSeasonCounts({
        for (final s in (data['seasons'] is List ? data['seasons'] as List : const []).whereType<Map>())
          if (s['season_number'] is int) s['season_number']: s['episode_count'],
      }),
    );
  }

  /// Requested only after the user chooses the matching season. Do not
  /// send the extension's episode URLs, headers or playback history to TMDB.
  static Future<Map<int, TmdbEpisodeArtwork>> getSeasonEpisodes(int id, int season) async {
    if(id<=0||season<0) return {};
    final data=await _get('tv/$id/season/$season',{});
    if(data['season_number']!=season||data['episodes'] is! List)return {};
    return TmdbEpisodeArtwork.decodeRows(data['episodes']);
  }

  static Future<Map> search(String keyword, {int page = 1}) {
    return _get('search/multi', {
      'query': keyword,
      'page': page,
      'include_adult': false,
    });
  }

  static String? getImageUrl(String path, {size = ImageSizes.ORIGINAL}) {
    return _images.getUrl(path, size: size);
  }
}


class TmdbEpisodeArtwork {
  const TmdbEpisodeArtwork({this.title,this.still,this.durationSeconds});
  final String? title,still;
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
      result[n]=TmdbEpisodeArtwork(
        title:name is String&&name.trim().isNotEmpty?name.trim():null,
        still:path is String&&RegExp(r'^/[A-Za-z0-9_.-]+$').hasMatch(path)
          ?TmdbApi.getImageUrl(path):null,
        durationSeconds:runtime is int&&runtime>0&&runtime<=600?runtime*60:null);
    }
    for(final n in duplicates){result.remove(n);}
    return result;
  }
}
