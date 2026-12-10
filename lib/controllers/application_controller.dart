import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class ApplicationController extends GetxController {
  static ApplicationController get find => Get.find<ApplicationController>();

  final themeText = "system".obs;

  @override
  void onInit() {
    themeText.value = JiruHubStorage.getSetting(SettingKey.theme) as String;
    super.onInit();
  }

  ThemeMode get theme {
    switch (themeText.value) {
      case "light":
        return ThemeMode.light;
      case "dark":
        return ThemeMode.dark;
      case "black":
        return ThemeMode.light;
      default:
        return ThemeMode.system;
    }
  }

  void changeTheme(String mode) {
    JiruHubStorage.setSetting(SettingKey.theme, mode);
    themeText.value = mode;
    Get.forceAppUpdate();
  }
}
