import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:jiruhub/models/home_performance_profile.dart';
import 'package:jiruhub/services/media/preview_track_selector.dart';

void main() {
  const low = VideoTrack('1', null, null, h: 480, fps: 30);
  const hd = VideoTrack('2', null, null, h: 720, fps: 30);
  const hd60 = VideoTrack('3', null, null, h: 720, fps: 60);
  const full = VideoTrack('4', null, null, h: 1080, fps: 60);
  const ultra = VideoTrack('5', null, null, h: 2160, fps: 60);

  test('balanced chooses highest available track meeting both goals', () {
    expect(selectPreviewTrack([low, hd, hd60, full, ultra],
      HomePerformanceProfile.balanced), hd);
  });
  test('cinematic chooses 1080p60 when available', () {
    expect(selectPreviewTrack([hd, full, ultra], HomePerformanceProfile.cinematic), full);
  });
  test('preserves automatic playback if only larger tracks exist', () {
    expect(selectPreviewTrack([full, ultra], HomePerformanceProfile.balanced), isNull);
  });
  test('uses best known resolution when no eligible frame rate exists', () {
    expect(selectPreviewTrack([hd60, ultra], HomePerformanceProfile.balanced), hd60);
  });
  test('ignores album artwork, placeholders and unknown dimensions', () {
    const art = VideoTrack('6', null, null, h: 720, fps: 30, albumart: true);
    expect(selectPreviewTrack([VideoTrack.auto(), VideoTrack.no(), art,
      const VideoTrack('7', null, null)], HomePerformanceProfile.balanced), isNull);
    expect(selectPreviewTrack([hd], HomePerformanceProfile.economy), isNull);
  });
}
