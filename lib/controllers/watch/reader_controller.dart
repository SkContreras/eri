import 'dart:async';
import 'package:jiruhub/services/reader/reader_union.dart';
import 'package:jiruhub/services/reader/offline_reader.dart';
import 'package:jiruhub/services/reader/reader_library.dart';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/home_controller.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/data/services/discover_request_scheduler.dart';
import 'package:jiruhub/data/services/extension_service.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/models/history.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

abstract class ReaderController<T> extends GetxController {
  final String title;
  final List<ExtensionEpisode> playList;
  final String detailUrl;
  final int playIndex;
  final int episodeGroupId;
  final ExtensionService runtime;
  final String? cover;
  final String anilistID;

  ReaderController({
    required this.title,
    required this.playList,
    required this.detailUrl,
    required this.playIndex,
    required this.episodeGroupId,
    required this.runtime,
    required this.anilistID,
    this.cover,
  });

  bool get offline => runtime is OfflineReader;
  String get series => offline
      ? detailUrl
      : readerId([runtime.extension.package, detailUrl, episodeGroupId]);
  Future<void> downloadChapter(
    ChapterTransfer transfer,
    void Function(int, int) progress,
  ) async {
    final ep = playList[index.value];
    final library = ReaderLibrary.profile();
    final data = await ReaderPlan.resolve(ep,runtime).watchForDownload(ep.url);
    await library.download(
      transfer: transfer,
      progress: progress,
      series: series,
      chapter: ep.url,
      title: title,
      name: ep.name,
      number: ep.episodeNumber,
      data: data,
    );
  }

  final watchData = Rx<T?>(null);
  final error = ''.obs;
  final isShowControlPanel = false.obs;
  late final index = playIndex.obs;
  final itemPositionsListener = ItemPositionsListener.create();
  Timer? _timer;
  Worker? _chapters;
  DiscoverCancellation? _request;
  bool _closed = false;
  int? _loadedChapter;
  late final Future<int> _resume = _resumePage();
  bool _restore = true;
  int _page = 0;

  // Reading this in a list builder must not subscribe the whole chapter to
  // every change in scroll position. Only the manga counter needs a signal.
  int get initialScrollIndex => _page;

  int pageCount(T chapter);

  @protected
  bool get hasCurrentChapter =>
      !_closed && _loadedChapter == index.value && watchData.value != null;

  @override
  void onInit() {
    super.onInit();
    itemPositionsListener.itemPositions.addListener(_onScroll);
    _chapters = ever(index, (chapter) {
      if (chapter == index.value) unawaited(getContent());
    });
    unawaited(getContent());
  }

  void _onScroll() {
    final positions = itemPositionsListener.itemPositions.value;
    if (positions.isNotEmpty && hasCurrentChapter) {
      final visible = positions.where(
        (p) => p.itemTrailingEdge > 0 && p.itemLeadingEdge < 1,
      );
      if (visible.isNotEmpty) {
        recordPage(visible.map((p) => p.index).reduce((a, b) => a < b ? a : b));
      }
    }
  }

  Timer? _debounce;
  Future<void> _writes = Future.value();
  void _bookmark() {
    _debounce?.cancel();
    final source = runtime;
    final selected = _loadedChapter;
    if (source is! OfflineReader || selected == null) return;
    final page = _page;
    final file = source.chapters[selected].bookmark;
    _writes = _writes
        .then((_) async {
          await file.writeAsString(page.toString());
        })
        .catchError((Object e) {
          debugPrint('Bookmark failed (${e.runtimeType})');
        });
  }

  void recordPage(int page) {
    if (_page == page) return;
    _page = page;
    if (offline && hasCurrentChapter) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 400), _bookmark);
    }
  }

  @protected
  Future<History?> readHistory() => DatabaseService.getHistoryByPackageAndUrl(
    runtime.extension.package,
    detailUrl,
  );

  Future<int> _resumePage() async {
    try {
      final saved = await readHistory();
      if (saved != null &&
          saved.episodeGroupId == episodeGroupId &&
          saved.episodeId == playIndex && (ReaderPlan.owners[playList[playIndex]]==null || saved.episodeTitle==playList[playIndex].name)) {
        return int.tryParse(saved.progress) ?? 0;
      }
    } catch (e) {
      debugPrint('Could not restore reader progress (${e.runtimeType})');
    }
    return 0;
  }

  @protected
  void leavingChapter(int selected, T data, int page) {}

  void _leaveChapter() {
    _bookmark();
    final selected = _loadedChapter;
    final chapter = watchData.value;
    if (selected != null && chapter != null && !offline) {
      leavingChapter(selected, chapter, _page);
    }
  }

  Future<void> getContent() async {
    if (_closed) return;
    final selected = index.value;
    _request?.cancel();
    final request = _request = DiscoverCancellation(useDiscoveryLimits: false);
    bool current() =>
        !_closed && identical(_request, request) && selected == index.value;
    _leaveChapter();
    error.value = '';
    watchData.value = null;
    _loadedChapter = null;
    recordPage(0);
    try {
      // Several navigation events can arrive before the next frame. Only
      // dispatch the last one, and cancel queued work on switch or exit.
      await Future<void>.value();
      if (!current()) return;
      final source = runtime;
      final resume = source is OfflineReader
          ? _writes.then((_) => source.chapters[selected].position())
          : _restore && selected == playIndex
          ? _resume
          : null;
      final chapter =
          await request.run(() => ReaderPlan.resolve(playList[selected],runtime).watch(playList[selected].url)) as T;
      if (!current()) return;
      final page = resume == null ? 0 : await resume;
      if (!current()) return;
      final count = pageCount(chapter);
      recordPage(count > 0 ? page.clamp(0, count - 1) : 0);
      _restore = false;
      _loadedChapter = selected;
      watchData.value = chapter;
    } catch (e) {
      if (current()) error.value = e.toString();
    } finally {
      if (identical(_request, request)) _request = null;
    }
  }

  void previousPage() {}

  void nextPage() {}

  void showControlPanel() {
    if (_closed) return;
    isShowControlPanel.value = true;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 3), () {
      isShowControlPanel.value = false;
    });
  }

  @protected
  Future<void> saveHistory(History history) async {
    await DatabaseService.putHistory(history);
    if (Get.isRegistered<HomePageController>()) {
      await Get.find<HomePageController>().refreshHistory();
    }
  }

  Future<void> _saveProgress(int selected, int count) async {
    try {
      await saveHistory(
        History()
          ..url = detailUrl
          ..episodeId = selected
          ..type = runtime.extension.type
          ..episodeGroupId = episodeGroupId
          ..package = runtime.extension.package
          ..episodeTitle = playList[selected].name
          ..title = title
          ..progress = _page.clamp(0, count - 1).toString()
          ..totalProgress = count.toString()
          ..cover = cover,
      );
    } catch (e) {
      debugPrint('Could not save reader progress (${e.runtimeType})');
    }
  }

  @override
  void onClose() {
    if (_closed) return;
    _leaveChapter();
    if (!offline && hasCurrentChapter) {
      final count = pageCount(watchData.value as T);
      if (count > 0) unawaited(_saveProgress(index.value, count));
    }
    _closed = true;
    _request?.cancel();
    _chapters?.dispose();
    _timer?.cancel();
    itemPositionsListener.itemPositions.removeListener(_onScroll);
    super.onClose();
  }
}
