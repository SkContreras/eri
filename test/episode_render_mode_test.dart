import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/services/media/episode_render_mode.dart';

void main() {
  const cpu = (hardware: false, hwdec: 'no');
  const copyBack = (hardware: true, hwdec: 'auto-copy');

  test('automatic mode follows the platform for new and existing profiles', () {
    for (final value in [null, '', 'unknown', 1, 'auto']) {
      final mode = resolveEpisodeRenderMode(saved: value);
      expect(mode, EpisodeRenderMode.auto);
      expect(
        mode.desktopConfiguration(isLinux: true, windowsHasHardware: null),
        copyBack,
      );
      expect(
        mode.desktopConfiguration(isLinux: false, windowsHasHardware: true),
        copyBack,
      );
      expect(
        mode.desktopConfiguration(isLinux: false, windowsHasHardware: false),
        cpu,
      );
      expect(
        mode.desktopConfiguration(isLinux: false, windowsHasHardware: null),
        cpu,
      );
    }
  });

  test('explicit hardware preserves the Windows platform decoder', () {
    final mode = resolveEpisodeRenderMode(saved: 'hardware');
    expect(
      mode.desktopConfiguration(isLinux: true, windowsHasHardware: null),
      copyBack,
    );
    expect(
      mode.desktopConfiguration(isLinux: false, windowsHasHardware: null),
      (hardware: true, hwdec: null),
    );
  });

  test('software disables both GPU paths even with Linux acceleration on', () {
    for (final mode in [
      resolveEpisodeRenderMode(saved: 'software'),
      resolveEpisodeRenderMode(
        saved: 'auto',
        environment: const {'SAMEERI_EPISODE_RENDER_MODE': 'software'},
      ),
      resolveEpisodeRenderMode(
        saved: 'auto',
        environment: const {'SAMEERI_EPISODE_SOFTWARE_RENDER': '1'},
      ),
    ]) {
      expect(
        mode.desktopConfiguration(isLinux: true, windowsHasHardware: null),
        cpu,
      );
      expect(
        mode.desktopConfiguration(isLinux: false, windowsHasHardware: null),
        cpu,
      );
    }
  });

  test(
    'diagnostic override takes precedence over stored mode and legacy flag',
    () {
      expect(
        resolveEpisodeRenderMode(
          saved: 'software',
          environment: {
            'SAMEERI_EPISODE_RENDER_MODE': 'hardware',
            'SAMEERI_EPISODE_SOFTWARE_RENDER': '1',
          },
        ),
        EpisodeRenderMode.hardware,
      );
      expect(
        resolveEpisodeRenderMode(
          saved: 'hardware',
          environment: {'SAMEERI_EPISODE_SOFTWARE_RENDER': '1'},
        ),
        EpisodeRenderMode.software,
      );
      expect(
        resolveEpisodeRenderMode(
          saved: 'hardware',
          environment: {'SAMEERI_EPISODE_RENDER_MODE': 'invalid'},
        ),
        EpisodeRenderMode.hardware,
      );
    },
  );
}
