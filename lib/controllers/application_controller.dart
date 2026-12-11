import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class ApplicationController extends GetxController {
  static ApplicationController get find => Get.find<ApplicationController>();

  final themeText = "system".obs;

  @override
  void onInit() {
    final stored=JiruHubStorage.getSetting(SettingKey.theme);
    themeText.value=stored is String&&const {'system','light','dark','black'}.contains(stored)?stored:'system';
    super.onInit();
  }

  ThemeMode get theme {
    switch (themeText.value) {
      case "light":
        return ThemeMode.light;
      case "dark":
        return ThemeMode.dark;
      case "black":
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  Future<void> changeTheme(String mode) async {
    await JiruHubStorage.setSetting(SettingKey.theme, mode);
    themeText.value = mode;
    Get.forceAppUpdate();
  }
}
