import 'package:jiruhub/controllers/watch/comic_controller.dart';
import 'package:jiruhub/models/manga_setting.dart';
import 'package:flutter/material.dart';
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
    return Obx(
      () => Stack(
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
                final rtl =
                    c is ComicController &&
                    c.readType.value == MangaReadMode.rightToLeft;
                if (x < unit) return rtl ? c.nextPage() : c.previousPage();
                if (x > 2 * unit) return rtl ? c.previousPage() : c.nextPage();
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
              child: ControlPanelHeader<T>(tag, buildSettings: buildSettings),
            ),
            // 底部控制
            Positioned(
              right: 0,
              left: 0,
              bottom: 0,
              child: ControlPanelFooter<T>(tag),
            ),
          ],
        ],
      ),
    );
  }
}
