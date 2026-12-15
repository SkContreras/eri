import 'package:json_annotation/json_annotation.dart';

part 'extension.g.dart';

enum ExtensionType { manga, bangumi, fikushon }

enum ExtensionWatchBangumiType { hls, mp4, torrent, browser }

enum ExtensionLogLevel {
  info,
  error,
}

@JsonSerializable()
class Extension {
  Extension({
    required this.package,
    required this.author,
    required this.version,
    required this.lang,
    required this.license,
    required this.type,
    required this.webSite,
    required this.name,
    this.nsfw = false,
    this.discoverFilters = false,
    this.icon,
    this.url,
    this.description,
  });

  final bool nsfw;
  /// Explicit opt-in to the unified genre/year filter contract.
  final bool discoverFilters;
  final String package;
  final String author;
  final String version;
  final String lang;
  final String license;
  final ExtensionType type;
  final String webSite;
  final String name;
  String? icon;
  String? url;
  String? description;

  factory Extension.fromJson(Map<String, dynamic> json) =>
      _$ExtensionFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionToJson(this);
}

@JsonSerializable()
class ExtensionFilter {
  ExtensionFilter({
    required this.title,
    required this.min,
    required this.max,
    required this.defaultOption,
    required this.options,
  });
  final String title;
  final int min;
  final int max;
  @JsonKey(name: "default")
  final String defaultOption;
  final Map<String, String> options;

  factory ExtensionFilter.fromJson(Map<String, dynamic> json) =>
      _$ExtensionFilterFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionFilterToJson(this);
}

@JsonSerializable()
class ExtensionListItem {
  ExtensionListItem({
    required this.title,
    required this.url,
    this.cover,
    this.update,
    this.headers,
    this.tags = const [],
    this.popularity,
    this.releaseDate,
    this.anilistId,
    this.episodeCount,
  });

  final String title;
  final String url;
  final String? cover;
  final String? update;
  late Map<String, String>? headers;
  @JsonKey(fromJson: readTags)
  final List<String> tags;
  @JsonKey(fromJson: readPopularity)
  final int? popularity;
  @JsonKey(fromJson: readReleaseDate)
  final String? releaseDate;
  // Source hints are not authoritative identity bindings.
  @JsonKey(fromJson: readPositiveInt)
  final int? anilistId;
  @JsonKey(fromJson: readPositiveInt)
  final int? episodeCount;

  static int? readPositiveInt(Object? value) => value is int && value > 0 ? value : null;

  static List<String> readTags(Object? value) => value is List
      ? value.whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).toSet().toList()
      : const [];

  static int? readPopularity(Object? value) => value is int && value >= 0 ? value : null;

  // Keep the precision supplied by the source (year, month or day).
  static String? readReleaseDate(Object? value) {
    if (value is! int && value is! String) return null;
    final date = value.toString().trim();
    if (!RegExp(r'^\d{4}(-\d{2}(-\d{2})?)?$').hasMatch(date)) return null;
    final parts = date.split('-').map(int.parse).toList();
    final year = parts.first;
    final month = parts.length > 1 ? parts[1] : 1;
    final day = parts.length > 2 ? parts[2] : 1;
    final parsed = DateTime.utc(year, month, day);
    return year > 0 && parsed.year == year && parsed.month == month && parsed.day == day ? date : null;
  }

  factory ExtensionListItem.fromJson(Map<String, dynamic> json) =>
      _$ExtensionListItemFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionListItemToJson(this);
}

@JsonSerializable()
class ExtensionDetail {
  ExtensionDetail({
    required this.title,
    this.cover,
    this.desc,
    this.episodes,
    this.headers,
    this.backdrop,
    this.related = const [],
    this.releaseDate,
    this.year,
    this.altTitles = const [],
    this.format,
    this.status,
    this.anilistId,
    this.malId,
    this.episodeCount,

  });

  final String title;
  final String? cover;
  final String? desc;
  final List<ExtensionEpisodeGroup>? episodes;
  @JsonKey(fromJson: readOptionalText)
  final String? backdrop;
  @JsonKey(fromJson: readRelated)
  final List<ExtensionListItem> related;

  /// Source hints are evidence, never authenticated user bindings.
  @JsonKey(fromJson: ExtensionListItem.readReleaseDate)
  final String? releaseDate;
  @JsonKey(fromJson: readYear)
  final int? year;
  @JsonKey(fromJson: ExtensionListItem.readTags)
  final List<String> altTitles;
  @JsonKey(fromJson: readOptionalText)
  final String? format;
  @JsonKey(fromJson: readOptionalText)
  final String? status;
  @JsonKey(fromJson: ExtensionListItem.readPositiveInt)
  final int? anilistId;
  @JsonKey(fromJson: ExtensionListItem.readPositiveInt)
  final int? malId;
  @JsonKey(fromJson: ExtensionListItem.readPositiveInt)
  final int? episodeCount;

  static int? readYear(Object? value) {
    final date = ExtensionListItem.readReleaseDate(value);
    return date == null ? null : int.parse(date.substring(0,4));
  }
  String? get premiere => releaseDate ?? year?.toString();

  static String? readOptionalText(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  static List<ExtensionListItem> readRelated(Object? value) {
    if (value is! List) return const [];
    final result = <ExtensionListItem>[];
    for (final row in value.take(60)) {
      if (row is! Map) continue;
      try {
        final item = ExtensionListItem.fromJson(Map<String,dynamic>.from(row));
        if (item.title.trim().isNotEmpty && item.url.trim().isNotEmpty) result.add(item);
      } catch (_) {}
    }
    return result;
  }
  late Map<String, String>? headers;

  factory ExtensionDetail.fromJson(Map<String, dynamic> json) =>
      _$ExtensionDetailFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionDetailToJson(this);
}

@JsonSerializable()
class ExtensionEpisodeGroup {
  ExtensionEpisodeGroup({
    required this.title,
    required this.urls,
    this.seasonNumber,
    this.audioLabel,
    this.edition,
  });
  final String title;
  final List<ExtensionEpisode> urls;
  @JsonKey(fromJson: readSeasonNumber)
  final int? seasonNumber;
  static int? readSeasonNumber(Object? value)=>value is int&&value>=0&&value<=200?value:null;
  @JsonKey(fromJson: ExtensionDetail.readOptionalText)
  final String? audioLabel;
  @JsonKey(fromJson: ExtensionDetail.readOptionalText)
  final String? edition;

  factory ExtensionEpisodeGroup.fromJson(Map<String, dynamic> json) =>
      _$ExtensionEpisodeGroupFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionEpisodeGroupToJson(this);
}

@JsonSerializable()
class ExtensionEpisode {
  ExtensionEpisode({
    required this.name,
    required this.url,
    this.thumbnail,
    this.title,
    this.durationSeconds,
    this.episodeNumber,
    this.episodeOrdinal,
    this.edition,
    this.downloadLocatorStable = false,
  });
  final String name;
  final String url;
  @JsonKey(fromJson: ExtensionDetail.readOptionalText)
  final String? thumbnail;
  @JsonKey(fromJson: ExtensionDetail.readOptionalText)
  final String? title;
  @JsonKey(fromJson: ExtensionListItem.readPositiveInt)
  final int? durationSeconds;
  @JsonKey(fromJson: ExtensionListItem.readPositiveInt)
  final int? episodeNumber;
  @JsonKey(fromJson: ExtensionDetail.readOptionalText)
  final String? episodeOrdinal;
  /// Opt in only for a public, stable episode locator without credentials.
  final bool downloadLocatorStable;
  @JsonKey(fromJson: ExtensionDetail.readOptionalText)
  final String? edition;

  factory ExtensionEpisode.fromJson(Map<String, dynamic> json) =>
      _$ExtensionEpisodeFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionEpisodeToJson(this);
}

@JsonSerializable()
class ExtensionBangumiWatch {
  ExtensionBangumiWatch({
    required this.type,
    required this.url,
    this.subtitles,
    this.headers,
    this.audioTrack,
    this.downloadAllowed,
  });
  final ExtensionWatchBangumiType type;
  final String url;
  final List<ExtensionBangumiWatchSubtitle>? subtitles;
  late Map<String, String>? headers;
  late String? audioTrack;
  /// Optional download capability. Older extensions omit it; an explicit
  /// false disables downloads for this media even when it can be played.
  @JsonKey(fromJson: readDownloadAllowed, includeIfNull: false)
  final bool? downloadAllowed;
  static bool? readDownloadAllowed(Object? value) =>
      value == null ? null : value == true;
  @JsonKey(includeFromJson: false, includeToJson: false)
  List<ExtensionBangumiWatch> downloadAlternatives = const [];
  @JsonKey(includeFromJson: false, includeToJson: false)
  String? browserFallbackUrl;
  @JsonKey(includeFromJson: false, includeToJson: false)
  List<ExtensionBangumiWatch> publicStreams = const [];
  @JsonKey(includeFromJson: false, includeToJson: false)
  Map<String, String> serverChoices = const {};

  factory ExtensionBangumiWatch.fromJson(Map<String, dynamic> json) {
    final result = _$ExtensionBangumiWatchFromJson(json);
    final alternatives = json['downloadAlternatives'];
    if (alternatives is List) {
      final rows = <ExtensionBangumiWatch>[];
      for (final row in alternatives.take(8)) {
        if (row is! Map) continue;
        try { rows.add(_$ExtensionBangumiWatchFromJson(Map<String, dynamic>.from(row))); }
        catch (_) { /* Ignore malformed optional alternatives. */ }
      }
      result.downloadAlternatives = List.unmodifiable(rows);
    }
    return result;
  }

  Map<String, dynamic> toJson() => _$ExtensionBangumiWatchToJson(this);
}

@JsonSerializable()
class ExtensionBangumiWatchSubtitle {
  final String? language;
  final String title;
  final String url;
  ExtensionBangumiWatchSubtitle({
    required this.title,
    required this.url,
    this.language,
  });

  factory ExtensionBangumiWatchSubtitle.fromJson(Map<String, dynamic> json) =>
      _$ExtensionBangumiWatchSubtitleFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionBangumiWatchSubtitleToJson(this);
}

@JsonSerializable()
class ExtensionMangaWatch {
  ExtensionMangaWatch({
    required this.urls,
    this.headers,
  });

  final List<String> urls;
  late Map<String, String>? headers;

  factory ExtensionMangaWatch.fromJson(Map<String, dynamic> json) =>
      _$ExtensionMangaWatchFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionMangaWatchToJson(this);
}

@JsonSerializable()
class ExtensionFikushonWatch {
  final List<String> content;
  final String title;
  final String? subtitle;
  ExtensionFikushonWatch({
    required this.content,
    required this.title,
    this.subtitle,
  });

  factory ExtensionFikushonWatch.fromJson(Map<String, dynamic> json) =>
      _$ExtensionFikushonWatchFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionFikushonWatchToJson(this);
}

@JsonSerializable()
class ExtensionLog {
  ExtensionLog({
    required this.extension,
    required this.content,
    required this.time,
    required this.level,
  });

  final DateTime time;
  final Extension extension;
  final String content;
  final ExtensionLogLevel level;

  factory ExtensionLog.fromJson(Map<String, dynamic> json) =>
      _$ExtensionLogFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionLogToJson(this);
}

@JsonSerializable()
class ExtensionNetworkLog {
  final Extension extension;
  String? responseBody;
  String? requestBody;
  Map<String, dynamic>? requestHeaders;
  Map<String, dynamic>? responseHeaders;
  String url;
  String method;
  int? statusCode;
  // Queue time belongs to the operation, not to each individual HTTP call.
  final int? queueUs;
  int? durationUs;
  int? httpUs;
  int? decodeUs;
  String? failure;

  ExtensionNetworkLog({
    required this.extension,
    required this.url,
    required this.method,
    this.statusCode,
    this.queueUs,
    this.durationUs,
    this.httpUs,
    this.decodeUs,
    this.failure,
    this.responseBody,
    this.requestBody,
    this.requestHeaders,
    this.responseHeaders,
  });

  factory ExtensionNetworkLog.fromJson(Map<String, dynamic> json) =>
      _$ExtensionNetworkLogFromJson(json);

  Map<String, dynamic> toJson() => _$ExtensionNetworkLogToJson(this);
}
