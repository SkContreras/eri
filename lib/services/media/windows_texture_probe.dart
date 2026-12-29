import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

const _channel = MethodChannel('dev.sameeri/video_texture');

/// Called before creating any Windows output. The native worker clears a
/// private candidate to opaque green. Only a successful Flutter import and
/// sample of that exact registration can return the expected pixel.
void installWindowsTextureProbe() {
  _channel.setMethodCallHandler((call) async {
    final id = call.arguments;
    if (call.method != 'verify' || id is! int || id <= 0) return false;
    try {
      final scene =
          (ui.SceneBuilder()
                ..pushOffset(0, 0)
                ..addTexture(
                  id,
                  width: 1,
                  height: 1,
                  filterQuality: ui.FilterQuality.none,
                )
                ..pop())
              .build();
      return await verifyTexturePixel(
        scene,
      ).timeout(const Duration(seconds: 2), onTimeout: () => false);
    } catch (_) {
      return false;
    }
  });
}

/// Consumes the scene, including a sample that completes after cancellation.
/// No sampling of a user's video or readback during normal playback.
Future<bool> verifyTexturePixel(ui.Scene scene) async {
  ui.Image? image;
  try {
    image = await scene.toImage(1, 1);
    final pixel = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return pixel != null &&
        pixel.lengthInBytes == 4 &&
        pixel.getUint8(0) < 16 &&
        pixel.getUint8(1) > 239 &&
        pixel.getUint8(2) < 16 &&
        pixel.getUint8(3) == 255;
  } finally {
    image?.dispose();
    scene.dispose();
  }
}
