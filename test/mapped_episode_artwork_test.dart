import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/mapped_episode_artwork.dart';

void main() {
  const url =
      'https://artworks.thetvdb.com/banners/v4/episode/9852692/screencap/659a4eaba2491.jpg';
  Map<String, Object> episode(int n) => {
    'episodeNumber': n,
    'seasonNumber': 2,
    'absoluteEpisodeNumber': n + 13,
    'tvdbShowId': 422981,
    'image': url,
  };
  final rows = <String, Object>{'1': episode(1)};
  final result = {
    'mappings': {'anilist_id': 166216, 'mal_id': 55690, 'thetvdb_id': 422981},
    'episodes': rows,
  };
  test('uses release number and ignores specials, gaps and other IDs', () {
    rows.addAll({
      'S1': episode(1),
      '3': episode(4),
      '4': {...episode(4), 'tvdbShowId': 99},
    });
    expect(MappedEpisodeArtwork.decode(result, 166216, 55690), {'1': url});
    expect(MappedEpisodeArtwork.decode(result, 153152, 55690), isEmpty);
    expect(MappedEpisodeArtwork.decode(result, 166216, 52578), isEmpty);
  });
  test('duplicate placeholders and foreign images are ignored', () {
    rows['2'] = episode(2);
    expect(MappedEpisodeArtwork.decode(result, 166216, 55690), isEmpty);
    for (final bad in [
      'http://artworks.thetvdb.com/banners/foo.jpg',
      'https://artworks.thetvdb.com.evil.example/banners/foo.jpg',
      'https://foo@artworks.thetvdb.com/banners/foo.jpg',
      'https://artworks.thetvdb.com/profile.jpg',
    ]) {
      expect(MappedEpisodeArtwork.safeImage(bad), isNull);
    }
  });
}
