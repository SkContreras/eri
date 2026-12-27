import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

/// The runner shows the first (startup) frame. Finish the style and the one
/// bounds update before building Home. The plugin doesn't await its callback.
Future<void> configureWindowsWindow(Size size, Offset? savedPosition) async {
  const deadline = Duration(seconds: 3);
  await windowManager
      .waitUntilReadyToShow(
        const WindowOptions(titleBarStyle: TitleBarStyle.hidden),
      )
      .timeout(deadline);
  // Centering queries all displays. Skip that round trip when restoring.
  final position =
      savedPosition ??
      await calcWindowPosition(size, Alignment.center).timeout(deadline);
  await windowManager.setBounds(position & size).timeout(deadline);
}
