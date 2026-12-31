import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'reading_actions.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/watch/reader_controller.dart';
import 'package:jiruhub/utils/router.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/watch/playlist.dart';
import 'package:window_manager/window_manager.dart';

class ControlPanelHeader<T extends ReaderController<Object?>>
    extends StatefulWidget {
  const ControlPanelHeader(this.tag, {super.key, required this.buildSettings});
  final String tag;
  final WidgetBuilder buildSettings;

  @override
  State<ControlPanelHeader<T>> createState() => _ControlPanelHeaderState<T>();
}

class _ControlPanelHeaderState<T extends ReaderController<Object?>>
    extends State<ControlPanelHeader<T>> {
  fluent.FlyoutController? _playlistMenu;
  fluent.FlyoutController? _settingsMenu;

  @override
  void dispose() {
    _playlistMenu?.dispose();
    _settingsMenu?.dispose();
    super.dispose();
  }

  Widget _playlist(T reader, VoidCallback close) {
    final names = reader.playList.map((e) => e.name).toList(growable: false);
    return Obx(
      () => PlayList(
        title: reader.title,
        list: names,
        selectIndex: reader.index.value,
        onChange: (index) {
          close();
          if (mounted && !reader.isClosed && index < reader.playList.length) {
            reader.index.value = index;
          }
        },
      ),
    );
  }

  void _actions(T reader) {
    if (reader.playList.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ReadingActions(reader),
    );
  }

  Widget _buildAndroid(BuildContext context) {
    final reader = Get.find<T>(tag: widget.tag);
    return SafeArea(
      child: Container(
        height: 60,
        color: Theme.of(context).scaffoldBackgroundColor,
        child: AppBar(
          title: Text(reader.title),
          actions: [
            IconButton(
              tooltip: 'Lectura y progreso',
              onPressed: () => _actions(reader),
              icon: const Icon(Icons.bookmark_add_outlined),
            ),
            IconButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: widget.buildSettings,
              ),
              icon: const Icon(Icons.settings),
            ),
            IconButton(
              onPressed: reader.playList.isEmpty
                  ? null
                  : () => showModalBottomSheet<void>(
                      context: context,
                      builder: (sheet) =>
                          _playlist(reader, () => Navigator.of(sheet).pop()),
                    ),
              icon: const Icon(Icons.list),
            ),
          ],
        ),
      ),
    ).animate().fade();
  }

  Widget _buildDesktop(BuildContext context) {
    final reader = Get.find<T>(tag: widget.tag);
    final settings = _settingsMenu ??= fluent.FlyoutController();
    final playlist = _playlistMenu ??= fluent.FlyoutController();
    return Container(
      width: double.infinity,
      height: 40,
      color: fluent.FluentTheme.of(context).micaBackgroundColor,
      padding: const EdgeInsets.only(left: 16),
      child: DragToMoveArea(
        child: Row(
          children: [
            fluent.IconButton(
              icon: const Icon(fluent.FluentIcons.back),
              onPressed: reader.offline
                  ? () => Navigator.of(context).pop()
                  : RouterUtils.pop,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Obx(() {
                final index = reader.index.value;
                final chapter = index >= 0 && index < reader.playList.length
                    ? reader.playList[index].name
                    : '';
                return Text(
                  '${reader.title} · $chapter',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                );
              }),
            ),
            fluent.IconButton(
              icon: const Icon(Icons.bookmark_add_outlined, size: 19),
              onPressed: () => _actions(reader),
            ),
            fluent.FlyoutTarget(
              controller: settings,
              child: fluent.IconButton(
                icon: const Icon(fluent.FluentIcons.settings),
                onPressed: () =>
                    settings.showFlyout<void>(builder: widget.buildSettings),
              ),
            ),
            const SizedBox(width: 8),
            fluent.FlyoutTarget(
              controller: playlist,
              child: fluent.IconButton(
                icon: const Icon(fluent.FluentIcons.collapse_menu),
                onPressed: reader.playList.isEmpty
                    ? null
                    : () => playlist.showFlyout<void>(
                        builder: (menu) => SizedBox(
                          width: 300,
                          child: _playlist(
                            reader,
                            () => fluent.Flyout.of(menu).close(),
                          ),
                        ),
                      ),
              ),
            ),
            SizedBox(
              width: 138,
              child: WindowCaption(
                backgroundColor: Colors.transparent,
                brightness: fluent.FluentTheme.of(context).brightness,
              ),
            ),
          ],
        ),
      ),
    ).animate().fade();
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
