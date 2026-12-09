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

  static Map<int,String> readSeasonDates(Object? raw) {
    if(raw is! Map<Object?,Object?>) return const {};
    final result=<int,String>{};
    for(final entry in raw.entries){
      final key=int.tryParse(entry.key.toString()), value=entry.value;
      if(key!=null&&key>0&&value is String&&RegExp(r'^\d{4}-\d{2}-\d{2}

  static Map<int,int> readSeasonCounts(Object? raw) {
    if (raw is! Map) return const {};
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
      _$TMDBDetailFromJson(json);

  Map<String, dynamic> toJson() => _$TMDBDetailToJson(this);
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
).hasMatch(value)){
        final parsed=DateTime.tryParse(value);
        if(parsed!=null&&parsed.toIso8601String().startsWith(value))result[key]=value;
      }
    }
    return result;
  }

  static Map<int,int> readSeasonCounts(Object? raw) {
    if (raw is! Map) return const {};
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
      _$TMDBDetailFromJson(json);

  Map<String, dynamic> toJson() => _$TMDBDetailToJson(this);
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
