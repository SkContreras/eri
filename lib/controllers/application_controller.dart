import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class ApplicationController extends GetxController {
  static ApplicationController get find => Get.find<ApplicationController>();

  final themeText = "system".obs;
  // Keep Eri's desktop presentation local. A synced Android theme may be
  // light even when the user has selected the automatic artwork palette.
  static const _desktopKey = 'eri.mobile.desktopPalette';
  final desktopPalette = true.obs;
  String get mobileTheme => desktopPalette.value ? 'eri' : themeText.value;

  @override
  void onInit() {
    final stored = JiruHubStorage.getSetting(SettingKey.theme);
    themeText.value =
        stored is String &&
            const {'system', 'light', 'dark', 'black'}.contains(stored)
        ? stored
        : 'system';
    desktopPalette.value =
        JiruHubStorage.settings.get(
          _desktopKey,
          defaultValue: themeText.value != 'black',
        ) ==
        true;
    super.onInit();
  }

  ThemeMode get theme {
    if (desktopPalette.value) return ThemeMode.dark;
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
    if (mode != 'eri') {
      await JiruHubStorage.setSetting(SettingKey.theme, mode);
      themeText.value = mode;
    }
    await JiruHubStorage.settings.put(_desktopKey, mode == 'eri');
    desktopPalette.value = mode == 'eri';
    Get.forceAppUpdate();
  }
}
