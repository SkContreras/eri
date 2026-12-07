import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/data/providers/trailers/trailer_resolver.dart';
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

  test('direct resolution preserves metadata without weakening validation', () {
    final asset = TrailerResolver.direct('https://example.org/preview.mp4',
      provider: 'licensed-catalog', language: 'es_MX', official: true,
      duration: const Duration(seconds: 45), resolution: 720)!;
    expect(asset.source, TrailerSource.directVideo);
    expect(asset.provider, 'licensed-catalog');
    expect(asset.language, 'es-MX');
    expect(asset.official, isTrue);
    expect(asset.duration, const Duration(seconds: 45));
    expect(asset.resolution, 720);
    for (final url in [
      'http://example.org/trailer.mp4',
      'https://user:password@example.org/trailer.mp4',
      'https://youtube.com./watch?v=abcdefghijk',
      'https://sub.youtu.be/abcdefghijk',
      'https://r1.googlevideo.com/video',
      'https://www.youtube-nocookie.com/embed/abcdefghijk',
    ]) {
      expect(TrailerResolver.direct(url, official: true), isNull);
    }
  });


  test('validates YouTube IDs and rejects malformed values', () {
    expect(TrailerAsset.youtube('abcdefghijk')?.source, TrailerSource.youtube);
    expect(TrailerAsset.youtube('invalid'), isNull);
    expect(TrailerAsset.youtube(null), isNull);
  });
  test('direct provider requires HTTPS and rejects YouTube media hosts', () {
    expect(TrailerAsset.direct('https://example.org/trailer.mp4')?.source,
      TrailerSource.directVideo);
    expect(TrailerAsset.direct('http://example.org/trailer.mp4'), isNull);
    expect(TrailerAsset.direct('https://www.youtube.com/watch?v=abcdefghijk'), isNull);
    expect(TrailerAsset.direct('https://r1.googlevideo.com/file'), isNull);
  });
  testWidgets('disabling preview cancels pending playback', (tester) async {
    final controller = FeaturedMediaController();
    controller.select(TrailerAsset.direct('https://example.org/trailer.mp4'), enabled: true);
    expect(controller.state, FeaturedMediaState.waiting);
    controller.select(null, enabled: false);
    await tester.pump(const Duration(seconds: 4));
    expect(controller.state, FeaturedMediaState.idle);
    expect(controller.video, isNull);
    controller.dispose();
  });
  test('resolver keeps direct media separate from YouTube', () {
    expect(TrailerResolver.direct('https://example.org/trailer.mp4')?.source,
      TrailerSource.directVideo);
    expect(TrailerResolver.direct('https://youtu.be/abcdefghijk'), isNull);
  });
  testWidgets('rapid switching or skip cancels pending direct loads', (tester) async {
    final controller = FeaturedMediaController();
    for (var i = 0; i < 30; i++) {
      controller.select(TrailerAsset.direct('https://example.org/$i.mp4'), enabled: true);
    }
    controller.skip();
    await tester.pump(const Duration(seconds: 5));
    expect(controller.state, FeaturedMediaState.finished);
    expect(controller.video, isNull);
    controller.dispose();
  });
}
