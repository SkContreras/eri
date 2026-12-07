import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/home_performance_profile.dart';

void main() {
  test('unknown or missing preferences default to balanced', () {
    expect(HomePerformanceProfile.parse(null), HomePerformanceProfile.balanced);
    expect(HomePerformanceProfile.parse('invalid'), HomePerformanceProfile.balanced);
    for (final profile in HomePerformanceProfile.values) {
      expect(HomePerformanceProfile.parse(profile.name), profile);
    }
  });
  test('economy disables autoplay, motion and speculative preload', () {
    final profile = HomePerformanceProfile.economy;
    expect(profile.autoplay, isFalse);
    expect(profile.animations, isFalse);
    expect(profile.preloadCount, 0);
    expect(profile.previewLimit, Duration.zero);
    expect(profile.previewResolution, isNull);
    expect(profile.previewFps, isNull);
    expect(profile.maxPreviewPlayers, 0);
  });
  test('balanced and cinematic have bounded preview and image budgets', () {
    expect(HomePerformanceProfile.balanced.previewLimit.inSeconds, 20);
    expect(HomePerformanceProfile.cinematic.previewLimit.inSeconds, 30);
    expect(HomePerformanceProfile.balanced.imageWidth, 1280);
    expect(HomePerformanceProfile.cinematic.imageWidth, 1920);
    expect(HomePerformanceProfile.balanced.previewResolution, 720);
    expect(HomePerformanceProfile.balanced.previewFps, 30);
    expect(HomePerformanceProfile.cinematic.previewResolution, 1080);
    expect(HomePerformanceProfile.cinematic.previewFps, 60);
    for (final profile in HomePerformanceProfile.values) {
      expect(profile.previewStartsMuted, isTrue);
    }
  });
}
