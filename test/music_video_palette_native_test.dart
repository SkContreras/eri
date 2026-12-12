import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/theme/video_palette.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  test('native video samples RGBA from two different scenes without a screen',
      () async {
    MediaKit.ensureInitialized(libmpv: Platform.environment['ERI_TEST_LIBMPV']);
    final temp = await Directory.systemTemp.createTemp('sameeri-palette-');
    final file = File('${temp.path}/scenes.mp4');
    final player = Player(configuration: const PlayerConfiguration(
        vo: 'null', muted: true, protocolWhitelist: ['file', 'data']));
    try {
      final clip = await Process.run('ffmpeg', [
        '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'color=c=red:s=96x54:r=10:d=4',
        '-f', 'lavfi', '-i', 'color=c=blue:s=96x54:r=10:d=4',
        '-filter_complex', '[0:v][1:v]concat=n=2:v=1:a=0',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-g', '10', file.path,
      ]);
      expect(clip.exitCode, 0, reason: clip.stderr.toString());
      final native = player.platform as NativePlayer;
      await native.setProperty('vid', 'auto');
      final palette = VideoPalette();
      final first = player.stream.position.firstWhere((p) => p.inMilliseconds > 250);
      await player.open(Media(file.uri.toString()));
      await first.timeout(const Duration(seconds: 10));
      await player.pause();
      final red = await native.screenshot(format: null, sampleColors: true);
      expect(red, hasLength(32 * 18 * 4));
      expect(red!.first, greaterThan(220));
      expect(red[2], lessThan(32));
      expect(palette.accept(red), isTrue);
      final second = player.stream.position.firstWhere((p) => p.inMilliseconds > 5500);
      await player.seek(const Duration(seconds: 5));
      await player.play();
      await second.timeout(const Duration(seconds: 10));
      await player.pause();
      final blue = await native.screenshot(format: null, sampleColors: true);
      expect(blue, hasLength(32 * 18 * 4));
      expect(blue!.first, lessThan(32));
      expect(blue[2], greaterThan(220));
      expect(palette.accept(blue), isTrue);
    } finally {
      await player.dispose();
      await MediaKit.waitForPendingDisposals();
      await temp.delete(recursive: true);
    }
  }, skip: !Platform.isLinux || Platform.environment['ERI_NATIVE_OFFLINE_TEST'] != '1',
      timeout: const Timeout(Duration(minutes: 1)));
}
