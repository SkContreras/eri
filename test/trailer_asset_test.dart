import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/data/providers/trailers/trailer_resolver.dart';
import 'package:jiruhub/controllers/featured_media_controller.dart';

void main() {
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
