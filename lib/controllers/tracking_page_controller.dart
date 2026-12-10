import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_windows_webview/flutter_windows_webview.dart';
import 'package:get/get.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/views/pages/tracking/anilist_webview.dart';

class TrackingPageController extends GetxController {
  final anilistIsLogin = false.obs;
  final anilistOauthUrl = "".obs;
  final anilistUserData = {}.obs;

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

  _saveAnilistToken(String result) {
    RegExp tokenRegex = RegExp(r'(?<=access_token=).+(?=&token_type)');
    Match? re = tokenRegex.firstMatch(result);
    if (re != null) {
      String token = re.group(0)!;
      updateAniListToken(token);
    }
  }

  Future<void> updateAniListToken(String accessToken) async {
    final changed = accessToken != AniListProvider.anilistToken;
    await JiruHubStorage.settings.putAll({
      SettingKey.aniListToken: accessToken,
      if (changed) SettingKey.aniListUserId: '',
    });
    anilistIsLogin.value = true;
  }

  Future<void> logoutAniList() async {
    anilistIsLogin.value = false;
    await JiruHubStorage.settings.putAll({
      SettingKey.aniListToken: '',
      SettingKey.aniListUserId: '',
    });
  }

  loginAniList() async {
    const loginUrl =
        "https://anilist.co/api/v2/oauth/authorize?client_id=16214&response_type=token";
    if (Platform.isAndroid) {
      final result = await Get.to(
        () => const AnilistWebViewPage(url: loginUrl),
      );
      if (result is String) _saveAnilistToken(result);
      return;
    }
    final webview = FlutterWindowsWebview();
    webview.launchWebview(
      loginUrl,
      WebviewOptions(
        onNavigation: (url) {
          if (url.contains("jiruhub")) {
            _saveAnilistToken(url);
            webview.getCookies("https://anilist.co").then((cookies) async {
              for (final cookie in cookies.entries) {
                await webview.setCookie(
                  name: cookie.key,
                  value: "",
                  domain: "anilist.co",
                );
              }
              webview.close();
            });
          }
          return false;
        },
      ),
    );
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
