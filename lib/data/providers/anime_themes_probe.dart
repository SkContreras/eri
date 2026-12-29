import 'dart:io';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import 'anime_themes_account.dart';
import 'anime_themes_browser.dart' show ThemesWindowsBrowser;

/// Manual Windows packaging check. Never opens an application or user profile.
/// No mutations, credentials or user data are sent or printed.
Future<void> runThemesWebProbe() async {
  final temporary = await Directory.systemTemp.createTemp('sameeri-themes-');
  final request = CancelToken();
  final client = AnimeThemesAccountClient(
    browser: ThemesWindowsBrowser(profile: temporary.path),
  );
  var ok = false;
  try {
    await client.inBrowser(request, () async {
      await client.favorites(AnimeThemesBrowser.marker, request);
    });
  } on AnimeThemesSessionExpired {
    // A fresh isolated profile should receive a successful, anonymous me=null.
    ok = true;
  } catch (error) {
    stdout.writeln(error is ThemesFailure ? error.name : error.runtimeType);
  } finally {
    try {
      await temporary.delete(recursive: true);
    } on FileSystemException {
      // WebView2 can hold a file until the process has finished exiting.
    }
  }
  stdout.writeln('AnimeThemes anonymous web probe: $ok');
  await ServicesBinding.instance.exitApplication(AppExitType.required);
}
