import 'package:flutter/material.dart';
import 'package:get/get.dart' show Get, Inst, Obx;
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/theme/sameeri_palette.dart';

/// Dialog routes can sit above the current page's Theme. Follow the same
/// palette as the title bar unless the caller supplies its own artwork.
class SameeriOverlayTheme extends StatelessWidget {
  const SameeriOverlayTheme({super.key, required this.child, this.artwork});

  final Widget child;
  final SameeriPalette? artwork;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    Widget themed(ThemeData theme) {
      final scheme = theme.colorScheme;
      return Theme(
        data: theme.copyWith(
          dialogTheme: theme.dialogTheme.copyWith(
            backgroundColor: scheme.surfaceContainer,
            surfaceTintColor: Colors.transparent,
          ),
        ),
        child: child,
      );
    }

    if (artwork case final colors?) return themed(colors.materialTheme(base));
    if (!Get.isRegistered<PaletteController>()) {
      return themed(
        base.brightness == Brightness.dark
            ? base
            : SameeriPalette.inherited(context).materialTheme(base),
      );
    }
    final controller = Get.find<PaletteController>();
    return Obx(() => themed(controller.chrome.materialTheme(base)));
  }
}
