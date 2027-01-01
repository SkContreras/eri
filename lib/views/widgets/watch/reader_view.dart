import 'package:jiruhub/controllers/watch/comic_controller.dart';
import 'package:flutter/material.dart';
import 'comic_overlay.dart';
import 'package:get/get.dart';
import 'package:jiruhub/utils/layout.dart';
import 'package:jiruhub/views/widgets/watch/control_panel_footer.dart';
import 'package:jiruhub/views/widgets/watch/control_panel_header.dart';
import 'package:jiruhub/controllers/watch/reader_controller.dart';

class ReaderView<T extends ReaderController<Object?>> extends StatelessWidget {
  const ReaderView(
    this.tag, {
    super.key,
    required this.content,
    required this.buildSettings,
  });
  final String tag;
  final Widget content;
  final Widget Function(BuildContext context) buildSettings;

  @override
  Widget build(BuildContext context) {
    final c = Get.find<T>(tag: tag);
    if (c is ComicController) return ComicOverlay(c, content);
    return Obx(
      () => Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                MouseRegion(
                  onHover: (event) {
                    if (event.position.dy < 60) {
                      c.showControlPanel();
                    }
                    if (event.position.dy > LayoutUtils.height - 60) {
                      c.showControlPanel();
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTapUp: (details) {
                      if (c.error.value.isNotEmpty) return;
                      final unit = context.size!.width / 3;
                      final x = details.localPosition.dx;
                      if (x < unit) return c.previousPage();
                      if (x > unit * 2) return c.nextPage();
                      if (c.isShowControlPanel.value) {
                        c.isShowControlPanel.value = false;
                      } else {
                        c.showControlPanel();
                      }
                    },
                    child: content,
                  ),
                ),

                if (c.isShowControlPanel.value) ...[
                  // 顶部控制
                  Positioned(
                    child: ControlPanelHeader<T>(
                      tag,
                      buildSettings: buildSettings,
                    ),
                  ),

                  Positioned(
                    right: 0,
                    left: 0,
                    bottom: 0,
                    child: ControlPanelFooter<T>(tag),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
