import 'dart:async';

import 'package:extended_image/extended_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/watch/reader_controller.dart';
import 'package:jiruhub/services/reader/reading_tracker.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

class ComicController extends ReaderController<ExtensionMangaWatch> {
  ComicController({
    required super.title,
    required super.playList,
    required super.detailUrl,
    required super.playIndex,
    required super.episodeGroupId,
    required super.runtime,
    required super.cover,
    required super.anilistID,
  });

  static MangaReadMode _defaultMode() {
    final Object? saved = JiruHubStorage.getSetting(SettingKey.readingMode);
    return MangaReadMode.values.firstWhere(
      (mode) => mode.name == saved,
      orElse: () => MangaReadMode.standard,
    );
  }

  late final readType = _defaultMode().obs;
  final currentPage = 0.obs;
  final isZoom = false.obs;
  final itemScrollController = ItemScrollController();
  final scrollOffsetController = ScrollOffsetController();

  // The mounted pager owns the controller and its scroll positions.
  ExtendedPageController? pager;
  bool _modeChanged = false;

  @override
  void onInit() {
    super.onInit();
    unawaited(_loadMode());
  }

  Future<void> _loadMode() async {
    try {
      final mode = await DatabaseService.getMnagaReaderType(
        detailUrl,
        readType.value,
      );
      if (!_modeChanged && !isClosed) readType.value = mode;
    } catch (e) {
      debugPrint('Could not read manga mode (${e.runtimeType})');
    }
  }

  Future<void> setReadType(MangaReadMode mode) async {
    _modeChanged = true;
    if (readType.value == mode) return;
    readType.value = mode;
    try {
      await DatabaseService.setMangaReaderType(detailUrl, mode);
    } catch (e) {
      debugPrint('Could not save manga mode (${e.runtimeType})');
    }
  }

  @override
  int pageCount(ExtensionMangaWatch chapter) => chapter.urls.length;

  @override
  void recordPage(int page) {
    super.recordPage(page);
    currentPage.value = page;
  }

  void onKey(KeyEvent event) {
    isZoom.value = HardwareKeyboard.instance.isControlPressed;
    if (event is KeyUpEvent) return;
    final key = event.logicalKey;
    final rtl = readType.value == MangaReadMode.rightToLeft;
    if (key == LogicalKeyboardKey.arrowLeft) {
      return rtl ? nextPage() : previousPage();
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      return rtl ? previousPage() : nextPage();
    }
    if (readType.value == MangaReadMode.webTonn) {
      if (key == LogicalKeyboardKey.arrowUp) previousPage();
      if (key == LogicalKeyboardKey.arrowDown) nextPage();
    }
  }

  @override
  void nextPage() => _move(1);

  @override
  void previousPage() => _move(-1);

  void jumpPage(int target){
    if(!hasCurrentChapter || target<0 || target>=watchData.value!.urls.length)return;
    if(readType.value==MangaReadMode.webTonn){
      if(itemScrollController.isAttached)itemScrollController.jumpTo(index:target);
    }else if(pager?.hasClients==true){
      pager!.jumpToPage(target);
    }
  }

  void _move(int step) {
    if (!hasCurrentChapter) return;
    if (readType.value == MangaReadMode.webTonn) {
      if (itemScrollController.isAttached) {
        scrollOffsetController.animateScroll(
          duration: const Duration(milliseconds: 100),
          curve: Curves.ease,
          offset: step * 200.0,
        );
      }
      return;
    }
    final active = pager;
    if (active == null || !active.hasClients) return;
    const duration = Duration(milliseconds: 300);
    if (step > 0) {
      active.nextPage(duration: duration, curve: Curves.ease);
    } else {
      active.previousPage(duration: duration, curve: Curves.ease);
    }
  }

  Future<void> _track(int id, int chapter) async {
    final tracker = ReadingTracker();
    try {
      await tracker.sync(ReadingService.aniList, id, chapter);
    } catch (e) {
      debugPrint('Could not sync manga progress (${e.runtimeType})');
    } finally {
      tracker.close();
    }
  }

  @override
  void leavingChapter(int selected, ExtensionMangaWatch data, int page) {
    final id = int.tryParse(anilistID);
    if (id != null &&
        data.urls.isNotEmpty &&
        page == data.urls.length - 1 &&
        JiruHubStorage.getSetting(SettingKey.autoTracking) == true) {
      final number = chapterNumber(playList[selected]);
      if (number != null) unawaited(_track(id, number));
    }
  }

  @override
  void onClose() {
    _modeChanged = true;
    super.onClose();
  }
}
