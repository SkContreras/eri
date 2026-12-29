import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/windows_texture_probe.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only a rendered opaque marker confirms a texture', () async {
    for (final color in [
      0xff00ff00,
      0xff000000,
      0x00000000,
      0x8000ff00,
      0xffffffff,
    ]) {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(ui.Color(color), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final scene =
          (ui.SceneBuilder()
                ..pushOffset(0, 0)
                ..addPicture(ui.Offset.zero, picture)
                ..pop())
              .build();
      try {
        expect(await verifyTexturePixel(scene), color == 0xff00ff00);
      } finally {
        picture.dispose();
      }
    }
  });

  test('a missing Flutter texture or invalid request fails closed', () async {
    const channel = MethodChannel('dev.sameeri/video_texture');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    installWindowsTextureProbe();
    addTearDown(() => channel.setMethodCallHandler(null));
    for (final call in [
      const MethodCall('verify', 0),
      const MethodCall('verify', -1),
      const MethodCall('verify', '42'),
      const MethodCall('other', 123),
      const MethodCall('verify', 987654321),
    ]) {
      final reply = await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(call),
        null,
      );
      expect(channel.codec.decodeEnvelope(reply!), isFalse);
    }
  });
}
