import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/controllers/watch/comic_controller.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/cache_network_image.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/progress.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:extended_image/extended_image.dart';

class ComicReaderContent extends StatefulWidget {
  const ComicReaderContent(this.tag, {super.key});
  final String tag;

  @override
  State<ComicReaderContent> createState() => _ComicReaderContentState();
}

class _ComicReaderContentState extends State<ComicReaderContent> {
  final FocusNode _focusNode = FocusNode();

  late final _c = Get.find<ComicController>(tag: widget.tag);

  // 按下数量
  final List<int> _pointer = [];

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _endPointer(PointerEvent event) {
    _pointer.remove(event.pointer);
    if (_pointer.length < 2) _c.isZoom.value = false;
  }

  Widget _buildPlaceholder(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final height = MediaQuery.of(context).size.height;
    return SizedBox(
      width: width,
      height: height,
      child: const Center(child: ProgressRing()),
    );
  }

  Widget _buildDisplay(Widget child) {
    return Stack(
      children: [
        child,
        Positioned(
          bottom: 0,
          child: Container(
            color: Colors.black.withAlpha(200),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
            child: Obx(
              () => Text(
                "${_c.currentPage.value + 1}/${_c.watchData.value?.urls.length ?? 0}",
                style: const TextStyle(color: Colors.white, fontSize: 15),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildContent() {
    late Color backgroundColor;
    if (Platform.isAndroid) {
      backgroundColor = Theme.of(context).colorScheme.surface;
    } else {
      backgroundColor = fluent.FluentTheme.of(context).micaBackgroundColor;
    }
    return KeyboardListener(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _c.onKey,
      child: Container(
        color: backgroundColor,
        width: double.infinity,
        child: LayoutBuilder(
          builder: ((context, constraints) {
            final maxWidth = constraints.maxWidth;
            return Obx(() {
              if (_c.error.value.isNotEmpty) {
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(_c.error.value),
                    PlatformButton(
                      child: Text('common.retry'.i18n),
                      onPressed: () {
                        _c.getContent();
                      },
                    ),
                  ],
                );
              }

              // 加载中
              if (_c.watchData.value == null) {
                return const Center(child: ProgressRing());
              }

              final viewPadding = maxWidth > 800 ? ((maxWidth - 800) / 2) : 0.0;
              final chapter = _c.watchData.value!;
              final images = chapter.urls;
              final readerType = _c.readType.value;

              if (readerType == MangaReadMode.webTonn) {
                final width = MediaQuery.of(context).size.width;
                final height = MediaQuery.of(context).size.height;
                return SizedBox(
                  width: width,
                  height: height,
                  child: Listener(
                    onPointerDown: (event) {
                      _pointer.add(event.pointer);
                      if (_pointer.length == 2) {
                        _c.isZoom.value = true;
                      }
                    },
                    onPointerUp: _endPointer,
                    onPointerCancel: _endPointer,
                    child: InteractiveViewer(
                      scaleEnabled: _c.isZoom.value,
                      child: ScrollablePositionedList.builder(
                        physics: _c.isZoom.value
                            ? const NeverScrollableScrollPhysics()
                            : null,
                        padding: EdgeInsets.symmetric(horizontal: viewPadding),
                        key: ObjectKey(chapter),
                        initialScrollIndex: _c.initialScrollIndex,
                        itemScrollController: _c.itemScrollController,
                        itemPositionsListener: _c.itemPositionsListener,
                        scrollOffsetController: _c.scrollOffsetController,
                        itemBuilder: (context, index) {
                          final url = images[index];
                          if (_c.offline) {
                            return Image.file(
                              File(url),
                              fit: BoxFit.fitWidth,
                              width: double.infinity,
                              errorBuilder: (_, __, ___) =>
                                  const Center(child: Icon(Icons.broken_image)),
                            );
                          }
                          return CacheNetWorkImagePic(
                            url,
                            fit: BoxFit.fitWidth,
                            placeholder: _buildPlaceholder(context),
                            headers: chapter.headers,
                          );
                        },
                        itemCount: images.length,
                      ),
                    ),
                  ),
                );
              }

              return _ComicPager(
                key: ObjectKey(chapter),
                reader: _c,
                reverse: readerType == MangaReadMode.rightToLeft,
                count: images.length,
                itemBuilder: (BuildContext context, int index) {
                  final url = images[index];
                  return Container(
                    padding: EdgeInsets.symmetric(horizontal: viewPadding),
                    child: _c.offline
                        ? ExtendedImage.file(
                            File(url),
                            mode: ExtendedImageMode.gesture,
                            fit: BoxFit.contain,
                          )
                        : CacheNetWorkImagePic(
                            url,
                            mode: ExtendedImageMode.gesture,
                            key: ValueKey(url),
                            fit: BoxFit.contain,
                            placeholder: _buildPlaceholder(context),
                            headers: chapter.headers,
                          ),
                  );
                },
              );
            });
          }),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: (context) {
        return Scaffold(body: SafeArea(child: _buildDisplay(_buildContent())));
      },
      desktopBuilder: (context) => _buildDisplay(_buildContent()),
    );
  }
}

/// Recreate the page controller with the saved page when switching from a
/// vertical strip or opening a new chapter, even within the same frame.
class _ComicPager extends StatefulWidget {
  const _ComicPager({
    required super.key,
    required this.reader,
    required this.reverse,
    required this.count,
    required this.itemBuilder,
  });

  final ComicController reader;
  final bool reverse;
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_ComicPager> createState() => _ComicPagerState();
}

class _ComicPagerState extends State<_ComicPager> {
  late final ExtendedPageController _pager;

  @override
  void initState() {
    super.initState();
    _pager = ExtendedPageController(
      initialPage: widget.reader.initialScrollIndex,
      keepPage: false,
    );
    widget.reader.pager = _pager;
  }

  @override
  void dispose() {
    if (identical(widget.reader.pager, _pager)) widget.reader.pager = null;
    _pager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExtendedImageGesturePageView.builder(
    controller: _pager,
    itemCount: widget.count,
    reverse: widget.reverse,
    onPageChanged: widget.reader.recordPage,
    itemBuilder: widget.itemBuilder,
  );
}
