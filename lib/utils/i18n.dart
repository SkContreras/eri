import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';
import 'package:flutter_i18n/loaders/decoders/json_decode_strategy.dart';
import 'package:get/get.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

BuildContext? get _context =>
    Platform.isAndroid ? Get.context : rootNavigatorKey.currentContext;

class I18nUtils {
  static final flutterI18nDelegate = FlutterI18nDelegate(
    translationLoader: FileTranslationLoader(
      useCountryCode: false,
      fallbackFile: 'en',
      basePath: 'assets/i18n',
      forcedLocale: Locale(JiruHubStorage.getSetting(SettingKey.language)),
      decodeStrategies: [JsonDecodeStrategy()],
    ),
  );

// 获取当前语言
  static Locale? get currentLanguage {
    final context = _context;
    return context == null ? null : FlutterI18n.currentLocale(context);
  }

// 切换语言
  static Future changeLanguage(String locale) async {
    final context = _context;
    if (context == null) return;
    await FlutterI18n.refresh(context, Locale(locale));
    await Get.forceAppUpdate();
  }
}

extension I18nString on String {
  String get i18n {
    final context = _context;
    if (context == null) return this;
    return FlutterI18n.translate(context, this);
  }
}
