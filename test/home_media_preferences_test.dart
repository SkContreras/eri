import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:jiruhub/models/home_media_preferences.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

void main() {
  test('duration preference cannot exceed profile and invalid values fall back', () {
    expect(HomeMediaPreferences.effectiveLimit(HomePerformanceProfile.economy, 30), Duration.zero);
    expect(HomeMediaPreferences.effectiveLimit(HomePerformanceProfile.balanced, 30), const Duration(seconds:20));
    expect(HomeMediaPreferences.effectiveLimit(HomePerformanceProfile.cinematic, 0), const Duration(seconds:30));
    expect(HomeMediaPreferences.effectiveLimit(HomePerformanceProfile.cinematic, 10), const Duration(seconds:10));
    expect(HomeMediaPreferences.parseSeconds('30'), 0);
    expect(HomeMediaPreferences.parseSeconds(-1), 0);
  });
  test('existing Hive settings persist new preferences across reopen', () async {
    final directory = await Directory.systemTemp.createTemp('home-media-settings-');
    Hive.init(directory.path);
    try {
      var box = await Hive.openBox('settings');
      await box.putAll({
        SettingKey.homeAutoplay:true,
        SettingKey.homeYouTubePreview:true,
        SettingKey.homeSound:true,
        SettingKey.homePreviewSeconds:15,
        SettingKey.homePerformanceProfile:'balanced',
      });
      await box.close();
      box = await Hive.openBox('settings');
      final prefs = HomeMediaPreferences(
        autoplay:box.get(SettingKey.homeAutoplay) == true,
        youtube:box.get(SettingKey.homeYouTubePreview) == true,
        directSound:box.get(SettingKey.homeSound) == true,
        profile:HomePerformanceProfile.parse(box.get(SettingKey.homePerformanceProfile)),
        seconds:HomeMediaPreferences.parseSeconds(box.get(SettingKey.homePreviewSeconds)));
      expect(prefs.automatic, isTrue);
      expect(prefs.youtube, isTrue);
      expect(prefs.directSound, isTrue);
      expect(prefs.limit, const Duration(seconds:15));
    } finally { await Hive.close(); await directory.delete(recursive:true); }
  });
}
