import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_candidate.dart';
import 'package:jiruhub/services/media/trailer_cache.dart';
import 'package:jiruhub/data/providers/trailers/tmdb_trailer_provider.dart';

void main() {
  test('cache expires and evicts least recently used candidates', () {
    var now = DateTime(2026);
    final cache = TrailerCache(capacity: 2, ttl: const Duration(minutes: 1),
      clock: () => now);
    final candidate = TrailerCandidate(asset: TrailerAsset.youtube('abcdefghijk', provider: 'anilist')!);
    expect(candidate.provider, TrailerProviderKind.anilist);
    cache.put('a', candidate);
    cache.put('b', candidate);
    expect(cache.get('a'), same(candidate));
    cache.put('c', candidate);
    expect(cache.get('b'), isNull);
    now = now.add(const Duration(minutes: 1));
    expect(cache.get('a'), isNull);
    cache.clear();
    expect(cache.get('c'), isNull);
  });

  test('TMDB only accepts valid official YouTube trailers', () {
    expect(TmdbTrailerProvider.chooseTrailer([
      {'site': 'YouTube', 'type': 'Teaser', 'official': true, 'key': 'abcdefghijk'},
      {'site': 'YouTube', 'type': 'Trailer', 'official': false, 'key': 'abcdefghijk'},
      {'site': 'YouTube', 'type': 'Trailer', 'official': true, 'key': 'bad'},
      {'site': 'Vimeo', 'type': 'Trailer', 'official': true, 'key': 'abcdefghijk'},
    ]), isNull);
    final asset = TmdbTrailerProvider.chooseTrailer([
      {'site': 'YouTube', 'type': 'Trailer', 'official': true,
       'key': 'abcdefghijk', 'iso_639_1': 'ja', 'size': 1080},
    ])!;
    expect(asset.reference, 'abcdefghijk');
    expect(asset.provider, 'tmdb');
    expect(asset.official, isTrue);
    expect(asset.language, 'ja');
    expect(asset.resolution, 1080);
    expect(asset.duration, isNull);
  });
}
