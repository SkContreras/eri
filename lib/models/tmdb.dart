import 'package:isar/isar.dart';
import 'package:json_annotation/json_annotation.dart';

part 'tmdb.g.dart';

@collection
class TMDB {
  Id id = Isar.autoIncrement;
  @Index(unique: true)
  late int tmdbID;
  late String data;
  late String mediaType;
}

@JsonSerializable()
class TMDBDetail {
  TMDBDetail({
    required this.id,
    required this.mediaType,
    required this.title,
    required this.cover,
    this.backdrop,
    required this.genres,
    required this.languages,
    required this.images,
    this.overview,
    required this.status,
    required this.casts,
    required this.releaseDate,
    required this.runtime,
    required this.originalTitle,
    this.seasonNumbers = const [],
    this.seasonEpisodeCounts = const {},
    this.seasonAirDates = const {},
    this.seasonCovers = const {},
    this.seasonTitles = const {},
    this.seasonOverviews = const {},
    this.alternativeTitles = const [],
  });
  final int id;
  final String mediaType;
  final String title;
  final String cover;
  String? backdrop;
  final List<String> genres;
  final List<String> languages;
  final List<String> images;
  String? overview;
  final String status;
  final List<TMDBCast> casts;
  final String releaseDate;
  final int runtime;
  final String originalTitle;
  final List<int> seasonNumbers;
  final Map<int, int> seasonEpisodeCounts;
  final Map<int,String> seasonAirDates;
  final Map<int,String> seasonCovers,seasonTitles,seasonOverviews;
  final List<String> alternativeTitles;

  // Keep legacy cached rows readable. Validate provider and cache data alike.
  @JsonKey(includeFromJson: false, includeToJson: false)
  DetailCredits credits = const DetailCredits();

  static Map<int,String> readSeasonText(Object? raw) {
    if(raw is! Map<Object?,Object?>)return const {};
    return Map.unmodifiable({
      for(final entry in raw.entries)
        if(int.tryParse(entry.key.toString()) case final int season when season>=0)
          if(entry.value case final String value when value.trim().isNotEmpty)
            season:value.trim(),
    });
  }
  static Map<int,String> readSeasonDates(Object? raw) {
    if(raw is! Map<Object?,Object?>)return const {};
    final result=<int,String>{};
    for(final entry in raw.entries){
      final key=int.tryParse(entry.key.toString()),value=entry.value;
      if(key!=null&&key>0&&value is String&&RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)){
        final parsed=DateTime.tryParse(value);
        if(parsed!=null&&parsed.toIso8601String().startsWith(value))result[key]=value;
      }
    }
    return result;
  }

  static Map<int,int> readSeasonCounts(Object? raw) {
    if (raw is! Map<Object?,Object?>) return const {};
    final result = <int,int>{};
    for (final entry in raw.entries) {
      final key = int.tryParse(entry.key.toString());
      final count = entry.value;
      if (key != null && key > 0 && count is int && count > 0 && count <= 10000) {
        result[key] = count;
      }
    }
    return result;
  }


  factory TMDBDetail.fromJson(Map<String, dynamic> json) =>
      _$TMDBDetailFromJson(json)..credits = DetailCredits.read(json['credits']);

  Map<String, dynamic> toJson() => {
    ..._$TMDBDetailToJson(this),
    'credits': credits.toJson(),
  };
}

class DetailCredits {
  const DetailCredits({this.logo, this.directors = const [], this.companies = const {}});
  final String? logo;
  final List<String> directors;
  final Map<int, String> companies;

  factory DetailCredits.read(Object? raw) {
    if (raw is! Map<Object?, Object?>) return const DetailCredits();
    Iterable<Map<Object?, Object?>> rows(Object? data) =>
        data is List ? data.whereType<Map<Object?, Object?>>() : const [];
    String? name(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    final images = raw['images'];
    final credits = raw['credits'];
    return DetailCredits(
      logo: rows(images is Map ? images['logos'] : null)
          .map((row) => row['file_path'])
          .whereType<String>()
          .where(RegExp(r'^/[a-zA-Z0-9_-]+\.png$').hasMatch)
          .firstOrNull,
      directors: {
        for (final row in rows(credits is Map ? credits['crew'] : null))
          if (row['job'] == 'Director')
            if (name(row['name']) case final director?) director,
      }.take(6).toList(),
      companies: {
        for (final row in rows(raw['production_companies']).take(16))
          if (row['id'] case final int id when id > 0)
            if (name(row['name']) case final company?) id: company,
      },
    );
  }

  Map<String, Object> toJson() => {
    'images': {'logos': [if (logo != null) {'file_path': logo}]},
    'credits': {'crew': [for (final name in directors) {'name': name, 'job': 'Director'}]},
    'production_companies': [
      for (final entry in companies.entries) {'id': entry.key, 'name': entry.value},
    ],
  };
}

@JsonSerializable()
class TMDBCast {
  TMDBCast({
    required this.id,
    required this.name,
    this.profilePath,
    required this.character,
  });
  final int id;
  final String name;
  String? profilePath;
  final String character;

  factory TMDBCast.fromJson(Map<String, dynamic> json) =>
      _$TMDBCastFromJson(json);

  Map<String, dynamic> toJson() => _$TMDBCastToJson(this);
}
