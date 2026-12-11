import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';

void main() {
  test('missing or invalid preference uses safe automatic mode', () {
    for (final value in [null, '', 'unknown', 1]) {
      expect(resolveEpisodeRenderMode(saved: value), EpisodeRenderMode.auto);
    }
    expect(EpisodeRenderMode.auto.requestHardware, isFalse);
  });

  test('explicit hardware requests GPU; software keeps CPU textures', () {
    expect(resolveEpisodeRenderMode(saved: 'hardware').requestHardware, isTrue);
    expect(resolveEpisodeRenderMode(saved: 'software').requestHardware, isFalse);
  });

  test('Linux selects supported copy-back decoders only in Hardware mode', () {
    expect(EpisodeRenderMode.hardware.linuxHwdec, 'auto-copy');
    expect(EpisodeRenderMode.auto.linuxHwdec, 'no');
    expect(EpisodeRenderMode.software.linuxHwdec, 'no');
  });

  test('diagnostic override takes precedence over stored mode and legacy flag', () {
    expect(resolveEpisodeRenderMode(saved: 'software', environment: {
      'SAMEERI_EPISODE_RENDER_MODE': 'hardware',
      'SAMEERI_EPISODE_SOFTWARE_RENDER': '1',
    }), EpisodeRenderMode.hardware);
    expect(resolveEpisodeRenderMode(saved: 'hardware', environment: {
      'SAMEERI_EPISODE_SOFTWARE_RENDER': '1',
    }), EpisodeRenderMode.software);
    expect(resolveEpisodeRenderMode(saved: 'hardware', environment: {
      'SAMEERI_EPISODE_RENDER_MODE': 'invalid',
    }), EpisodeRenderMode.hardware);
  });
}
