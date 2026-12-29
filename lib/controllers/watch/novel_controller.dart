import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/watch/reader_controller.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';

class NovelController extends ReaderController<ExtensionFikushonWatch> {
  NovelController({
    required super.title,
    required super.playList,
    required super.detailUrl,
    required super.playIndex,
    required super.episodeGroupId,
    required super.runtime,
    required super.cover,
    required super.anilistID,
  });

  final fontSize = 18.0.obs;

  @override
  void onInit() {
    final Object? savedSize = JiruHubStorage.getSetting(
      SettingKey.novelFontSize,
    );
    if (savedSize is num && savedSize.isFinite) {
      fontSize.value = savedSize.toDouble().clamp(12.0, 24.0);
    }
    super.onInit();
  }

  // The scroll positions include the title and subtitle rows.
  @override
  int pageCount(ExtensionFikushonWatch chapter) => chapter.content.length + 2;

  Future<void> saveFontSize(double size) async {
    try {
      await JiruHubStorage.setSetting(SettingKey.novelFontSize, size);
    } catch (e) {
      debugPrint('Could not save novel font size (${e.runtimeType})');
    }
  }
}
