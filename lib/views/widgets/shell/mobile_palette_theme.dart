import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/application_controller.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'desktop_theme.dart';

class MobilePaletteTheme extends StatelessWidget {
  const MobilePaletteTheme({
    super.key,
    required this.controller,
    required this.child,
  });
  final ApplicationController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => Obx(() {
    final style = Appearance.shared;
    final palette = Get.find<PaletteController>().current;
    final content = CatalogDensity(
      columns: style.values.value['columns'] as int,
      child: child,
    );
    final base = Theme.of(context);
    if (!controller.desktopPalette.value &&
        base.brightness == Brightness.light &&
        style.palette == null) {
      // Keep Android's light surfaces readable while following the banner.
      final scheme = ColorScheme.fromSeed(seedColor: palette.accent);
      return Theme(
        data: base.copyWith(
          colorScheme: scheme,
          primaryColor: scheme.primary,
          scaffoldBackgroundColor: scheme.surface,
          appBarTheme: base.appBarTheme.copyWith(
            backgroundColor: scheme.surface,
            foregroundColor: scheme.onSurface,
          ),
        ),
        child: content,
      );
    }
    final black = controller.mobileTheme == 'black';
    final data = palette.materialTheme(desktopMaterialTheme);
    return Theme(
      data: data.copyWith(
        scaffoldBackgroundColor: black ? Colors.black : palette.background,
        appBarTheme: AppBarThemeData(
          backgroundColor: black ? Colors.black : palette.background,
          foregroundColor: data.colorScheme.onSurface,
          elevation: 0,
          scrolledUnderElevation: 0,
          titleTextStyle: data.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -.6,
          ),
        ),
      ),
      child: content,
    );
  });
}
