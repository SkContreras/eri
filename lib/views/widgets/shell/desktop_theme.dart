import 'package:flutter/material.dart';

final desktopMaterialTheme = ThemeData(
  brightness: Brightness.dark,
  colorScheme: const ColorScheme.dark(
    primary: Color(0xFFFF9ECB),
    onPrimary: Color(0xFF2C1020),
    secondary: Color(0xFF77E4DA),
    secondaryContainer: Color(0xFF254549),
    onSecondaryContainer: Color(0xFFB4F5EF),
    primaryContainer: Color(0xFF512B46),
    onPrimaryContainer: Color(0xFFFFDBEB),
    surface: Color(0xFF171A2D),
    surfaceContainer: Color(0xFF202438),
    surfaceContainerHighest: Color(0xFF30354D),
    onSurface: Color(0xFFF6F5FC),
    onSurfaceVariant: Color(0xFFCACBDC),
    outline: Color(0xFF74798F),
    outlineVariant: Color(0xFF42465D),
  ),
  progressIndicatorTheme: const ProgressIndicatorThemeData(
    color: Color(0xFF77E4DA),
    linearTrackColor: Color(0xFF373B50),
  ),
  tooltipTheme: const TooltipThemeData(
    waitDuration: Duration(milliseconds: 450),
    textStyle: TextStyle(color: Colors.white, fontSize: 13),
    decoration: BoxDecoration(
      color: Color(0xFF2B3046),
      borderRadius: BorderRadius.all(Radius.circular(8)),
    ),
  ),
);
