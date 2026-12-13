import 'package:dio/dio.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class TrackingPageController extends GetxController {
  final anilistIsLogin = false.obs;
  final anilistUserData = <String, dynamic>{}.obs;
  static final authorizationUri =
      Uri.https('anilist.co', '/api/v2/oauth/authorize', {
        'client_id': const String.fromEnvironment(
          'SAMEERI_ANILIST_CLIENT_ID',
          defaultValue: '16214',
        ),
        'response_type': 'token',
      });
  int _loginAttempt = 0;

  Future<Map<String, dynamic>> initAnilistData({
    CancelToken? cancelToken,
  }) async {
    final Map<String, dynamic> result = {};
    result["userData"] = await AniListProvider.getuserData(
      cancelToken: cancelToken,
    );
    result["animeData"] = await AniListProvider.getCollection(
      AnilistType.anime,
      cancelToken: cancelToken,
    );
    result["mangaData"] = await AniListProvider.getCollection(
      AnilistType.manga,
      cancelToken: cancelToken,
    );
    return result;
  }

  static String? accessTokenFrom(String input) {
    final text = input.trim();
    if (text.length > 8192) return null;
    var token = text;
    if (text.contains('#')) {
      final uri = Uri.tryParse(text);
      if (uri == null ||
          (uri.hasScheme &&
              !const {
                'https',
                'http',
                'jiruhub',
                'sameeri',
              }.contains(uri.scheme))) {
        return null;
      }
      try {
        token = Uri.splitQueryString(uri.fragment)['access_token'] ?? '';
      } on FormatException {
        return null;
      }
    }
    return RegExp(
          r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$',
        ).hasMatch(token)
        ? token
        : null;
  }

  Future<void> connectAniList(String input) async {
    final token = accessTokenFrom(input);
    if (token == null)
      throw const FormatException('Invalid AniList authorization');
    final attempt = ++_loginAttempt;
    final userId = await AniListProvider.validateAccessToken(token);
    if (attempt != _loginAttempt) return;
    await updateAniListToken(token, userId: userId);
  }

  Future<void> updateAniListToken(String accessToken, {String? userId}) async {
    final changed = accessToken != AniListProvider.anilistToken;
    await JiruHubStorage.settings.putAll({
      SettingKey.aniListToken: accessToken,
      if (changed || userId != null) SettingKey.aniListUserId: userId ?? '',
    });
    anilistIsLogin.value = true;
  }

  Future<void> logoutAniList() async {
    _loginAttempt++;
    anilistIsLogin.value = false;
    await JiruHubStorage.settings.putAll({
      SettingKey.aniListToken: '',
      SettingKey.aniListUserId: '',
    });
  }

  @override
  void onInit() {
    final token = JiruHubStorage.getSetting(SettingKey.aniListToken);
    if (token != "") {
      anilistIsLogin.value = true;
    }
    super.onInit();
  }
}
