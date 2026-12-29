import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/watch/reader_controller.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/button.dart';

class ControlPanelFooter<T extends ReaderController<Object?>>
    extends StatelessWidget {
  const ControlPanelFooter(this.tag, {super.key});
  final String tag;

  @override
  Widget build(BuildContext context) {
    final c = Get.find<T>(tag: tag);
    return Container(
      height: 80,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: Platform.isAndroid
            ? Theme.of(context).colorScheme.surface.withValues(alpha: 0.9)
            : Colors.transparent,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(40),
          topRight: Radius.circular(40),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Obx(
        () => Row(
          children: [
            if (c.index.value > 0 && c.index.value < c.playList.length)
              PlatformFilledButton(
                child: Text('common.previous'.i18n),
                onPressed: () {
                  c.index.value--;
                },
              ),
            const Spacer(),
            if (c.index.value >= 0 && c.index.value + 1 < c.playList.length)
              PlatformFilledButton(
                child: Text('common.next'.i18n),
                onPressed: () {
                  c.index.value++;
                },
              ),
          ],
        ),
      ),
    ).animate().fade();
  }
}
