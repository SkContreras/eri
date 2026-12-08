import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';

void main() {
  test('universal asset preserves source and supplied metadata', () {
    final asset = TrailerAsset.youtube('abcdefghijk',
      provider: 'anilist', language: 'ja', official: true,
      duration: const Duration(seconds: 90), resolution: 1080)!;
    expect(asset.source, TrailerSource.youtube);
    expect(asset.reference, 'abcdefghijk');
    expect(asset.provider, 'anilist');
    expect(asset.language, 'ja');
    expect(asset.official, isTrue);
    expect(asset.duration, const Duration(seconds: 90));
    expect(asset.resolution, 1080);
  });

  test('unknown or invalid optional metadata stays unknown', () {
    final asset = TrailerAsset.youtube('abcdefghijk')!;
    expect(asset.provider, 'youtube');
    expect(asset.language, isNull);
    expect(asset.official, isFalse);
    expect(asset.duration, isNull);
    expect(asset.resolution, isNull);
    final invalid = TrailerAsset.youtube('abcdefghijk',
      language: ' ', duration: Duration.zero, resolution: -1)!;
    expect(invalid.language, isNull);
    expect(invalid.duration, isNull);
    expect(invalid.resolution, isNull);
    expect(TrailerAsset.youtube('abcdefghijk', provider: ' '), isNull);
    expect(TrailerAsset.youtube('invalid', official: true), isNull);
  });

  test('validates YouTube IDs and rejects malformed values', () {
    expect(TrailerAsset.youtube('abcdefghijk')?.source, TrailerSource.youtube);
    expect(TrailerAsset.youtube('invalid'), isNull);
    expect(TrailerAsset.youtube(null), isNull);
  });
  testWidgets('disabling preview cancels pending playback', (tester) async {
    final controller = FeaturedMediaController();
    controller.select(TrailerAsset.youtube('abcdefghijk'), enabled: true);
    expect(controller.state, FeaturedMediaState.waiting);
    controller.select(null, enabled: false);
    await tester.pump(const Duration(seconds: 4));
    expect(controller.state, FeaturedMediaState.idle);
    expect(controller.video, isNull);
    controller.dispose();
  });
  testWidgets('rapid switching or skip cancels pending preview loads', (tester) async {
    final controller = FeaturedMediaController();
    for (var i = 0; i < 30; i++) {
      controller.select(TrailerAsset.youtube(i.toString().padLeft(11, '0')), enabled: true);
    }
    controller.skip();
    await tester.pump(const Duration(seconds: 5));
    expect(controller.state, FeaturedMediaState.finished);
    expect(controller.video, isNull);
    controller.dispose();
  });
}
