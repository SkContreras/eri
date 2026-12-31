import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/views/widgets/home/android_trailer.dart';

void main() {
  test('Manual trailers use the official privacy-enhanced YouTube embed', () {
    final asset = TrailerAsset.youtube('ab_c-123456')!;
    final uri = trailerEmbedUrl(asset);
    expect(uri.scheme, 'https');
    expect(uri.host, 'www.youtube-nocookie.com');
    expect(uri.pathSegments, ['embed', asset.reference]);
    expect(uri.queryParameters['playsinline'], '1');
    expect(uri.queryParameters['autoplay'], '1');
    expect(TrailerAsset.youtube('ab_c-123456?next=evil'), isNull);
  });
}
