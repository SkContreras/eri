// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'extension.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Extension _$ExtensionFromJson(Map<String, dynamic> json) => Extension(
      package: json['package'] as String,
      author: json['author'] as String,
      version: json['version'] as String,
      lang: json['lang'] as String,
      license: json['license'] as String,
      type: $enumDecode(_$ExtensionTypeEnumMap, json['type']),
      webSite: json['webSite'] as String,
      name: json['name'] as String,
      nsfw: json['nsfw'] as bool? ?? false,
      discoverFilters: json['discoverFilters'] as bool? ?? false,
      icon: json['icon'] as String?,
      url: json['url'] as String?,
      description: json['description'] as String?,
    );

Map<String, dynamic> _$ExtensionToJson(Extension instance) => <String, dynamic>{
      'nsfw': instance.nsfw,
      'discoverFilters': instance.discoverFilters,
      'package': instance.package,
      'author': instance.author,
      'version': instance.version,
      'lang': instance.lang,
      'license': instance.license,
      'type': _$ExtensionTypeEnumMap[instance.type]!,
      'webSite': instance.webSite,
      'name': instance.name,
      'icon': instance.icon,
      'url': instance.url,
      'description': instance.description,
    };

const _$ExtensionTypeEnumMap = {
  ExtensionType.manga: 'manga',
  ExtensionType.bangumi: 'bangumi',
  ExtensionType.fikushon: 'fikushon',
};

ExtensionFilter _$ExtensionFilterFromJson(Map<String, dynamic> json) =>
    ExtensionFilter(
      title: json['title'] as String,
      min: (json['min'] as num).toInt(),
      max: (json['max'] as num).toInt(),
      defaultOption: json['default'] as String,
      options: Map<String, String>.from(json['options'] as Map),
    );

Map<String, dynamic> _$ExtensionFilterToJson(ExtensionFilter instance) =>
    <String, dynamic>{
      'title': instance.title,
      'min': instance.min,
      'max': instance.max,
      'default': instance.defaultOption,
      'options': instance.options,
    };

ExtensionListItem _$ExtensionListItemFromJson(Map<String, dynamic> json) =>
    ExtensionListItem(
      title: json['title'] as String,
      url: json['url'] as String,
      cover: json['cover'] as String?,
      update: json['update'] as String?,
      headers: (json['headers'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, e as String),
      ),
      tags: ExtensionListItem.readTags(json['tags']),
      popularity: ExtensionListItem.readPopularity(json['popularity']),
      releaseDate: ExtensionListItem.readReleaseDate(json['releaseDate']),
      anilistId: ExtensionListItem.readPositiveInt(json['anilistId']),
      episodeCount: ExtensionListItem.readPositiveInt(json['episodeCount']),
    );

Map<String, dynamic> _$ExtensionListItemToJson(ExtensionListItem instance) =>
    <String, dynamic>{
      'title': instance.title,
      'url': instance.url,
      'cover': instance.cover,
      'update': instance.update,
      'headers': instance.headers,
      'tags': instance.tags,
      'popularity': instance.popularity,
      'releaseDate': instance.releaseDate,
      'anilistId': instance.anilistId,
      'episodeCount': instance.episodeCount,
    };

ExtensionDetail _$ExtensionDetailFromJson(Map<String, dynamic> json) =>
    ExtensionDetail(
      title: json['title'] as String,
      cover: json['cover'] as String?,
      desc: json['desc'] as String?,
      backdrop: ExtensionDetail.readOptionalText(json['backdrop']),
      related: ExtensionDetail.readRelated(json['related']),
      releaseDate: ExtensionListItem.readReleaseDate(json['releaseDate']),
      year: ExtensionDetail.readYear(json['year']),
      altTitles: ExtensionListItem.readTags(json['altTitles']),
      format: ExtensionDetail.readOptionalText(json['format']),
      status: ExtensionDetail.readOptionalText(json['status']),
      anilistId: ExtensionListItem.readPositiveInt(json['anilistId']),
      malId: ExtensionListItem.readPositiveInt(json['malId']),
      episodeCount: ExtensionListItem.readPositiveInt(json['episodeCount']),

      episodes: (json['episodes'] as List<dynamic>?)
          ?.map(
              (e) => ExtensionEpisodeGroup.fromJson(e as Map<String, dynamic>))
          .toList(),
      headers: (json['headers'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, e as String),
      ),
    );

Map<String, dynamic> _$ExtensionDetailToJson(ExtensionDetail instance) =>
    <String, dynamic>{
      'title': instance.title,
      'cover': instance.cover,
      'desc': instance.desc,
      'backdrop': instance.backdrop,
      'related': instance.related.map((e) => e.toJson()).toList(),
      'releaseDate': instance.releaseDate,
      'year': instance.year,
      'altTitles': instance.altTitles,
      'format': instance.format,
      'status': instance.status,
      'anilistId': instance.anilistId,
      'malId': instance.malId,
      'episodeCount': instance.episodeCount,

      'episodes': instance.episodes,
      'headers': instance.headers,
    };

ExtensionEpisodeGroup _$ExtensionEpisodeGroupFromJson(
        Map<String, dynamic> json) =>
    ExtensionEpisodeGroup(
      title: json['title'] as String,
      seasonNumber: ExtensionEpisodeGroup.readSeasonNumber(json['seasonNumber']),
      audioLabel: ExtensionDetail.readOptionalText(json['audioLabel']),
      edition: ExtensionDetail.readOptionalText(json['edition']),
      urls: (json['urls'] as List<dynamic>)
          .map((e) => ExtensionEpisode.fromJson(e as Map<String, dynamic>))
          .toList(),
    );

Map<String, dynamic> _$ExtensionEpisodeGroupToJson(
        ExtensionEpisodeGroup instance) =>
    <String, dynamic>{
      'title': instance.title,
      'seasonNumber': instance.seasonNumber,
      'audioLabel': instance.audioLabel,
      'edition': instance.edition,
      'urls': instance.urls,
    };

ExtensionEpisode _$ExtensionEpisodeFromJson(Map<String, dynamic> json) =>
    ExtensionEpisode(
      name: json['name'] as String,
      url: json['url'] as String,
      thumbnail: ExtensionDetail.readOptionalText(json['thumbnail']),
      title: ExtensionDetail.readOptionalText(json['title']),
      durationSeconds: ExtensionListItem.readPositiveInt(json['durationSeconds']),
      episodeNumber: ExtensionListItem.readPositiveInt(json['episodeNumber']),
      episodeOrdinal: ExtensionDetail.readOptionalText(json['episodeOrdinal']),
      edition: ExtensionDetail.readOptionalText(json['edition']),
      downloadLocatorStable: json['downloadLocatorStable'] == true,
    );

Map<String, dynamic> _$ExtensionEpisodeToJson(ExtensionEpisode instance) =>
    <String, dynamic>{
      'name': instance.name,
      'url': instance.url,
      'thumbnail': instance.thumbnail,
      'title': instance.title,
      'durationSeconds': instance.durationSeconds,
      'episodeNumber': instance.episodeNumber,
      'episodeOrdinal': instance.episodeOrdinal,
      'edition': instance.edition,
      'downloadLocatorStable': instance.downloadLocatorStable,
    };

ExtensionBangumiWatch _$ExtensionBangumiWatchFromJson(
        Map<String, dynamic> json) =>
    ExtensionBangumiWatch(
      type: $enumDecode(_$ExtensionWatchBangumiTypeEnumMap, json['type']),
      url: json['url'] as String,
      subtitles: (json['subtitles'] as List<dynamic>?)
          ?.map((e) =>
              ExtensionBangumiWatchSubtitle.fromJson(e as Map<String, dynamic>))
          .toList(),
      headers: (json['headers'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, e as String),
      ),
      audioTrack: json['audioTrack'] as String?,
      downloadAllowed:
          ExtensionBangumiWatch.readDownloadAllowed(json['downloadAllowed']),
    );

Map<String, dynamic> _$ExtensionBangumiWatchToJson(
        ExtensionBangumiWatch instance) =>
    <String, dynamic>{
      'type': _$ExtensionWatchBangumiTypeEnumMap[instance.type]!,
      'url': instance.url,
      'subtitles': instance.subtitles,
      'headers': instance.headers,
      'audioTrack': instance.audioTrack,
      if (instance.downloadAllowed != null)
        'downloadAllowed': instance.downloadAllowed,
    };

const _$ExtensionWatchBangumiTypeEnumMap = {
  ExtensionWatchBangumiType.hls: 'hls',
  ExtensionWatchBangumiType.mp4: 'mp4',
  ExtensionWatchBangumiType.torrent: 'torrent',
  ExtensionWatchBangumiType.browser: 'browser',
};

ExtensionBangumiWatchSubtitle _$ExtensionBangumiWatchSubtitleFromJson(
        Map<String, dynamic> json) =>
    ExtensionBangumiWatchSubtitle(
      title: json['title'] as String,
      url: json['url'] as String,
      language: json['language'] as String?,
    );

Map<String, dynamic> _$ExtensionBangumiWatchSubtitleToJson(
        ExtensionBangumiWatchSubtitle instance) =>
    <String, dynamic>{
      'language': instance.language,
      'title': instance.title,
      'url': instance.url,
    };

ExtensionMangaWatch _$ExtensionMangaWatchFromJson(Map<String, dynamic> json) =>
    ExtensionMangaWatch(
      urls: (json['urls'] as List<dynamic>).map((e) => e as String).toList(),
      headers: (json['headers'] as Map<String, dynamic>?)?.map(
        (k, e) => MapEntry(k, e as String),
      ),
    );

Map<String, dynamic> _$ExtensionMangaWatchToJson(
        ExtensionMangaWatch instance) =>
    <String, dynamic>{
      'urls': instance.urls,
      'headers': instance.headers,
    };

ExtensionFikushonWatch _$ExtensionFikushonWatchFromJson(
        Map<String, dynamic> json) =>
    ExtensionFikushonWatch(
      content:
          (json['content'] as List<dynamic>).map((e) => e as String).toList(),
      title: json['title'] as String,
      subtitle: json['subtitle'] as String?,
    );

Map<String, dynamic> _$ExtensionFikushonWatchToJson(
        ExtensionFikushonWatch instance) =>
    <String, dynamic>{
      'content': instance.content,
      'title': instance.title,
      'subtitle': instance.subtitle,
    };

ExtensionLog _$ExtensionLogFromJson(Map<String, dynamic> json) => ExtensionLog(
      extension: Extension.fromJson(json['extension'] as Map<String, dynamic>),
      content: json['content'] as String,
      time: DateTime.parse(json['time'] as String),
      level: $enumDecode(_$ExtensionLogLevelEnumMap, json['level']),
    );

Map<String, dynamic> _$ExtensionLogToJson(ExtensionLog instance) =>
    <String, dynamic>{
      'time': instance.time.toIso8601String(),
      'extension': instance.extension,
      'content': instance.content,
      'level': _$ExtensionLogLevelEnumMap[instance.level]!,
    };

const _$ExtensionLogLevelEnumMap = {
  ExtensionLogLevel.info: 'info',
  ExtensionLogLevel.error: 'error',
};

ExtensionNetworkLog _$ExtensionNetworkLogFromJson(Map<String, dynamic> json) =>
    ExtensionNetworkLog(
      extension: Extension.fromJson(json['extension'] as Map<String, dynamic>),
      url: json['url'] as String,
      method: json['method'] as String,
      statusCode: (json['statusCode'] as num?)?.toInt(),
      queueUs: (json['queueUs'] as num?)?.toInt(),
      durationUs: (json['durationUs'] as num?)?.toInt(),
      httpUs: (json['httpUs'] as num?)?.toInt(),
      decodeUs: (json['decodeUs'] as num?)?.toInt(),
      failure: json['failure'] as String?,
      responseBody: json['responseBody'] as String?,
      requestBody: json['requestBody'] as String?,
      requestHeaders: json['requestHeaders'] as Map<String, dynamic>?,
      responseHeaders: json['responseHeaders'] as Map<String, dynamic>?,
    );

Map<String, dynamic> _$ExtensionNetworkLogToJson(
        ExtensionNetworkLog instance) =>
    <String, dynamic>{
      'extension': instance.extension,
      'responseBody': instance.responseBody,
      'requestBody': instance.requestBody,
      'requestHeaders': instance.requestHeaders,
      'responseHeaders': instance.responseHeaders,
      'url': instance.url,
      'method': instance.method,
      'statusCode': instance.statusCode,
      'queueUs': instance.queueUs,
      'durationUs': instance.durationUs,
      'httpUs': instance.httpUs,
      'decodeUs': instance.decodeUs,
      'failure': instance.failure,
    };
