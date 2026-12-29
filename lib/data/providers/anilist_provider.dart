import 'package:jiruhub/data/providers/anilist_requests.dart';
import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/tracking_page_controller.dart';
import 'package:flutter/material.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/views/widgets/messenger.dart';

enum AnilistType { anime, manga }

enum AnilistMediaListStatus {
  current,
  completed,
  planning,
  paused,
  dropped,
  repeating,
}

class AniListEditRejected extends StateError {
  AniListEditRejected(super.message);
}

class AniListProvider {
  static final collectionChanges = ValueNotifier<int>(0);

  static String get anilistToken {
    final token = JiruHubStorage.getSetting(SettingKey.aniListToken);
    return token is String ? token : '';
  }

  static String get userid {
    final id = JiruHubStorage.getSetting(SettingKey.aniListUserId);
    return id is String ? id : '';
  }

  static const headers = <String, String>{
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  static const String apiUrl = 'https://graphql.anilist.co';

  static void _throwIfCancelled(CancelToken? token) {
    final error = token?.cancelError;
    if (error != null) throw error;
  }

  static String _typeToQuery(AnilistType type) {
    return (type == AnilistType.anime) ? "ANIME" : "MANGA";
  }

  static String mediaListStatusToQuery(
    AnilistMediaListStatus status, {
    bool firstLetterUpperCase = false,
  }) {
    switch (status) {
      case AnilistMediaListStatus.current:
        return "CURRENT";
      case AnilistMediaListStatus.completed:
        return "COMPLETED";
      case AnilistMediaListStatus.planning:
        return "PLANNING";
      case AnilistMediaListStatus.paused:
        return "PAUSED";
      case AnilistMediaListStatus.dropped:
        return "DROPPED";
      case AnilistMediaListStatus.repeating:
        return "REPEATING";
    }
  }

  static String mediaListStatusToTranslate(
    AnilistMediaListStatus status,
    AnilistType type,
  ) {
    switch (status) {
      case AnilistMediaListStatus.current:
        return (type == AnilistType.anime)
            ? "anilist.watching".i18n
            : "anilist.reading".i18n;
      case AnilistMediaListStatus.completed:
        return "anilist.completed".i18n;
      case AnilistMediaListStatus.planning:
        return "anilist.planning".i18n;
      case AnilistMediaListStatus.paused:
        return "anilist.hold-on".i18n;
      case AnilistMediaListStatus.dropped:
        return "anilist.dropped".i18n;
      case AnilistMediaListStatus.repeating:
        return (type == AnilistType.anime)
            ? "anilist.re-watching".i18n
            : "anilist.re-reading".i18n;
    }
  }

  static AnilistMediaListStatus stringToMediaListStatus(String status) {
    switch (status) {
      case "CURRENT":
        return AnilistMediaListStatus.current;
      case "COMPLETED":
        return AnilistMediaListStatus.completed;
      case "PLANNING":
        return AnilistMediaListStatus.planning;
      case "PAUSED":
        return AnilistMediaListStatus.paused;
      case "DROPPED":
        return AnilistMediaListStatus.dropped;
      case "REPEATING":
        return AnilistMediaListStatus.repeating;
      default:
        return AnilistMediaListStatus.current;
    }
  }

  static Future<dynamic> postRequest({
    Map<String, dynamic>? varibale,
    required String queryString,
    CancelToken? cancelToken,
    String? accessToken,
  }) async {
    _throwIfCancelled(cancelToken);
    final sessionToken = accessToken ?? anilistToken;
    try {
      final response = await AniListRequests.shared.request(() => dio.post<dynamic>(
        apiUrl,
        options: Options(headers: {
          if (sessionToken.isNotEmpty) "Authorization": "Bearer $sessionToken",
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        }, followRedirects: false, receiveTimeout: const Duration(seconds: 15)),
        data: {"query": queryString, if (varibale != null) "variables": varibale},
        cancelToken: cancelToken,
      ));
      return response.data;
    } on DioException catch (e) {
      _throwIfCancelled(cancelToken);
      if (accessToken != null || sessionToken != anilistToken) rethrow;
      if (e.response != null) {
        if (e.response!.statusCode == 400 &&
            e.response!.data
                .toString()
                .toLowerCase()
                .contains("invalid token")) {
          Get.put(TrackingPageController()).anilistIsLogin.value = false;
          // ignore: use_build_context_synchronously
          showPlatformSnackbar(
            context: currentContext,
            content: "Anilist not login",
          );
        }
      }
      rethrow;
    }
  }

  static Future<String> validateAccessToken(String token) async {
    final response = await postRequest(
      queryString: 'query { Viewer { id } }',
      accessToken: token,
    );
    final id = response['data']?['Viewer']?['id'];
    if (id is! int || id <= 0) throw const FormatException('Invalid AniList session');
    return '$id';
  }

  static Future<Map<String, dynamic>> getuserData({CancelToken? cancelToken}) async {
    final sessionToken = anilistToken;
    const userDataQuery =
        """{Viewer {name  id avatar{medium} statistics{anime{episodesWatched}manga{chaptersRead}}}}""";

    final response = await postRequest(queryString: userDataQuery, cancelToken: cancelToken);
    _throwIfCancelled(cancelToken);
    if (sessionToken != anilistToken) throw StateError('AniList session changed');
    final userId = response["data"]["Viewer"]["id"].toString();
    await JiruHubStorage.setSetting(SettingKey.aniListUserId, userId);
    _throwIfCancelled(cancelToken);
    if (sessionToken != anilistToken) throw StateError('AniList session changed');
    final data = response["data"]["Viewer"];
    return {
      "UserAvatar": data["avatar"]["medium"],
      "User": data["name"],
      "AnimeEpWatched":
          data["statistics"]["anime"]["episodesWatched"].toString(),
      "MangaChapterRead": data["statistics"]["manga"]["chaptersRead"].toString()
    };
  }

  static Future<Map<String, dynamic>> getCollection(
    AnilistType anilistType, {
    CancelToken? cancelToken,
  }) async {
    final query = """
      {
        MediaListCollection(userId: $userid, type : ${_typeToQuery(anilistType)}) {
          lists {
            status
            entries {
              status
              progress
              score
              media {
                id
                status
                chapters
                episodes
                meanScore
                isFavourite
                isAdult
                coverImage {
                  large
                }
                title {
                  userPreferred
                  romaji
                  english
                  native
                }
              }
            }
          }
        }
      }

      """;
    final res = await postRequest(queryString: query, cancelToken: cancelToken);
    _throwIfCancelled(cancelToken);
    if (res['errors'] != null) throw StateError('Incomplete AniList collection');
    final collectionData = <String, List<dynamic>>{};
    final lists = res["data"]["MediaListCollection"]["lists"] as List<dynamic>;
    final seen = <(String, int)>{};
    for (final list in lists) {
      for (final entry in list['entries'] as List) {
        final status = entry['status'] ?? list['status'];
        if (status is! String) continue;
        final id = entry['media']?['id'];
        if (id is int && !seen.add((status, id))) continue;
        collectionData.putIfAbsent(status, () => []).add(entry);
      }
    }
    return collectionData;
  }

  static void _checkEditResponse(dynamic response) {
    final errors = response is Map ? response['errors'] : null;
    if (errors is! List || errors.isEmpty) return;
    for (final issue in errors.whereType<Map<Object?, Object?>>()) {
      final status = int.tryParse(issue['status'].toString());
      if (status == 401 || status == 429 || (status != null && status >= 500)) {
        throw StateError('AniList account or service unavailable');
      }
    }
    throw AniListEditRejected('AniList rejected this edit');
  }

  static Future<int?> _animeListEntry(
    int mediaId, String token, CancelToken cancelToken,
  ) async {
    final data = await postRequest(
      queryString: r'query ($mediaId: Int!) { Media(id: $mediaId, type: ANIME) { id mediaListEntry { id } } }',
      varibale: {'mediaId': mediaId},
      accessToken: token,
      cancelToken: cancelToken,
    );
    _checkEditResponse(data);
    final media = data['data']?['Media'];
    if (media is! Map || media['id'] != mediaId ||
        !media.containsKey('mediaListEntry')) {
      throw AniListEditRejected('AniList could not confirm the anime');
    }
    final entry = media['mediaListEntry'];
    if (entry == null) return null;
    final id = entry is Map ? entry['id'] : null;
    if (id is! int || id <= 0) throw AniListEditRejected('Invalid AniList entry');
    return id;
  }

  /// Adding a local favorite preserves an existing status and its progress.
  static Future<bool> addAnimeToPlanning(
    int mediaId, String token, CancelToken cancelToken,
  ) async {
    if (await _animeListEntry(mediaId, token, cancelToken) != null) return false;
    if (token != anilistToken) throw StateError('AniList session changed');
    final saved = await postRequest(
      queryString: r'mutation ($mediaId: Int!) { SaveMediaListEntry(mediaId: $mediaId, status: PLANNING) { id } }',
      varibale: {'mediaId': mediaId},
      accessToken: token,
      cancelToken: cancelToken,
    );
    _checkEditResponse(saved);
    if (saved['data']?['SaveMediaListEntry']?['id'] is! int) {
      throw AniListEditRejected('AniList did not save the anime');
    }
    return true;
  }

  static Future<bool> removeAnimeFromList(
    int mediaId, String token, CancelToken cancelToken,
  ) async {
    final entry = await _animeListEntry(mediaId, token, cancelToken);
    if (entry == null) return false;
    if (token != anilistToken) throw StateError('AniList session changed');
    final deleted = await postRequest(
      queryString: r'mutation ($id: Int!) { DeleteMediaListEntry(id: $id) { deleted } }',
      varibale: {'id': entry},
      accessToken: token,
      cancelToken: cancelToken,
    );
    _checkEditResponse(deleted);
    if (deleted['data']?['DeleteMediaListEntry']?['deleted'] != true) {
      throw AniListEditRejected('AniList did not remove the anime');
    }
    return true;
  }

  //use their name to query anime or manga id
  //save anilist: use mediaQueryPage to get id then go to editlist
  static Future<List<dynamic>> mediaQuerypage({
    required String searchString,
    required AnilistType type,
    int? page,
    CancelToken? cancelToken,
  }) async {
    final String nameQuery = """query(\$title:String!){Page(page:${page ?? 1}){
    media(search:\$title,type:${_typeToQuery(type)}){
        id
        type
        seasonYear
        isAdult
        description
        status
        season
        startDate{
            year
            month
            day
        }
        endDate{
            year
            month
            day
        }
        coverImage{
            large
        }
        title{
            romaji
            english
            native
            userPreferred 
        }
    }
  }}
  """;
    final res = await postRequest(queryString: nameQuery, varibale:{'title':searchString},cancelToken: cancelToken);
    return res["data"]["Page"]["media"] as List<dynamic>;
  }

  static Future<String> editList({
    required AnilistMediaListStatus status,
    String? mediaId,
    String? id,
    int? progress,
    double? score,
    DateTime? startDate,
    DateTime? endDate,
    bool? isPrivate,
  }) async {
    final queryList = <String>[];
    if (id == null) {
      queryList.add("mediaId:$mediaId");
    } else {
      queryList.add("id:$id");
    }

    if (score != null) {
      queryList.add("score:$score");
    }

    if (progress != null) {
      queryList.add("progress:$progress");
    }

    if (startDate != null) {
      queryList.add(
        "startedAt:{year:${startDate.year},month:${startDate.month},day:${startDate.day}}",
      );
    }

    if (endDate != null) {
      queryList.add(
        "completedAt:{year:${endDate.year},month:${endDate.month},day:${endDate.day}}",
      );
    }

    // A progress edit should preserve the account's existing privacy setting.
    if (isPrivate != null) queryList.add("private:$isPrivate");
    final queryStr = queryList.join(",");

    final queryString = """mutation{
    SaveMediaListEntry(status:${mediaListStatusToQuery(status)},$queryStr){
        id
      }
    }""";

    final res = await postRequest(queryString: queryString);
    final savedId = res["data"]?["SaveMediaListEntry"]?["id"];
    if (savedId == null) throw StateError('AniList did not confirm the saved entry');
    collectionChanges.value++;
    return savedId.toString();
  }

  static Future<Map<String, Object?>?> getMediaList(String id) async {
    final query = """
{
   Media(id: $id) {
    id
    title {
      userPreferred
    }
    coverImage {
      large
    }
    bannerImage
    type
    status
    episodes
    chapters
    volumes
    isFavourite
    mediaListEntry {
      id
      mediaId
      status
      score
      advancedScores
      progress
      progressVolumes
      repeat
      priority
      private
      hiddenFromStatusLists
      customLists
      notes
      updatedAt
      startedAt {
        year
        month
        day
      }
      completedAt {
        year
        month
        day
      }
      user {
        id
        name
      }
    }
  }
}
""";
    final res = await postRequest(queryString: query);
    if (res is! Map || res['errors'] != null) return null;
    final Object? media = res["data"]?["Media"];
    return media is Map<String, Object?> ? media : null;
  }
}
